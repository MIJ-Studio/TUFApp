import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/level_library.dart';
import '../../core/library_organizer.dart';
import '../../core/models/level.dart';
import '../widgets/common.dart';
import '../widgets/context_menu.dart';
import '../widgets/delete_dialog.dart';
import '../widgets/hover_tip.dart';
import '../widgets/labels.dart';
import '../widgets/menu.dart';
import '../widgets/motion.dart';
import '../widgets/page_layout.dart';
import '../widgets/selection_bar.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/smooth_scroll.dart';
import '../app_shortcuts.dart';
import 'browse_page.dart';
import 'profile/profile_navigation.dart';
import 'storage_page.dart';
import '../theme.dart';

part 'library_dialogs.dart';

/// Manages downloaded levels by folder, like Windows Explorer.
///
/// - Click to select (Ctrl toggles, Shift selects a range), double-click to open
/// - Drag onto a folder or the path to move
/// - Context menu, F2 (rename) / Delete / Backspace (up) / Ctrl+A (select all) / Esc (deselect)
/// - ↑/↓/Home/End select an entry (Shift extends the range), Enter opens it
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _scroll = SmoothScrollController();
  final _search = TextEditingController();
  final _focus = FocusNode(debugLabel: 'library');
  final _menu = GlobalKey<ContextMenuHostState>();
  LibraryController? _library;

  /// Entries already shown; only new ones get the entrance animation.
  final _shownPaths = <String>{};
  bool _shownUpdateScheduled = false;

  /// Incremented when sort order or folder changes so rows replay the entrance animation.
  int _orderVersion = 0;
  (LibrarySort, bool)? _sortKey;
  String? _pathKey;

  @override
  void initState() {
    super.initState();
    // The menu belongs to the row it was opened on, so it doesn't stay behind when the list scrolls.
    _scroll.addListener(() => _menu.currentState?.hide());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final library = AppScope.of(context).library;
    if (identical(library, _library)) return;
    _library?.removeListener(_onLibraryChanged);
    _library?.selectionRevision.removeListener(_scrollToRevealed);
    _library = library
      ..addListener(_onLibraryChanged)
      ..selectionRevision.addListener(_scrollToRevealed);
    _sortKey = (library.sort, library.descending);
    _pathKey = library.currentPath;
    _scheduleShownSync();
  }

  @override
  void dispose() {
    _library?.removeListener(_onLibraryChanged);
    _library?.selectionRevision.removeListener(_scrollToRevealed);
    _scroll.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onLibraryChanged() {
    final library = _library;
    if (library != null) {
      final sortKey = (library.sort, library.descending);
      final pathKey = library.currentPath;
      if (_sortKey != null && (_sortKey != sortKey || _pathKey != pathKey)) {
        _orderVersion++;
        _shownPaths.clear();
      }
      _sortKey = sortKey;
      _pathKey = pathKey;
    }
    _scheduleShownSync();
  }

  void _scheduleShownSync() {
    if (_shownUpdateScheduled) return;
    _shownUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shownUpdateScheduled = false;
      final library = _library;
      if (!mounted || library == null) return;
      if (_search.text != library.searchQuery) _search.text = library.searchQuery;
      _shownPaths
        ..clear()
        ..addAll(library.entries.map((entry) => entry.relativePath));
    });
  }

  final _list = GlobalKey();

  /// Shows the entry [LibraryController.reveal] asked for. Only rows near the visible part exist, so the position is
  /// worked out from the row heights.
  void _scrollToRevealed() {
    final library = _library!;
    if (library.pendingReveal == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final path = library.pendingReveal;
      library.pendingReveal = null;
      final list = _list.currentContext?.findRenderObject();
      if (!mounted || path == null || !_scroll.hasClients || list is! RenderSliver) return;
      final entries = library.entries;
      final index = entries.indexWhere((entry) => entry.relativePath == path);
      if (index < 0) return;
      double height(LibraryEntry entry) => _EntryCard.heightOf(context, entry);
      final top = entries
          .take(index)
          .fold(list.constraints.precedingScrollExtent, (sum, entry) => sum + height(entry) + PageRows.gap);
      final position = _scroll.position;
      final bottom = position.pixels + position.viewportDimension;
      if (top >= position.pixels && top + height(entries[index]) <= bottom) return;
      _scroll.jumpTo((top - position.viewportDimension / 3).clamp(0.0, position.maxScrollExtent));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  KeyEventResult _onKey(LibraryController library, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // Let the search field handle text-editing keys while it has focus.
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    // Holding an arrow key keeps moving; the rest act once per press.
    final arrow = event.logicalKey == LogicalKeyboardKey.arrowUp || event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (event is KeyRepeatEvent && !arrow) return KeyEventResult.ignored;
    final selected = library.selectedEntries;
    final control = HardwareKeyboard.instance.isControlPressed;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        library.clearSelection();
      case LogicalKeyboardKey.backspace:
        library.goUp();
      case LogicalKeyboardKey.keyA when control:
        library.selectAll();
      case LogicalKeyboardKey.f2 when selected.length == 1:
        _rename(context, library, selected.single);
      case LogicalKeyboardKey.delete when selected.isNotEmpty:
        _deleteMany(context, library, selected);
      case LogicalKeyboardKey.enter when selected.length == 1:
        _open(library, selected.single);
      case LogicalKeyboardKey.arrowUp ||
              LogicalKeyboardKey.arrowDown ||
              LogicalKeyboardKey.home ||
              LogicalKeyboardKey.end
          when !control:
        _moveCursor(library, event.logicalKey);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Arrow keys and Home/End select the next entry like Explorer; with Shift they extend the range.
  void _moveCursor(LibraryController library, LogicalKeyboardKey key) {
    final entries = library.entries;
    if (entries.isEmpty) return;
    final current = entries.indexWhere((entry) => entry.relativePath == library.selectionCursor);
    final index = switch (key) {
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => entries.length - 1,
      LogicalKeyboardKey.arrowUp => current < 0 ? entries.length - 1 : current - 1,
      _ => current + 1,
    }.clamp(0, entries.length - 1);
    library.select(entries[index], range: HardwareKeyboard.instance.isShiftPressed);

    // Rows far away aren't built yet, so they can't scroll themselves into view.
    if (key == LogicalKeyboardKey.home) _scroll.glideTo(0);
    if (key == LogicalKeyboardKey.end && _scroll.hasClients) _scroll.glideTo(_scroll.position.maxScrollExtent);
  }

  /// Scrolls just enough to show a row that became the selection cursor, clear of the floating selection bar.
  void _reveal(BuildContext row) {
    final box = row.findRenderObject();
    final viewport = _scroll.hasClients ? _scroll.position.context.notificationContext?.findRenderObject() : null;
    if (box is! RenderBox || viewport is! RenderBox || !box.attached) return;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final bottom = top + box.size.height;
    final visibleBottom = viewport.size.height - FloatingSelectionBar.space;
    if (top < 0) {
      _scroll.glideBy(top - 8);
    } else if (bottom > visibleBottom) {
      _scroll.glideBy(bottom - visibleBottom + 8);
    }
  }

  /// Height the floating selection bar covers at the bottom of the list.

  void _open(LibraryController library, LibraryEntry entry) {
    if (entry is FolderEntry) {
      library.openPath(entry.relativePath);
    } else {
      library.openFolderPath(entry.relativePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final library = app.library;

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: library.refreshContents, searchable: true),
      child: ContextMenuHost(
        key: _menu,
        child: ListenableBuilder(
          // app.levels notifies on every search, so it isn't listened to here.
          listenable: Listenable.merge([library, app.installs]),
          builder: (context, _) {
            final entries = library.entries;
            final firstShow = _shownPaths.isEmpty;

            return Focus(
              focusNode: _focus,
              onKeyEvent: (node, event) => _onKey(library, event),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                // Clicking empty space clears the selection and gives this page keyboard focus.
                onTap: () {
                  _focus.requestFocus();
                  library.clearSelection();
                },
                onSecondaryTapUp: (details) {
                  _focus.requestFocus();
                  library.clearSelection();
                  _menu.currentState?.show(details.globalPosition, _folderMenu(context, library));
                },
                child: Stack(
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
                              padding: const EdgeInsets.only(top: 24),
                              child: _Header(library: library),
                            ),
                          ),
                          PageSection(
                            child: Reveal(
                              visible: library.updateCount > 0,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: _UpdatePanel(library: library),
                              ),
                            ),
                          ),
                          PageSection(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: _SearchToolbar(library: library, searchController: _search),
                            ),
                          ),
                          PageSection(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 12, bottom: 8),
                              child: _PathBar(library: library),
                            ),
                          ),
                          PageSection(
                            child: Reveal(
                              visible: library.isFiltering
                                  ? entries.isEmpty
                                  : (library.contents?.isEmpty ?? false),
                              child: library.isFiltering
                                  ? Card(
                                      margin: EdgeInsets.zero,
                                      child: Padding(
                                        padding: const EdgeInsets.all(40),
                                        child: Center(
                                          child: EmptyState(
                                            icon: const Icon(Icons.search_off),
                                            title: l10n.noLevelsMatch,
                                            action: OutlinedButton(
                                              onPressed: library.clearFilters,
                                              child: Text(l10n.resetFilters),
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  : _EmptyFolder(
                                      atRoot: library.currentPath.isEmpty,
                                      onBrowse: () => app.setPage(AppPage.levels),
                                      onCreateFolder: () => _createFolder(context, library),
                                    ),
                            ),
                          ),
                          PageRows(
                            key: _list,
                            count: entries.length,
                            extentOf: (index) => _EntryCard.heightOf(context, entries[index]),
                            itemBuilder: (context, index) {
                              final entry = entries[index];
                              return Appear(
                                key: ValueKey((_orderVersion, entry.relativePath)),
                                animate: !_shownPaths.contains(entry.relativePath),
                                delay: firstShow ? Appear.stagger(index) : Duration.zero,
                                child: _EntryRow(
                                  entry: entry,
                                  library: library,
                                  focus: _focus,
                                  onOpen: () => _open(library, entry),
                                  onBecameCursor: _reveal,
                                ),
                              );
                            },
                          ),
                          // Leave room so the floating selection bar doesn't cover the last entry.
                          PageSection(child: const SizedBox(height: FloatingSelectionBar.space)),
                        ],
                      ),
                    ),
                    // Floats over the list so entries don't shift when it appears or disappears.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 16,
                      child: ValueListenableBuilder(
                        valueListenable: library.selectionRevision,
                        builder: (context, _, _) => FloatingSelectionBar(
                          visible: library.selection.length > 1,
                          child: PageWidth(child: _LibrarySelectionBar(library: library)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ───────────────────────── Entry row ─────────────────────────

/// A row with selection, dragging and a context menu. Folders also accept drops.
class _EntryRow extends StatefulWidget {
  const _EntryRow({
    required this.entry,
    required this.library,
    required this.focus,
    required this.onOpen,
    required this.onBecameCursor,
  });

  final LibraryEntry entry;
  final LibraryController library;
  final FocusNode focus;
  final VoidCallback onOpen;

  /// Called with this row's context when it becomes the selection cursor, to scroll it into view.
  final void Function(BuildContext row) onBecameCursor;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  bool _dropTarget = false;

  bool get _selected => widget.library.selection.contains(widget.entry.relativePath);

  /// Selection state at the last build.
  late bool _wasSelected = _selected;

  /// Whether this row was the selection cursor at the last selection change.
  late bool _wasCursor = widget.library.selectionCursor == widget.entry.relativePath;

  @override
  void initState() {
    super.initState();
    widget.library.selectionRevision.addListener(_onSelectionChanged);
  }

  @override
  void didUpdateWidget(_EntryRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.selectionRevision.removeListener(_onSelectionChanged);
      widget.library.selectionRevision.addListener(_onSelectionChanged);
    }
  }

  @override
  void dispose() {
    widget.library.selectionRevision.removeListener(_onSelectionChanged);
    super.dispose();
  }

  /// Rebuilds only rows whose selection changed instead of the whole page.
  /// Selected rows also rebuild because the group they drag changes.
  void _onSelectionChanged() {
    final cursor = widget.library.selectionCursor == widget.entry.relativePath;
    if (cursor && !_wasCursor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onBecameCursor(context);
      });
    }
    _wasCursor = cursor;

    final selected = _selected;
    if (selected == _wasSelected && !selected) return;
    setState(() {});
  }

  /// When one of several selected entries is pressed and released without dragging, keep only that one.
  bool _collapseOnTap = false;

  void _handleTap() {
    widget.focus.requestFocus();
    widget.library.select(
      widget.entry,
      toggle: HardwareKeyboard.instance.isControlPressed,
      range: HardwareKeyboard.instance.isShiftPressed,
    );
  }

  /// Selects on press, like Explorer
  /// (onTap fires late because it waits to rule out a double tap).
  void _handlePointerDown(PointerDownEvent event) {
    // A right click selects the entry its menu is about, unless it is part of the selection already.
    if (event.buttons == kSecondaryButton) {
      widget.focus.requestFocus();
      if (!_selected) widget.library.select(widget.entry);
      return;
    }
    if (event.buttons != kPrimaryButton) return;
    final modified = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isShiftPressed;
    // Pressing inside the selection waits for release so the whole selection can be dragged.
    _collapseOnTap = _selected && !modified;
    if (_collapseOnTap) {
      widget.focus.requestFocus();
      return;
    }
    _handleTap();
  }

  void _handleDelayedTap() {
    if (!_collapseOnTap) return;
    _collapseOnTap = false;
    widget.library.select(widget.entry);
  }

  /// Only folders accept drops, and not the folder itself or entries already inside it.
  bool _accepts(List<LibraryEntry> dragged) {
    final entry = widget.entry;
    if (entry is! FolderEntry) return false;
    return dragged.every(
      (item) =>
          item.relativePath != entry.relativePath &&
          !entry.relativePath.startsWith('${item.relativePath}/') &&
          !item.relativePath.startsWith('${entry.relativePath}/'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _wasSelected = _selected;
    final row = Listener(
      onPointerDown: _handlePointerDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleDelayedTap,
        onDoubleTap: () {
          _collapseOnTap = false;
          widget.onOpen();
        },
        onSecondaryTapUp: (details) =>
            ContextMenuHost.of(context).show(details.globalPosition, _entryMenu(context, widget.library, widget.entry)),
        child: _EntryCard(entry: widget.entry, selected: selected, highlighted: _dropTarget, library: widget.library),
      ),
    );

    final draggable = Draggable<List<LibraryEntry>>(
      data: widget.library.dragGroupFor(widget.entry),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragFeedback(entries: widget.library.dragGroupFor(widget.entry)),
      childWhenDragging: Opacity(opacity: 0.4, child: row),
      child: row,
    );

    if (widget.entry is! FolderEntry) return draggable;

    return DragTarget<List<LibraryEntry>>(
      onWillAcceptWithDetails: (details) {
        final ok = _accepts(details.data);
        if (ok && !_dropTarget) setState(() => _dropTarget = true);
        return ok;
      },
      onLeave: (_) => setState(() => _dropTarget = false),
      onAcceptWithDetails: (details) {
        setState(() => _dropTarget = false);
        widget.library.moveEntries(details.data, widget.entry.relativePath);
      },
      builder: (context, candidate, rejected) => draggable,
    );
  }
}

/// Small label that follows the cursor while dragging.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.entries});

  final List<LibraryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = entries.length == 1 ? entries.single.name : l10n.itemCount(entries.length);

    return Transform.translate(
      offset: const Offset(12, 12),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: Corners.small,
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 8)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.drive_file_move_outline, size: 18, color: theme.colorScheme.onSecondaryContainer),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The visible card. Selection changes its border and background; drop targets are highlighted.
class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.selected, required this.highlighted, required this.library});

  final LibraryEntry entry;
  final bool selected;
  final bool highlighted;
  final LibraryController library;

  static const _padding = 12.0;
  static const _border = 1.0;

  /// Height of a whole card.
  static double heightOf(BuildContext context, LibraryEntry entry) =>
      (entry is LevelEntry ? _LevelContent.heightOf(context) : _FolderContent.height) + (_padding + _border) * 2;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = switch (entry) {
      FolderEntry() => _FolderContent(folder: entry as FolderEntry, library: library),
      LevelEntry() => _LevelContent(entry: entry as LevelEntry),
      ExternalLevelEntry() => _ExternalLevelContent(entry: entry as ExternalLevelEntry),
    };

    return AnimatedContainer(
      duration: Motion.fast,
      curve: Motion.standard,
      padding: const EdgeInsets.all(_padding),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.secondaryContainer
            : selected
            ? colors.primaryContainer.withValues(alpha: 0.45)
            : colors.surfaceContainerLow,
        borderRadius: Corners.medium,
        border: Border.all(
          width: _border,
          color: highlighted
              ? colors.secondary
              : selected
              ? colors.primary
              : colors.outlineVariant.withValues(alpha: 0),
        ),
      ),
      child: Row(
        children: [
          Expanded(child: content),
          _EntryMenuButton(entry: entry, library: library),
        ],
      ),
    );
  }
}

class _FolderContent extends StatelessWidget {
  const _FolderContent({required this.folder, required this.library});

  final FolderEntry folder;
  final LibraryController library;

  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final updates = library.updatesInside(folder.relativePath).length;
    final summary = folder.isEmpty
        ? l10n.empty
        : [
            if (folder.folderCount > 0) l10n.folderCount(folder.folderCount),
            if (folder.levelCount > 0) l10n.levelCount(folder.levelCount),
          ].join('  ·  ');

    return SizedBox(
      height: height,
      child: Row(
        children: [
          // Folders downloaded as a pack show the pack's icon.
          if (folder.iconUrl case final icon?)
            SizedBox.square(
              dimension: 36,
              child: ClipRRect(borderRadius: Corners.small, child: NetworkIcon(icon, size: 36)),
            )
          else
            Icon(Icons.folder, size: 36, color: theme.colorScheme.secondary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 22,
                  child: SlideOverflow(child: slidingText(folder.name, style: theme.textTheme.titleMedium)),
                ),
                Text(summary, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          if (updates > 0)
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 8),
              child: InfoChip(icon: Icons.update, label: l10n.updateCount(updates), color: theme.colorScheme.primary),
            ),
        ],
      ),
    );
  }
}

