part of 'packs_page.dart';

// ───────────────────────── Pack contents ─────────────────────────

/// The folder tree flattened into rows. Rows of a closed folder are only in the list while it animates closed.
sealed class _Row {
  const _Row(this.depth, this.folds);

  final int depth;

  /// The folders around this row that are opening or closing right now, from outside in.
  final List<_Fold> folds;

  Object get key;

  /// How much of the row shows (0 to 1).
  double get openness => folds.fold(1, (least, fold) => min(least, fold.openness.value));
}

class _FolderRow extends _Row {
  const _FolderRow(this.folder, super.depth, super.folds);

  final PackFolder folder;

  @override
  Object get key => ('folder', folder.id);
}

class _LevelRow extends _Row {
  const _LevelRow(this.entry, super.depth, super.folds);

  final PackLevelEntry entry;

  @override
  Object get key => ('level', entry.id);
}

/// A folder's opening or closing animation.
class _Fold {
  _Fold(TickerProvider vsync, {required bool open})
    : _controller = AnimationController(vsync: vsync, duration: Motion.medium, value: open ? 1 : 0);

  final AnimationController _controller;

  late final CurvedAnimation openness = CurvedAnimation(
    parent: _controller,
    curve: Motion.enter,
    reverseCurve: Motion.exitReversed,
  );

  /// [onDone] is not called if the folder turns around on the way.
  void run({required bool open, required VoidCallback onDone}) {
    final ticker = open ? _controller.forward() : _controller.reverse();
    ticker.whenComplete(onDone);
  }

  void dispose() {
    openness.dispose();
    _controller.dispose();
  }
}

class _RowBuilder {
  _RowBuilder({required this.expanded, required this.folds, required this.heightOf, required this.room});

  final Set<int> expanded;
  final Map<int, _Fold> folds;
  final double Function(PackNode node) heightOf;

  /// Height left for rows inside opening or closing folders, counted across all of them (Expand all opens dozens
  /// at once). One screen of them animates; the rest would be out of sight, so they are left out until the folder
  /// has opened. Without this limit every row would be built in one frame, because they all start at zero height.
  double room;

  final rows = <_Row>[];

  void add(List<PackNode> nodes, {int depth = 0, List<_Fold> around = const []}) {
    for (final node in nodes) {
      if (around.isNotEmpty) {
        if (room <= 0) return;
        room -= heightOf(node);
      }
      switch (node) {
        case PackLevelEntry():
          rows.add(_LevelRow(node, depth, around));
        case PackFolder():
          rows.add(_FolderRow(node, depth, around));
          final fold = folds[node.id];
          if (expanded.contains(node.id) || fold != null) {
            add(node.children, depth: depth + 1, around: fold == null ? around : [...around, fold]);
          }
      }
    }
  }
}

/// A row of the pack contents. While its folder opens or closes, the list gives it less height than it needs:
/// it keeps its size, faded, and the rest is cut off.
class _FoldingRow extends StatelessWidget {
  const _FoldingRow({super.key, required this.row, required this.height, required this.child});

  final _Row row;
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    // Glows and labels may extend outside an open row.
    clipBehavior: row.folds.isEmpty ? Clip.none : Clip.hardEdge,
    child: OverflowBox(
      alignment: Alignment.topCenter,
      minHeight: height,
      maxHeight: height,
      child: FadeTransition(opacity: row.folds.lastOrNull?.openness ?? kAlwaysCompleteAnimation, child: child),
    ),
  );
}

class _PackDetailView extends StatefulWidget {
  const _PackDetailView({super.key, required this.packs});

  final PacksController packs;

  @override
  State<_PackDetailView> createState() => _PackDetailViewState();
}

class _PackDetailViewState extends State<_PackDetailView> with TickerProviderStateMixin {
  /// Indent per folder level.
  static const _indent = 28.0;

  final _scroll = SmoothScrollController();
  final _search = TextEditingController();
  String _query = '';
  bool _notDownloadedOnly = false;

  /// Expanded folders as of the last change, to tell which folders just opened or closed.
  late Set<int> _expanded;

  /// Folders that are opening or closing.
  final _folds = <int, _Fold>{};

