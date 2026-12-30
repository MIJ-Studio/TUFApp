import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/controllers.dart';
import '../../app/storage_controller.dart';
import '../../core/l10n.dart';
import '../../core/library_organizer.dart';
import '../../core/library_storage.dart';
import '../app_shortcuts.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/context_menu.dart';
import '../widgets/delete_dialog.dart';
import '../widgets/hover_tip.dart';
import '../widgets/motion.dart';
import '../widgets/page_layout.dart';
import '../widgets/selection_bar.dart';
import '../widgets/setting_tiles.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/smooth_scroll.dart';
import 'browse_page.dart';
import 'profile/profile_navigation.dart';

/// What the library takes on disk: kinds of files, caches that can be cleared, and every level by size to delete
/// several at once.
///
/// Click chooses a level (Shift chooses a range), Ctrl+A all, Esc none, Delete deletes the chosen ones.
class StoragePage extends StatefulWidget {
  const StoragePage({super.key, this.controller});

  /// For tests; by default the page makes its own.
  final StorageController? controller;

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => const StoragePage()));

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  final _scroll = SmoothScrollController();
  final _search = TextEditingController();
  final _focus = FocusNode(debugLabel: 'storage');
  final _menu = GlobalKey<ContextMenuHostState>();
  StorageController? _controller;
  int _orderVersion = 0;
  (StorageSort, bool)? _sortKey;
  bool _wasRefreshing = false;
  int _shownCount = 0;
  bool _postFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _menu.currentState?.hide());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope can't be read in initState.
    if (_controller == null) {
      final controller = _controller = widget.controller ?? StorageController(AppScope.of(context).library);
      _sortKey = (controller.sort, controller.descending);
      _wasRefreshing = controller.isRefreshing;
      controller.addListener(_onStorageChanged);
      controller.refresh();
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onStorageChanged);
    _controller?.dispose();
    _scroll.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onStorageChanged() {
    final storage = _controller;
    if (storage == null) return;
    final sortKey = (storage.sort, storage.descending);
    if ((_sortKey != null && _sortKey != sortKey) || (_wasRefreshing && !storage.isRefreshing)) {
      _orderVersion++;
      _shownCount = 0;
    }
    _sortKey = sortKey;
    _wasRefreshing = storage.isRefreshing;
    _schedulePostFrame();
  }

  void _schedulePostFrame() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      final storage = _controller;
      if (!mounted || storage == null) return;
      if (!storage.isRefreshing) _shownCount = storage.levels.length;
    });
  }

  Future<void> _delete(StorageController storage, List<StoredLevel> levels) async {
    if (levels.isEmpty || storage.isDeleting) return;
    final size = formatBytes(levels.fold(0, (sum, level) => sum + level.bytes));
    final confirmed = await confirmDelete(
      context,
      title: levels.length == 1
          ? l10n.deleteNamed(StorageController.titleOf(levels.single))
          : l10n.deleteItems(levels.length),
      message: l10n.thisFreesSpace(size),
    );
    if (confirmed) await storage.delete(levels);
  }

  KeyEventResult _onKey(StorageController storage, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyA when HardwareKeyboard.instance.isControlPressed:
        storage.selectAll();
      case LogicalKeyboardKey.delete when storage.selection.isNotEmpty:
        _delete(storage, storage.selected);
      case LogicalKeyboardKey.escape when storage.selection.isNotEmpty:
        storage.clearSelection();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _select(StorageController storage, StoredLevel level) {
    _focus.requestFocus();
    storage.toggle(level, range: HardwareKeyboard.instance.isShiftPressed);
  }

  List<ContextMenuEntry> _menuFor(StorageController storage, StoredLevel level) {
    final library = storage.library;
    final entry = level.entry;
    return [
      if (entry is LevelEntry) ...[
        ContextMenuAction(
          icon: Icons.info_outline,
          label: l10n.viewLevelInfo,
          onSelected: () => ProfileNavigation.openLevel(context, entry.level.levelId),
        ),
        ContextMenuAction(
          icon: Icons.folder_outlined,
          label: l10n.showInLibrary,
          onSelected: () {
            Navigator.of(context).pop();
            library.reveal(entry.level.levelId);
          },
        ),
      ],
      ContextMenuAction(
        icon: Icons.open_in_new,
        label: l10n.openInExplorer,
        onSelected: () => library.openFolderPath(entry.relativePath),
      ),
      const ContextMenuDivider(),
      ContextMenuAction(
        icon: Icons.delete_outline,
        label: l10n.delete,
        destructive: true,
        onSelected: () => _delete(storage, [level]),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final storage = _controller!;
    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: storage.refresh, searchable: true),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(l10n.storage),
          actions: [
            IconButton(tooltip: l10n.refresh, onPressed: storage.refresh, icon: const Icon(Icons.refresh)),
            const SizedBox(width: 8),
          ],
        ),
        body: ContextMenuHost(
          key: _menu,
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: (node, event) => _onKey(storage, event),
            child: ListenableBuilder(
              listenable: storage,
              builder: (context, _) => switch (storage.storage) {
                null => const Center(child: LoadingIndicator()),
                final measured => _content(context, storage, measured),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, StorageController storage, LibraryStorage measured) {
    final theme = Theme.of(context);
    final levels = storage.levels;
    final largest = storage.largest;
    return Stack(
      children: [
        SmoothScrollbar(
          controller: _scroll,
          toTopButton: true,
          builder: (context, behavior) => CustomScrollView(
            controller: _scroll,
            scrollBehavior: behavior,
            slivers: [
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: _Overview(storage: measured, root: storage.library.rootPath),
                ),
              ),
              PageSection(
                child: TileGroup(
                  title: l10n.storageClearable,
                  tiles: [
                    _CacheTile(
                      storage: storage,
                      cache: StorageCache.webView,
                      icon: Icons.smart_display_outlined,
                      title: l10n.storageWebCache,
                      detail: storage.webViewInUse ? l10n.storageWebCacheInUse : l10n.storageWebCacheHint,
                    ),
                    _CacheTile(
                      storage: storage,
                      cache: StorageCache.images,
                      icon: Icons.image_outlined,
                      title: l10n.storageImageCache,
                    ),
                    if (measured.leftovers > 0)
                      _CacheTile(
                        storage: storage,
                        cache: StorageCache.leftovers,
                        icon: Icons.downloading,
                        title: l10n.storageLeftovers,
                      ),
                  ],
                ),
              ),
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 0, 12),
                  child: Text(
                    l10n.levelCount(levels.length),
                    style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              ),
              if (measured.levels.isNotEmpty)
                PageSection(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: BrowseSearchBar(
                            controller: _search,
                            hint: l10n.searchLibrary,
                            onChanged: storage.setSearchQuery,
                          ),
                        ),
                        const SizedBox(width: 12),
                        SortMenu<StorageSort>(
                          values: StorageSort.values,
                          labelOf: (sort) => switch (sort) {
                            StorageSort.size => l10n.sortBySize,
                            StorageSort.oldest => l10n.sortByOldest,
                            StorageSort.name => l10n.sortByName,
                          },
                          selected: storage.sort,
                          onChanged: storage.setSort,
                        ),
                        const SizedBox(width: 8),
                        OrderButton(descending: storage.descending, onPressed: storage.toggleOrder),
                      ],
                    ),
                  ),
                ),
              if (levels.isEmpty)
                PageSection(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(storage.searchQuery.trim().isEmpty ? l10n.noLevels : l10n.noLevelsMatch),
                    ),
                  ),
                ),
              SliverAnimatedOpacity(
                opacity: storage.isRefreshing ? 0.45 : 1,
                duration: Motion.medium,
                curve: Motion.standard,
                sliver: PageRows(
                  count: levels.length,
                  extentOf: (_) => _LevelRow.height,
                  itemBuilder: (context, index) {
                    final level = levels[index];
                    final isNew = !storage.isRefreshing && index >= _shownCount;
                    return Appear(
                      key: ValueKey((_orderVersion, level.entry.relativePath)),
                      animate: isNew,
                      delay: Appear.stagger(index - _shownCount),
                      child: _LevelRow(
                        level: level,
                        share: largest == 0 ? 0 : level.bytes / largest,
                        selected: storage.selection.contains(level.entry.relativePath),
                        onTap: () => _select(storage, level),
                        menu: () => _menuFor(storage, level),
                      ),
                    );
                  },
                ),
              ),
              PageSection(child: const SizedBox(height: FloatingSelectionBar.space)),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 16,
          child: FloatingSelectionBar(
            visible: storage.selection.isNotEmpty,
            child: PageWidth(
              child: SelectionBar(
                label: l10n.selectedWithSize(storage.selection.length, formatBytes(storage.selectedBytes)),
                onDeselect: storage.clearSelection,
                actions: [
                  TextButton.icon(
                    onPressed: storage.isDeleting ? null : () => _delete(storage, storage.selected),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(storage.isDeleting ? l10n.deletingLevels : l10n.delete),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Total size, and a bar of the whole drive: the library by kind of file, everything else, and free space.
class _Overview extends StatelessWidget {
  const _Overview({required this.storage, required this.root});

  /// Path of the library.
  final String root;

  final LibraryStorage storage;

  static String _nameOf(FileKind kind) => switch (kind) {
    FileKind.image => l10n.storageImages,
    FileKind.video => l10n.storageVideos,
    FileKind.audio => l10n.storageAudio,
    FileKind.chart => l10n.storageCharts,
    FileKind.other => l10n.storageOther,
  };

  /// Neighbors stay apart for color blind eyes too.
  static Color _colorOf(FileKind kind, ColorScheme colors) => switch (kind) {
    FileKind.image => const Color(0xFF9887EF),
    FileKind.video => const Color(0xFF00A888),
    FileKind.audio => const Color(0xFFD28E05),
    FileKind.chart => const Color(0xFF338CED),
    FileKind.other => colors.outline,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final drive = storage.drive;
    final parts = [
      for (final MapEntry(key: kind, value: bytes) in storage.kinds.entries)
        if (bytes > 0) (name: _nameOf(kind), bytes: bytes, color: _colorOf(kind, colors)),
      if (drive != null) ...[
        (name: l10n.storageOutside, bytes: storage.outside!, color: colors.outline.withValues(alpha: 0.6)),
        (name: l10n.storageFree, bytes: drive.free, color: colors.surfaceContainerHighest),
      ],
    ];

    return Card(
      margin: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(borderRadius: Corners.large),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatBytes(storage.total), style: theme.textTheme.headlineMediumEmphasized),
            const SizedBox(height: 4),
            Text(
              [
                l10n.levelCount(storage.levels.length),
                if (drive != null) l10n.storageDrive(_driveName(root), formatBytes(drive.size)),
              ].join('  ·  '),
              style: muted,
            ),
            if (parts.isNotEmpty) ...[const SizedBox(height: 12), _Shares(parts: parts)],
          ],
        ),
      ),
    );
  }

  /// "C:" of a path on that drive.
  static String _driveName(String path) => p.rootPrefix(path).replaceFirst(RegExp(r'[\\/]+$'), '');
}

/// What a whole consists of: a bar split in proportion and the size of every part.
class _Shares extends StatelessWidget {
  const _Shares({required this.parts});

  final List<({String name, int bytes, Color color})> parts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = parts.fold(0, (sum, part) => sum + part.bytes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        _ShareBar(
          parts: [
            for (final part in parts)
              (
                value: part.bytes,
                color: part.color,
                label: l10n.storageShare(part.name, formatBytes(part.bytes), _percent(part.bytes, total)),
              ),
          ],
        ),
        Wrap(
          spacing: 24,
          runSpacing: 8,
          children: [
            for (final part in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: part.color,
                      shape: BoxShape.circle,
                      // Free space has the color of an empty bar, which is hard to see as a dot.
                      border: part.color == colors.surfaceContainerHighest ? Border.all(color: colors.outline) : null,
                    ),
                    child: const SizedBox.square(dimension: 10),
                  ),
                  Text(part.name, style: theme.textTheme.bodyMedium),
                  Text(
                    formatBytes(part.bytes),
                    style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  static String _percent(int bytes, int total) {
    final percent = bytes / total * 100;
    return percent < 1 ? '<1' : '${percent.round()}';
  }
}

/// One bar split in proportion, with a tooltip on each part.
class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.parts});

  final List<({int value, Color color, String label})> parts;

  static const _height = 8.0;
  static const _gap = 2.0;

  /// The pointer doesn't have to hit the thin bar exactly.
  static const _hitHeight = 24.0;

  /// Tiny parts stay visible: a library is often a small part of its drive.
  static const _minWidth = 6.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final total = parts.fold(0, (sum, part) => sum + part.value);
      final room = constraints.maxWidth - _gap * (parts.length - 1);
      final widths = [for (final part in parts) (room * part.value / total).clamp(_minWidth, room)];
      // What the tiny parts got extra comes off the widest one.
      final widest = widths.indexOf(widths.reduce((a, b) => a > b ? a : b));
      widths[widest] -= widths.fold(0.0, (sum, width) => sum + width) - room;

      return Row(
        spacing: _gap,
        children: [
          for (final (index, part) in parts.indexed)
            HoverTip(
              message: part.label,
              child: Container(
                width: widths[index],
                height: _hitHeight,
                color: Colors.transparent,
                alignment: Alignment.center,
                child: Container(
                  height: _height,
                  decoration: BoxDecoration(
                    color: part.color,
                    borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(index == 0 ? _height / 2 : 1),
                      right: Radius.circular(index == parts.length - 1 ? _height / 2 : 1),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _CacheTile extends StatelessWidget {
  const _CacheTile({required this.storage, required this.cache, required this.icon, required this.title, this.detail});

  final StorageController storage;
  final StorageCache cache;
  final IconData icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = storage.caches[cache];
    final busy = bytes == null || storage.clearing.contains(cache);
    return SettingTile(
      icon: icon,
      title: title,
      detail: detail == null ? null : Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis),
      control: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          if (busy)
            const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Text(formatBytes(bytes), style: theme.textTheme.bodyMedium),
          OutlinedButton(
            onPressed: storage.canClear(cache) ? () => storage.clear(cache) : null,
            child: Text(l10n.storageClear),
          ),
        ],
      ),
    );
  }
}

/// A level with its size, compared with the largest one.
class _LevelRow extends StatelessWidget {
  const _LevelRow({
    required this.level,
    required this.share,
    required this.selected,
    required this.onTap,
    required this.menu,
  });

  final StoredLevel level;

  /// Of the largest level, 0–1.
  final double share;
  final bool selected;
  final VoidCallback onTap;
  final List<ContextMenuEntry> Function() menu;

  static const height = 68.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entry = level.entry;
    final (icon, detail) = switch (entry) {
      LevelEntry(level: final item) => (
        _DifficultyIcon(name: item.difficulty),
        [item.artist, item.creator, '#${item.levelId}', _date(item.installedAt)],
      ),
      _ => (
        Icon(Icons.music_note_outlined, size: 32, color: colors.onSurfaceVariant) as Widget,
        [l10n.addedManuallyNotIn],
      ),
    };

    return AnimatedContainer(
      duration: Motion.fast,
      curve: Motion.standard,
      height: height,
      decoration: BoxDecoration(
        color: selected ? colors.primaryContainer.withValues(alpha: 0.45) : colors.surfaceContainerLow,
        borderRadius: Corners.medium,
        border: Border.all(color: selected ? colors.primary : colors.outlineVariant.withValues(alpha: 0)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: Corners.medium,
          onTap: onTap,
          onSecondaryTapUp: (details) => ContextMenuHost.of(context).show(details.globalPosition, menu()),
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 8),
            child: Row(
              children: [
                // The whole row is the button; the box only shows the state.
                ExcludeFocus(
                  child: IgnorePointer(
                    child: Checkbox(value: selected, onChanged: (_) {}),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox.square(dimension: 40, child: Center(child: icon)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 24,
                        child: SlideOverflow(
                          child: slidingText(StorageController.titleOf(level), style: theme.textTheme.titleMedium),
                        ),
                      ),
                      SizedBox(
                        height: 20,
                        child: SlideOverflow(
                          child: slidingText(
                            detail.nonNulls.where((text) => text.isNotEmpty).join('  ·  '),
                            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                SizedBox(
                  width: 120,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 6,
                    children: [
                      Text(formatBytes(level.bytes), style: theme.textTheme.titleSmall),
                      LinearProgressIndicator(value: share, minHeight: 4),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                HoverTip(
                  message: l10n.more,
                  child: Builder(
                    builder: (context) => IconButton(
                      onPressed: () {
                        final box = context.findRenderObject()! as RenderBox;
                        ContextMenuHost.of(context).show(
                          box.localToGlobal(box.size.bottomRight(Offset.zero)),
                          menu(),
                          alignEnd: true,
                          button: entry.relativePath,
                        );
                      },
                      icon: const Icon(Icons.more_vert),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _date(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }
}

class _DifficultyIcon extends StatelessWidget {
  const _DifficultyIcon({required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return HoverTip(message: name ?? '?', child: NetworkIcon(app.difficultyNamed(name)?.icon, size: 40));
  }
}