class _ExternalLevelContent extends StatelessWidget {
  const _ExternalLevelContent({required this.entry});

  final ExternalLevelEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SizedBox(
      height: _FolderContent.height,
      child: Row(
        children: [
          Icon(Icons.music_note_outlined, size: 36, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 22,
                  child: SlideOverflow(child: slidingText(entry.name, style: theme.textTheme.titleMedium)),
                ),
                Text(
                  l10n.addedManuallyNotIn,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelContent extends StatelessWidget {
  const _LevelContent({required this.entry});

  final LevelEntry entry;

  static const _songLine = 24.0;
  static const _artistLine = 20.0;

  static double heightOf(BuildContext context) =>
      _songLine + _artistLine + lineHeightOf(context, Theme.of(context).textTheme.bodySmall!);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = AppScope.of(context);
    final item = entry.level;
    final update = app.library.updateFor(item.levelId);
    final job = app.installs.jobFor(item.levelId);
    final difficulty = app.difficultyNamed(item.difficulty);
    final mutedStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final folder = app.library.isFiltering ? LibraryController.folderOf(item) : '';
    final dateAndSize = l10n.sizeAndDownloadDate(formatBytes(item.sizeBytes), _formatDate(item.installedAt));
    return Row(
      children: [
        HoverTip(
          message: item.difficulty ?? '?',
          // The difficulty list may not have arrived yet; only the icon rebuilds when it does.
          child: difficulty != null
              ? NetworkIcon(difficulty.icon, size: 44)
              : ListenableBuilder(
                  listenable: app.levels,
                  builder: (context, _) => NetworkIcon(app.difficultyNamed(item.difficulty)?.icon, size: 44),
                ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: _songLine,
                child: SlideOverflow(child: slidingText(item.song, style: theme.textTheme.titleMedium)),
              ),
              SizedBox(
                height: _artistLine,
                child: SlideOverflow(
                  child: slidingText(
                    [
                      item.artist,
                      item.creator,
                      '#${item.levelId}',
                    ].whereType<String>().where((s) => s.isNotEmpty).join('  ·  '),
                    style: mutedStyle,
                  ),
                ),
              ),
              FixedLine(
                style: theme.textTheme.bodySmall!,
                child: Text(
                  folder.isEmpty ? dateAndSize : '$dateAndSize  ·  $folder',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          child: FadeSwitcher(
            scale: true,
            alignment: Alignment.centerRight,
            child: job != null
                ? SizedBox(
                    key: const ValueKey('job'),
                    width: 160,
                    child: JobProgressIndicator(job: job),
                  )
                : update != null
                ? FilledButton.tonalIcon(
                    key: const ValueKey('update'),
                    onPressed: () => app.installs.install(update),
                    icon: const Icon(Icons.update),
                    label: Text(l10n.update),
                  )
                : const SizedBox.shrink(key: ValueKey('none')),
          ),
        ),
      ],
    );
  }

  static String _formatDate(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}

class _EntryMenuButton extends StatelessWidget {
  const _EntryMenuButton({required this.entry, required this.library});

  final LibraryEntry entry;
  final LibraryController library;

  @override
  Widget build(BuildContext context) => HoverTip(
    message: l10n.more,
    child: Builder(
      builder: (context) => IconButton(
        onPressed: () {
          final box = context.findRenderObject()! as RenderBox;
          ContextMenuHost.of(context).show(
            box.localToGlobal(box.size.bottomRight(Offset.zero)),
            _entryMenu(context, library, entry),
            alignEnd: true,
            button: entry.relativePath,
          );
        },
        icon: const Icon(Icons.more_vert),
      ),
    ),
  );
}

// ───────────────────────── Header / toolbar ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final count = library.installedCount;
    final checking = library.isCheckingUpdates;
    final checked = library.lastUpdateCheck;
    final (:done, :total) = library.updateCheckProgress;

    return PageTitle(
      title: l10n.library,
      chips: [
        if (count > 0) ...[
          InfoChip(icon: Icons.library_music_outlined, label: l10n.levelCount(count)),
          InfoChip(icon: Icons.storage_outlined, label: formatBytes(library.totalSize)),
          if (checked != null && library.updateCount == 0)
            InfoChip(
              icon: Icons.check_circle_outline,
              label: l10n.upToDateAt(_clockTime(checked)),
              color: SignalColors.good,
            ),
        ],
      ],
      trailing: [
        AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: library.rootPath.isEmpty ? null : () => StoragePage.open(context),
                icon: const Icon(Icons.pie_chart_outline),
                label: Text(l10n.storage),
              ),
              OutlinedButton.icon(
                onPressed: checking || count == 0 ? null : library.checkUpdates,
                icon: FadeSwitcher(
                  duration: Motion.fast,
                  child: checking
                      ? const SizedBox(
                          key: ValueKey('checking'),
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, key: ValueKey('idle')),
                ),
                label: Text(checking ? l10n.checkingCount(done, total) : l10n.checkForUpdates),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _clockTime(DateTime time) => '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// Tells how many levels have an update, wherever they are in the library, and lists them.
class _UpdatePanel extends StatefulWidget {
  const _UpdatePanel({required this.library});

  final LibraryController library;

  @override
  State<_UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends State<_UpdatePanel> {
  /// More than this are only counted; "Update all" still includes them.
  static const _maxRows = 20;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final library = widget.library;
    final updates = library.pendingUpdates;
    final idle = updates.where((update) => library.installs.jobFor(update.remote.id) == null).length;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);

    return Card(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                // Without updates only while the panel closes after the last one.
                Icon(updates.isEmpty ? Icons.check_circle_outline : Icons.update, color: colors.primary),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        updates.isEmpty ? l10n.everythingIsUpTo : l10n.levelsToUpdate(updates.length),
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                FilterChip(
                  label: Text(l10n.updatesOnly),
                  selected: library.updatesOnly,
                  onSelected: library.setUpdatesOnly,
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  iconAlignment: IconAlignment.end,
                  icon: AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: Motion.spring.duration,
                    curve: Motion.spring,
                    child: const Icon(Icons.expand_more),
                  ),
                  label: Text(_expanded ? l10n.showLess : l10n.showList),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: idle == 0 ? null : library.updateAll,
                  child: Text(idle == 0 ? l10n.updating : l10n.updateAll(idle)),
                ),
              ],
            ),
            Reveal(
              visible: _expanded,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final update in updates.take(_maxRows))
                      _UpdateRow(
                        key: ValueKey(update.remote.id),
                        installed: update.installed,
                        remote: update.remote,
                        library: library,
                      ),
                    if (updates.length > _maxRows)
                      Padding(
                        padding: const EdgeInsets.only(left: 40, top: 8),
                        child: Text(l10n.andMoreLevels(updates.length - _maxRows), style: muted),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A level with an update. Clicking it goes to the level in its folder.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow({super.key, required this.installed, required this.remote, required this.library});

  final InstalledLevel installed;
  final Level remote;
  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = AppScope.of(context);
    final job = app.installs.jobFor(remote.id);
    final folder = LibraryController.folderOf(installed);

    return InkWell(
      borderRadius: Corners.small,
      onTap: () => library.reveal(remote.id),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            NetworkIcon(app.difficultyNamed(installed.difficulty)?.icon ?? remote.difficulty?.icon, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(installed.song, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                  Text(
                    [installed.artist, folder.isEmpty ? l10n.root : folder].where((s) => s.isNotEmpty).join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            if (job != null)
              SizedBox(width: 160, child: JobProgressIndicator(job: job))
            else
              TextButton(onPressed: () => app.installs.install(remote), child: Text(l10n.update)),
          ],
        ),
      ),
    );
  }
}

/// Search and sort row, matching the other list tabs.
class _SearchToolbar extends StatelessWidget {
  const _SearchToolbar({required this.library, required this.searchController});

  final LibraryController library;
  final TextEditingController searchController;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: BrowseSearchBar(
          controller: searchController,
          hint: l10n.searchLibrary,
          onChanged: library.setSearchQuery,
        ),
      ),
      const SizedBox(width: 12),
      SortMenu<LibrarySort>(
        values: LibrarySort.values,
        labelOf: (sort) => librarySortLabels[sort]!,
        selected: library.sort,
        onChanged: library.setSort,
      ),
      const SizedBox(width: 8),
      OrderButton(descending: library.descending, onPressed: library.toggleOrder),
    ],
  );
}

/// Up, current folder path, and folder actions. The path segments also accept drops.
class _PathBar extends StatelessWidget {
  const _PathBar({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final crumbs = library.breadcrumb;
    final searching = library.searchQuery.trim().isNotEmpty;

    return Row(
      children: [
        if (library.isFiltering) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(
              searching ? Icons.search : Icons.update,
              size: 18,
              color: theme.colorScheme.primary,
            ),
          ),
          Expanded(
            child: Row(
              spacing: 8,
              children: [
                Flexible(
                  child: Text(
                    searching
                        ? l10n.librarySearchResults(library.entries.length)
                        : l10n.levelsToUpdate(library.entries.length),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                TextButton(onPressed: library.clearFilters, child: Text(l10n.resetFilters)),
              ],
            ),
          ),
        ] else ...[
          IconButton(
            tooltip: l10n.upBackspace,
            onPressed: library.currentPath.isEmpty ? null : library.goUp,
            icon: const Icon(Icons.arrow_upward),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SizedBox(
              height: 32,
              child: SlideOverflow(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, crumb) in crumbs.indexed) ...[
                      if (index > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Icon(Icons.chevron_right, size: 16, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      _CrumbTarget(
                        library: library,
                        path: crumb.$2,
                        isCurrent: index == crumbs.length - 1,
                        label: crumb.$1,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        TextButton.icon(
          onPressed: () => _createFolder(context, library),
          icon: const Icon(Icons.create_new_folder_outlined),
          label: Text(l10n.newFolder),
        ),
        IconButton(
          tooltip: l10n.openInExplorer,
          onPressed: library.openFolderPath,
          icon: const Icon(Icons.open_in_new),
        ),
        PopupAnchor(
          alignEnd: true,
          children: [
            MenuRow(
              icon: Icons.drive_file_move_outline,
              label: l10n.changeLibraryFolder,
              onSelected: library.changeFolder,
            ),
            MenuRow(icon: Icons.refresh, label: l10n.refreshLibrary, onSelected: library.refreshContents),
          ],
          builder: (context, open, toggle) =>
              IconButton(tooltip: l10n.more, onPressed: toggle, icon: const Icon(Icons.more_vert)),
        ),
      ],
    );
  }
}

/// One path segment. Dropping on it moves entries into that folder.
class _CrumbTarget extends StatefulWidget {
  const _CrumbTarget({required this.library, required this.path, required this.isCurrent, required this.label});

  final LibraryController library;
  final String path;
  final bool isCurrent;
  final String label;

  @override
  State<_CrumbTarget> createState() => _CrumbTargetState();
}

class _CrumbTargetState extends State<_CrumbTarget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return DragTarget<List<LibraryEntry>>(
      onWillAcceptWithDetails: (details) {
        // Reject entries already in that folder.
        final ok = details.data.every((entry) {
          final index = entry.relativePath.lastIndexOf('/');
          final parent = index < 0 ? '' : entry.relativePath.substring(0, index);
          return parent != widget.path && !widget.path.startsWith('${entry.relativePath}/');
        });
        if (ok && !_hovered) setState(() => _hovered = true);
        return ok;
      },
      onLeave: (_) => setState(() => _hovered = false),
      onAcceptWithDetails: (details) {
        setState(() => _hovered = false);
        widget.library.moveEntries(details.data, widget.path);
      },
      builder: (context, candidate, rejected) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.standard,
        decoration: BoxDecoration(
          color: _hovered ? theme.colorScheme.secondaryContainer : Colors.transparent,
          borderRadius: Corners.small,
        ),
        child: TextButton(
          onPressed: widget.isCurrent ? null : () => widget.library.openPath(widget.path),
          style: TextButton.styleFrom(
            minimumSize: Size.zero,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            disabledForegroundColor: theme.colorScheme.onSurface,
          ),
          child: Text(widget.label, maxLines: 1, softWrap: false),
        ),
      ),
    );
  }
}

/// Bar shown when several entries are selected.
class _LibrarySelectionBar extends StatelessWidget {
  const _LibrarySelectionBar({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final selected = library.selectedEntries;
    return SelectionBar(
      label: l10n.selected(selected.length),
      onDeselect: library.clearSelection,
      actions: [
        TextButton.icon(
          onPressed: selected.isEmpty ? null : () => _moveMany(context, library, selected),
          icon: const Icon(Icons.drive_file_move_outline),
          label: Text(l10n.move),
        ),
        TextButton.icon(
          onPressed: selected.isEmpty ? null : () => _deleteMany(context, library, selected),
          icon: const Icon(Icons.delete_outline),
          label: Text(l10n.delete),
        ),
      ],
    );
  }
}