  @override
  void initState() {
    super.initState();
    // Copied now: a lazy initializer would only run on the first change, after it already happened.
    _expanded = {...widget.packs.expanded};
    widget.packs.addListener(_onPacksChanged);
  }

  @override
  void dispose() {
    widget.packs.removeListener(_onPacksChanged);
    for (final fold in _folds.values) {
      fold.dispose();
    }
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onPacksChanged() {
    final now = widget.packs.expanded;
    final opened = now.difference(_expanded);
    final closed = _expanded.difference(now);
    _expanded = {...now};
    if (opened.isEmpty && closed.isEmpty) return;

    setState(() {
      for (final id in opened.followedBy(closed)) {
        final open = opened.contains(id);
        final fold = _folds[id] ??= _Fold(this, open: !open);
        fold.run(open: open, onDone: () => _endFold(id, fold));
      }
    });
  }

  /// The rest of an opened folder's rows join, and a closed folder's rows leave.
  void _endFold(int id, _Fold fold) {
    if (!mounted || _folds[id] != fold) return;
    setState(() => _folds.remove(id));
    // The rows let go of it in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => fold.dispose());
  }

  double _heightOf(PackNode node) => switch (node) {
    PackLevelEntry() => LevelCard.heightOf(compact: AppScope.of(context).levels.compact),
    PackFolder() => _FolderHeader.heightOf(context),
  };

  List<PackNode> _filterNodes(
    List<PackNode> nodes, {
    required List<String> tokens,
    required bool notDownloadedOnly,
    required bool Function(int id) isInstalled,
  }) {
    final result = <PackNode>[];
    for (final node in nodes) {
      switch (node) {
        case PackLevelEntry(:final level):
          if (notDownloadedOnly && isInstalled(level.id)) continue;
          if (tokens.isEmpty) {
            result.add(node);
            continue;
          }
          final haystack =
              '${level.song} ${level.artist} ${level.creatorDisplay ?? ''} ${level.difficulty?.name ?? ''} #${level.id}'
                  .toLowerCase();
          if (tokens.every(haystack.contains)) result.add(node);
        case PackFolder():
          if (!notDownloadedOnly && tokens.isNotEmpty && tokens.every(node.name.toLowerCase().contains)) {
            result.add(node);
          } else {
            final children = _filterNodes(
              node.children,
              tokens: tokens,
              notDownloadedOnly: notDownloadedOnly,
              isInstalled: isInstalled,
            );
            if (children.isNotEmpty) {
              result.add(PackFolder(id: node.id, name: node.name, children: children));
            }
          }
      }
    }
    return result;
  }

  static Set<int> _allFolderIds(List<PackNode> nodes) {
    final ids = <int>{};
    void collect(List<PackNode> list) {
      for (final node in list) {
        if (node is PackFolder) {
          ids.add(node.id);
          collect(node.children);
        }
      }
    }

    collect(nodes);
    return ids;
  }

  Widget _contents(LevelPack pack, List<PackNode> items, {required bool filtering}) {
    final expanded = filtering ? _allFolderIds(items) : widget.packs.expanded;
    final folds = filtering ? const <int, _Fold>{} : _folds;
    final builder = _RowBuilder(
      expanded: expanded,
      folds: folds,
      heightOf: _heightOf,
      // Folders only move once the page is on screen.
      room: folds.isEmpty ? 0 : _scroll.position.viewportDimension,
    )..add(items);
    final rows = builder.rows;
    final compact = AppScope.of(context).levels.compact;
    double height(int index) =>
        PageRows.gap +
        _heightOf(switch (rows[index]) {
          _FolderRow(:final folder) => folder,
          _LevelRow(:final entry) => entry,
        });

    final indexes = {for (final (index, row) in rows.indexed) row.key: index};
    final delegate = SliverChildBuilderDelegate(
      childCount: rows.length,
      // Rows keep their state when a folder above opens or closes.
      findChildIndexCallback: (key) => indexes[(key as ValueKey<Object>).value],
      (context, index) {
        final row = rows[index];
        return _FoldingRow(
          key: ValueKey(row.key),
          row: row,
          height: height(index),
          child: PageRows.row(
            Padding(
              padding: EdgeInsets.only(left: row.depth * _indent),
              child: switch (row) {
                _FolderRow(:final folder) => _FolderHeader(packs: widget.packs, pack: pack, folder: folder),
                _LevelRow(:final entry) => LevelCard(level: entry.level, compact: compact, inPack: true),
              },
            ),
          ),
        );
      },
    );
    // Only the heights change while folders move; the delegate stays, so no row is rebuilt.
    return ListenableBuilder(
      listenable: Listenable.merge([for (final fold in _folds.values) fold.openness]),
      builder: (context, _) => KnownExtentList(
        count: rows.length,
        extentOf: (index) => height(index) * rows[index].openness,
        delegate: delegate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final packs = widget.packs;
    final pack = packs.openedPack!;
    final detail = packs.detail;

    final tokens = _query.trim().toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final filtering = tokens.isNotEmpty || _notDownloadedOnly;

    return PageCommandScope(
      commands: () => PageCommands(
        scroll: _scroll,
        refresh: packs.reloadDetail,
        searchable: detail != null && detail.items.isNotEmpty,
      ),
      child: ListenableBuilder(
        // The count on the Download button and not-downloaded filter change when library/installs change,
        // and compact mode affects card heights.
        listenable: Listenable.merge([app.installs, app.levels, app.library]),
        builder: (context, _) {
          final visibleItems = detail == null
              ? const <PackNode>[]
              : (filtering
                    ? _filterNodes(
                        detail.items,
                        tokens: tokens,
                        notDownloadedOnly: _notDownloadedOnly,
                        isInstalled: app.library.isInstalled,
                      )
                    : detail.items);
          return ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SmoothScrollbar(
              controller: _scroll,
              toTopButton: true,
              builder: (context, behavior) => CustomScrollView(
                controller: _scroll,
                scrollBehavior: behavior,
                slivers: [
                  PageSection(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: packs.close,
                            icon: const Icon(Icons.arrow_back),
                            label: Text(l10n.allPacks),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: l10n.refresh,
                            onPressed: packs.reloadDetail,
                            icon: const Icon(Icons.refresh),
                          ),
                          CopyLinkButton(text: pack.webUrl),
                          IconButton(
                            tooltip: l10n.openInBrowser,
                            onPressed: () => AppScope.of(context).openLink(pack.webUrl),
                            icon: const Icon(Icons.open_in_new),
                          ),
                        ],
                      ),
                    ),
                  ),
                  PageSection(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: _DetailHeader(packs: packs, pack: pack, detail: detail),
                    ),
                  ),
                  if (detail != null)
                    PageSection(
                      child: SectionHeader(
                        title: l10n.items,
                        trailing: [
                          if (detail.items.isNotEmpty)
                            FilterChip(
                              label: Text(l10n.notDownloadedOnly),
                              selected: _notDownloadedOnly,
                              onSelected: (value) => setState(() => _notDownloadedOnly = value),
                            ),
                          if (!filtering && detail.items.any((node) => node is PackFolder))
                            TextButton.icon(
                              onPressed: () => packs.setAllExpanded(!packs.allExpanded),
                              icon: Icon(packs.allExpanded ? Icons.unfold_less : Icons.unfold_more),
                              label: Text(packs.allExpanded ? l10n.collapseAll : l10n.expandAll),
                            ),
                          ConnectedButtons<bool>(
                            choices: [
                              ConnectedChoice(false, icon: Icons.view_agenda_outlined, tooltip: l10n.detailedView),
                              ConnectedChoice(true, icon: Icons.view_headline, tooltip: l10n.compactView),
                            ],
                            selected: app.levels.compact,
                            onChanged: app.levels.setCompact,
                          ),
                        ],
                      ),
                    ),
                  if (detail != null && detail.items.isNotEmpty)
                    PageSection(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: BrowseSearchBar(
                          controller: _search,
                          hint: l10n.searchLibrary,
                          onChanged: (value) => setState(() => _query = value),
                        ),
                      ),
                    ),
                  if (detail != null && visibleItems.isNotEmpty) _contents(pack, visibleItems, filtering: filtering),
                  if (detail != null && filtering && visibleItems.isEmpty)
                    PageSection(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: EmptyState(icon: const Icon(Icons.search_off), title: l10n.noLevelsMatch),
                      ),
                    ),
                  PageSection(child: _DetailFooter(packs: packs)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({required this.packs, required this.pack, required this.detail});

  final PacksController packs;
  final LevelPack pack;
  final LevelPackDetail? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final detail = this.detail;
    final toDownload = detail == null ? const <PackDownloadItem>[] : packs.downloadItems(pack, detail.items);

    // A rounded box can't have a border on one side only, so the top accent bar is drawn on top.
    return ClipRRect(
      borderRadius: Corners.large,
      child: Container(
        color: theme.colorScheme.surfaceContainerLow,
        foregroundDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.colorScheme.primary, width: 3)),
        ),
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            PackIcon(url: pack.iconUrl, size: 96),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: SlideOverflow(
                          child: slidingText(pack.name, style: theme.textTheme.headlineSmallEmphasized),
                        ),
                      ),
                      if (pack.isPinned) ...[
                        const SizedBox(width: 8),
                        HoverTip(
                          message: l10n.pinnedPack,
                          child: _PinIcon(Icons.push_pin_outlined, color: muted),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: PackOwnerLink(
                          owner: pack.owner,
                          avatar: ProfileAvatar(avatar: AvatarUrls(primary: pack.owner?.avatarUrl), size: 24),
                        ),
                      ),
                      const SizedBox(width: 16),
                      InfoChip(icon: Icons.library_music_outlined, label: l10n.levelCount(pack.levelCount)),
                      const SizedBox(width: 6),
                      InfoChip(
                        icon: Icons.favorite_border,
                        label: formatNumber(pack.favoritesCount),
                        tip: l10n.likeCount(pack.favoritesCount),
                      ),
                    ],
                  ),
                  if (pack.description case final description? when description.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      description.trim(),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 16),
            _PackDownloadButton(
              packs: packs,
              scope: pack.id,
              label: pack.name,
              items: toDownload,
              idleText: detail == null ? l10n.downloadPack : l10n.downloadPackCount(toDownload.length),
              filled: true,
              ready: detail != null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Folder row. Tapping expands or collapses it; the folder can also be downloaded as a whole.
class _FolderHeader extends StatelessWidget {
  const _FolderHeader({required this.packs, required this.pack, required this.folder});

  final PacksController packs;
  final LevelPack pack;
  final PackFolder folder;

  static const _padding = 10.0;

  /// Height of the download button; two lines of text need more with large system text.
  static const _minContentHeight = 40.0;

  /// Height of the whole row.
  static double heightOf(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final text = lineHeightOf(context, theme.titleMedium!) + lineHeightOf(context, theme.bodySmall!);
    return max(_minContentHeight, text) + _padding * 2;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final open = packs.expanded.contains(folder.id);
    final levelCount = folder.allLevels.length;
    final toDownload = packs.downloadItems(pack, [folder], path: packs.folderPathOf(folder));

    return HoverCard(
      onTap: () => packs.toggleFolder(folder.id),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: _padding),
      child: Row(
        children: [
          AnimatedRotation(
            turns: open ? 0 : -0.25,
            duration: Motion.spring.duration,
            curve: Motion.spring,
            child: Icon(Icons.expand_more, color: muted),
          ),
          const SizedBox(width: 8),
          Icon(open ? Icons.folder_open : Icons.folder, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FixedLine(
                  style: theme.textTheme.titleMedium!,
                  child: SlideOverflow(child: slidingText(folder.name, style: theme.textTheme.titleMedium)),
                ),
                FixedLine(
                  style: theme.textTheme.bodySmall!,
                  child: Text(
                    l10n.itemAndLevelCount(folder.children.length, levelCount),
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _PackDownloadButton(
            packs: packs,
            scope: folder.id,
            label: folder.name,
            items: toDownload,
            idleText: l10n.downloadFolderCount(toDownload.length),
            filled: false,
            doneText: levelCount == 0 ? l10n.emptyFolder : l10n.allDownloaded,
          ),
        ],
      ),
    );
  }
}

/// Before downloading several levels, tells where they go and how many there are.
Future<void> _confirmDownload(
  BuildContext context,
  PacksController packs,
  Object scope,
  String label,
  List<PackDownloadItem> items,
) async {
  final folder = items.first.folder;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.downloadNamed(label)),
      content: Text(l10n.downloadPackExplanation(items.length, folder.split('/').first)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.download)),
      ],
    ),
  );
  if (ok ?? false) await packs.startDownload(scope, label, items);
}

/// Pack/folder download button. While downloading it turns into progress in place, like level download buttons.
class _PackDownloadButton extends StatelessWidget {
  const _PackDownloadButton({
    required this.packs,
    required this.scope,
    required this.label,
    required this.items,
    required this.idleText,
    required this.filled,
    this.ready = true,
    this.doneText,
  });

  /// The button and its progress share a width so neighbors don't shift.
  static const width = 200.0;

  final PacksController packs;
  final Object scope;
  final String label;
  final List<PackDownloadItem> items;
  final String idleText;
  final bool filled;

  /// Whether the contents are known. Until then having no [items] doesn't mean that they are all downloaded.
  final bool ready;

  /// Text shown when there is nothing to download; "All downloaded" if null.
  final String? doneText;

  @override
  Widget build(BuildContext context) {
    final download = packs.download;
    // While a pack downloads, folder buttons inside it show their own share of the progress.
    final active = download != null && download.isActiveFor(scope);

    return SizedBox(
      width: width,
      child: FadeSwitcher(
        duration: Motion.fast,
        alignment: Alignment.centerRight,
        child: active ? _progress(context, download) : _button(context),
      ),
    );
  }

  Widget _button(BuildContext context) {
    final done = ready && items.isEmpty;
    final onPressed = packs.isDownloading || items.isEmpty
        ? null
        : () => _confirmDownload(context, packs, scope, label, items);
    final text = Text(done ? doneText ?? l10n.allDownloaded : idleText, maxLines: 1, overflow: TextOverflow.ellipsis);
    final icon = Icon(done ? Icons.check : Icons.download, size: 18);

    return filled
        ? FilledButton.icon(key: const ValueKey('button'), onPressed: onPressed, icon: icon, label: text)
        : OutlinedButton.icon(key: const ValueKey('button'), onPressed: onPressed, icon: icon, label: text);
  }

  Widget _progress(BuildContext context, PackDownload download) {
    final theme = Theme.of(context);
    // Count only this button's levels (for a folder button, those inside it).
    final ids = download.levelsFor(scope) ?? const <int>[];

    return PackProgress(
      key: const ValueKey('progress'),
      download: download,
      levels: ids,
      builder: (context, value, running) {
        final finished = ids.where(download.finishedIds.contains).length;
        final failedCount = ids.where(download.failedIds.contains).length;
        final failed = failedCount > 0 ? l10n.failedCountSuffix(failedCount) : '';
        final state =
            running.firstOrNull?.shortText ?? (ids.any(download.runningIds.contains) ? l10n.preparing : l10n.waiting);

        return Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SmoothProgress(
                    value: value,
                    builder: (context, value) => LinearProgressIndicator(value: value),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    download.cancelled ? l10n.stopping : '$finished/${ids.length}$failed · $state',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.stop,
              style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
              onPressed: download.cancelled ? null : packs.cancelDownload,
              icon: const Icon(Icons.close),
            ),
          ],
        );
      },
    );
  }
}

class _DetailFooter extends StatelessWidget {
  const _DetailFooter({required this.packs});

  final PacksController packs;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (packs.detailError case final error?) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadThePack,
          message: error,
          action: FilledButton(onPressed: packs.reloadDetail, child: Text(l10n.retry)),
        ),
      );
    } else if (packs.isLoadingDetail) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(32),
        child: Center(child: LoadingIndicator()),
      );
    } else if (packs.detail?.items.isEmpty ?? false) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.inventory_2_outlined), title: l10n.thisPackIsEmpty),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 32),
      child: FadeSwitcher(alignment: Alignment.topCenter, child: content),
    );
  }
}

/// Pinned pack marker. Upright it reads like a letter at small sizes, so it is tilted like on the website.
class _PinIcon extends StatelessWidget {
  const _PinIcon(this.icon, {this.size, this.color});

  final IconData icon;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: 0.6,
    child: Icon(icon, size: size, color: color),
  );
}
