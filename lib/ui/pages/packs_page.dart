import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/pack.dart';
import '../../core/models/pass.dart';
import '../widgets/common.dart';
import '../widgets/connected_buttons.dart';
import '../widgets/hover_tip.dart';
import '../widgets/labels.dart';
import '../widgets/level_card.dart';
import '../widgets/motion.dart';
import '../widgets/name_link.dart';
import '../widgets/raster_snapshot.dart';
import '../widgets/slide_overflow.dart';
import '../app_shortcuts.dart';
import '../widgets/smooth_scroll.dart';
import 'browse_page.dart';
import '../widgets/pack_progress.dart';
import '../widgets/page_layout.dart';
import '../widgets/profile_avatar.dart';
import '../theme.dart';

part 'pack_detail_view.dart';

/// Same width as [PageWidth], for slivers like the grid.
Widget _centeredSliver(Widget sliver) => SliverLayoutBuilder(
  builder: (context, constraints) {
    final side = max(PageWidth.gutter, (constraints.crossAxisExtent - pageMaxWidth) / 2 + PageWidth.gutter);
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: side),
      sliver: sliver,
    );
  },
);

/// Community level packs. Tapping a pack opens its contents on top of the list.
class PacksPage extends StatefulWidget {
  const PacksPage({super.key});

  @override
  State<PacksPage> createState() => _PacksPageState();
}

class _PacksPageState extends State<PacksPage> {
  @override
  Widget build(BuildContext context) {
    final packs = AppScope.of(context).packs;

    return ListenableBuilder(
      listenable: packs,
      builder: (context, _) {
        final opened = packs.openedPack != null;
        return Stack(
          fit: StackFit.expand,
          children: [
            // The list stays alive so its scroll position is kept when coming back.
            Offstage(
              offstage: opened,
              child: TickerMode(
                enabled: !opened,
                child: _PackList(packs: packs),
              ),
            ),
            FadeSwitcher(
              child: opened
                  ? _PackDetailView(key: ValueKey(packs.openedPack!.id), packs: packs)
                  : const SizedBox.shrink(key: ValueKey('none')),
            ),
          ],
        );
      },
    );
  }
}

// ───────────────────────── Pack list ─────────────────────────

class _PackList extends StatefulWidget {
  const _PackList({required this.packs});

  final PacksController packs;

  @override
  State<_PackList> createState() => _PackListState();
}

class _PackListState extends State<_PackList> {
  static const _loadMoreThreshold = 600.0;

  final _scroll = SmoothScrollController();
  final _search = TextEditingController();

  /// Incremented when new results arrive; part of the card keys so new results replay the entrance animation.
  int _resultsVersion = 0;
  bool _wasSearching = false;

  /// Cards before this index were already shown, so they are built without the animation.
  int _shownCount = 0;
  bool _postFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    _shownCount = widget.packs.packs.length;
    _wasSearching = widget.packs.isSearching;
    _search.text = widget.packs.query;
    widget.packs.addListener(_onPacksChanged);
    _scroll.addListener(_maybeLoadMore);
    _schedulePostFrame();
  }

  @override
  void didUpdateWidget(_PackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packs != widget.packs) {
      oldWidget.packs.removeListener(_onPacksChanged);
      widget.packs.addListener(_onPacksChanged);
      _shownCount = widget.packs.packs.length;
      _wasSearching = widget.packs.isSearching;
      _schedulePostFrame();
    }
  }

  @override
  void dispose() {
    widget.packs.removeListener(_onPacksChanged);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onPacksChanged() {
    final packs = widget.packs;
    if (_wasSearching && !packs.isSearching) {
      _resultsVersion++;
      _shownCount = 0;
    }
    _wasSearching = packs.isSearching;
    _schedulePostFrame();
  }

  void _schedulePostFrame() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (!mounted) return;
      final packs = widget.packs;
      _shownCount = packs.packs.length;
      if (packs.hasMore && !packs.isLoadingMore && !packs.isSearching) _maybeLoadMore();
      // Sync the search box when the query was set elsewhere (a profile's "View user's packs").
      if (_search.text != packs.query) _search.text = packs.query;
    });
  }

  void _maybeLoadMore() {
    if (_scroll.hasClients && _scroll.position.extentAfter < _loadMoreThreshold) widget.packs.loadMore();
  }

  @override
  Widget build(BuildContext context) {
    final packs = widget.packs;

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: packs.search),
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
                child: PageTitle(
                  title: l10n.levelPacks,
                  trailing: [
                    IconButton(tooltip: l10n.refresh, onPressed: packs.search, icon: const Icon(Icons.refresh)),
                  ],
                ),
              ),
            ),
            PageSection(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: _ListToolbar(packs: packs, searchController: _search),
              ),
            ),
            PageSection(
              child: Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ResultCount(
                    text: packs.hasSearched && packs.error == null ? l10n.packCount(packs.total) : '',
                    replacing: packs.isSearching && packs.packs.isNotEmpty,
                  ),
                ),
              ),
            ),
            _centeredSliver(
              SliverAnimatedOpacity(
                opacity: packs.isSearching && packs.packs.isNotEmpty ? 0.45 : 1,
                duration: Motion.medium,
                curve: Motion.standard,
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 400,
                    mainAxisExtent: _PackCard.height,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                  ),
                  itemCount: packs.packs.length,
                  itemBuilder: (context, index) {
                    final pack = packs.packs[index];
                    return Appear(
                      key: ValueKey((_resultsVersion, pack.id)),
                      animate: index >= _shownCount,
                      delay: Appear.stagger(index - _shownCount),
                      child: _PackCard(pack: pack, onOpen: () => packs.open(pack)),
                    );
                  },
                ),
              ),
            ),
            PageSection(child: _ListFooter(packs: packs)),
          ],
        ),
      ),
    );
  }
}

class _ListToolbar extends StatelessWidget {
  const _ListToolbar({required this.packs, required this.searchController});

  final PacksController packs;
  final TextEditingController searchController;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: BrowseSearchBar(
          controller: searchController,
          hint: l10n.searchByPackName,
          onChanged: packs.setQuery,
          onSubmitted: packs.search,
        ),
      ),
      const SizedBox(width: 12),
      SortMenu<PackSort>(
        values: PackSort.values,
        labelOf: (sort) => sort.label,
        selected: packs.sort,
        onChanged: packs.setSort,
      ),
      const SizedBox(width: 8),
      OrderButton(descending: packs.descending, onPressed: packs.toggleOrder),
    ],
  );
}

class _ListFooter extends StatelessWidget {
  const _ListFooter({required this.packs});

  final PacksController packs;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (packs.error case final error?) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadPacks,
          message: error,
          action: FilledButton(onPressed: packs.search, child: Text(l10n.retry)),
        ),
      );
    } else if (packs.loadMoreError case final message?) {
      content = LoadMoreError(key: const ValueKey('more-error'), message: message, onRetry: packs.retryLoadMore);
    } else if (packs.isLoadingMore || (packs.isSearching && packs.packs.isEmpty)) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(24),
        child: Center(child: LoadingIndicator()),
      );
    } else if (packs.hasSearched && !packs.isSearching && packs.packs.isEmpty) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.search_off), title: l10n.noPacksFound),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      child: AnimatedSize(
        duration: Motion.medium,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: FadeSwitcher(alignment: Alignment.topCenter, child: content),
      ),
    );
  }
}

/// One pack card: an accent bar on top and a preview of the first few levels.
class _PackCard extends StatelessWidget {
  const _PackCard({required this.pack, required this.onOpen});

  static const height = 272.0;
  static const _previewCount = 3;

  final LevelPack pack;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalog = AppScope.of(context).levels.catalog;
    final shown = pack.preview.take(_previewCount).toList();
    final int more = pack.levelCount - shown.length;

    return HoverCard(
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
      background: (context, hovered) => Align(
        alignment: Alignment.topCenter,
        child: _PackCardBar(pack: pack, hovered: hovered),
      ),
      child: SizedBox(
        height: height - 30,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PackIcon(url: pack.iconUrl, size: 52),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Keep it to one line and let it scroll when too long (two lines exceed the card height).
                      SizedBox(
                        height: 26,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SlideOverflow(child: slidingText(pack.name, style: theme.textTheme.titleMedium)),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _LevelCountLine(pack: pack),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _Likes(count: pack.favoritesCount),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: PackOwnerLink(
                owner: pack.owner,
                avatar: ProfileAvatar(avatar: AvatarUrls(primary: pack.owner?.avatarUrl), size: 26),
              ),
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
            const SizedBox(height: 10),
            for (final level in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _PreviewRow(song: level.song, icon: catalog?.byId(level.diffId)?.icon),
              ),
            if (more == 1)
              if (pack.preview.length > _previewCount)
                _PreviewRow(
                  song: pack.preview[_previewCount].song,
                  icon: catalog?.byId(pack.preview[_previewCount].diffId)?.icon,
                )
              else
                Expanded(child: _LastLevelRow(pack: pack, previewCount: _previewCount))
            else if (more > 1) ...[
              const Spacer(),
              _MoreLevels(pack: pack, previewCount: _previewCount, more: more),
            ],
          ],
        ),
      ),
    );
  }
}

/// When only one level sits past the preview, show it as a fourth row instead of a "+1 more" footer.
/// Falls back to "+1 more" if pack contents fail to load.
class _LastLevelRow extends StatelessWidget {
  const _LastLevelRow({required this.pack, required this.previewCount});

  final LevelPack pack;
  final int previewCount;

  @override
  Widget build(BuildContext context) {
    final packs = AppScope.of(context).packs;
    final catalog = AppScope.of(context).levels.catalog;
    final theme = Theme.of(context);
    final textStyle = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return FutureBuilder<LevelPackDetail?>(
      initialData: packs.cachedDetail(pack.id),
      future: packs.detailFor(pack.id),
      builder: (context, snapshot) {
        final detail = snapshot.data;
        final Widget content;
        if (detail != null) {
          final shownIds = {for (final level in pack.preview.take(previewCount)) level.id};
          final remaining = [
            for (final entry in detail.allLevels)
              if (!shownIds.contains(entry.level.id)) entry.level,
          ];
          if (remaining.length == 1) {
            final level = remaining.first;
            content = SizedBox.expand(
              key: ValueKey(level.id),
              child: Align(
                alignment: Alignment.topCenter,
                child: _PreviewRow(song: level.song, icon: catalog?.byId(level.diffId)?.icon),
              ),
            );
          } else if (remaining.length > 1) {
            content = SizedBox.expand(
              key: const ValueKey('more'),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: _MoreLevels(pack: pack, previewCount: previewCount, more: remaining.length),
              ),
            );
          } else {
            content = const SizedBox.shrink(key: ValueKey('none'));
          }
        } else if (snapshot.connectionState == ConnectionState.done) {
          content = SizedBox.expand(
            key: const ValueKey('fallback'),
            child: Align(
              alignment: Alignment.bottomRight,
              child: SizedBox(
                height: 24,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(l10n.moreCount(1), style: textStyle),
                ),
              ),
            ),
          );
        } else {
          content = const SizedBox.shrink(key: ValueKey('loading'));
        }
        return FadeSwitcher(alignment: Alignment.topLeft, child: content);
      },
    );
  }
}

/// Levels after the titled preview: overlapping difficulty icons on one line, followed by "+N more".
///
/// - N counts every level except the titled preview (including those shown as icons).
/// - Icons fill the space up to the "+N more" text. Levels that don't fit are only counted in N.
///
/// List responses only include the first few levels, so the pack contents are fetched when the card is shown.
class _MoreLevels extends StatelessWidget {
  const _MoreLevels({required this.pack, required this.previewCount, required this.more});

  static const _iconSize = 20.0;

  /// Icon spacing, narrower than an icon so they overlap.
  static const _step = 13.0;

  /// Gap between the icons and the text.
  static const _gap = 8.0;

  /// Extra icons drawn past the available space; they fade out at the cut.
  static const _overflowIcons = 3;

  final LevelPack pack;
  final int previewCount;
  final int more;

  @override
  Widget build(BuildContext context) {
    final packs = AppScope.of(context).packs;
    final catalog = AppScope.of(context).levels.catalog;
    final theme = Theme.of(context);
    final textStyle = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return SizedBox(
      height: 24,
      child: FutureBuilder<LevelPackDetail?>(
        initialData: packs.cachedDetail(pack.id),
        future: packs.detailFor(pack.id),
        builder: (context, snapshot) {
          final detail = snapshot.data;
          // Skip levels already in the preview, keeping the pack order.
          final shownIds = {for (final level in pack.preview.take(previewCount)) level.id};
          final icons = [
            if (detail != null)
              for (final entry in detail.allLevels)
                if (!shownIds.contains(entry.level.id)) catalog?.byId(entry.level.diffId)?.icon,
          ];

          final label = l10n.moreCount(more);
          return LayoutBuilder(
            builder: (context, constraints) {
              // Measure the text so the icons end right before it.
              final painter = TextPainter(
                text: TextSpan(text: label, style: textStyle),
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final room = constraints.maxWidth - painter.width - _gap;
              painter.dispose();
              final fit = room < _iconSize ? 0 : ((room - _iconSize) / _step).floor() + 1;
              // Draw a little more than fits so the right edge fades out as if continuing.
              final count = min(icons.length, fit + _overflowIcons);

              return Row(
                children: [
                  // Keep the slot even without icons so they can animate in when the contents arrive.
                  _IconStrip(icons: icons.take(count).toList(), size: _iconSize, step: _step, maxWidth: max(0.0, room)),
                  // The text always sits at the right edge.
                  const Spacer(),
                  Text(label, style: textStyle),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// Accent bar on top of a pack card. Becomes a progress bar while that pack (or one of its folders) downloads.
class _PackCardBar extends StatelessWidget {
  const _PackCardBar({required this.pack, required this.hovered});

  final LevelPack pack;
  final bool hovered;

  static const _height = 3.0;

  /// Slightly thicker while downloading so it stands out.
  static const _activeHeight = 4.0;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final color = Theme.of(context).colorScheme.primary;
    final download = app.packs.download;

    if (download == null || download.packId != pack.id || download.finished) {
      return AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.standard,
        height: _height,
        color: color.withValues(alpha: hovered ? 1 : 0.55),
      );
    }

    return PackProgress(
      download: download,
      builder: (context, value, _) => SmoothProgress(
        value: value,
        builder: (context, value) => LinearProgressIndicator(
          value: value,
          minHeight: _activeHeight,
          // Flush with the edges of the card, so without the rounded ends and gaps.
          borderRadius: BorderRadius.zero,
          trackGap: 0,
          color: color,
          backgroundColor: color.withValues(alpha: 0.2),
        ),
      ),
    );
  }
}

/// Overlapping difficulty icons.
///
/// Dozens of overlapping icons are expensive to draw, so they are baked into one image once ([RasterSnapshot]).
/// When the pack contents first arrive, that image wipes in from the left: only the clip
/// changes each frame, so cards appearing together while scrolling stay cheap.
/// Packs fetched earlier show their icons right away without the animation.
/// Beyond [maxWidth], the right edge fades out like other overflowing content (without moving).
class _IconStrip extends StatefulWidget {
  const _IconStrip({required this.icons, required this.size, required this.step, required this.maxWidth});

  final List<String?> icons;
  final double size;
  final double step;
  final double maxWidth;

  @override
  State<_IconStrip> createState() => _IconStripState();
}

class _IconStripState extends State<_IconStrip> with SingleTickerProviderStateMixin {
  /// Starts finished (1) if the icons were there from the start.
  /// It must be created in initState: created lazily (late), it would only be created once icons appear,
  /// wrongly conclude they were there from the start, and skip the animation.
  late final AnimationController _controller;
  late final CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: Motion.slow, value: widget.icons.isEmpty ? 0 : 1);
    _curved = CurvedAnimation(parent: _controller, curve: Motion.enter);
  }

  bool _preparing = false;

  @override
  void didUpdateWidget(_IconStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Animate once when icons appear after being empty.
    if (widget.icons.isNotEmpty && _controller.value == 0 && !_controller.isAnimating && !_preparing) {
      _appear();
    }
  }

  /// Starts appearing only after every icon image has loaded
  /// (animating earlier grows empty slots and then the images pop in all at once).
  Future<void> _appear() async {
    _preparing = true;
    await NetworkIcon.precache(context, widget.icons, _StackedIcon.iconSize(widget.size));
    _preparing = false;
    if (!mounted) return;
    await _controller.forward().orCancel.catchError((_) {});
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icons = widget.icons;
    if (icons.isEmpty) return const SizedBox.shrink();

    final full = widget.size + (icons.length - 1) * widget.step;

    // The animation lives outside the baked image, so the image is drawn once and only reclipped.
    // (A fade would need an extra layer per card every frame, which costs more than the clip.)
    return ClipRect(
      clipper: _WipeClipper(_curved),
      child: RasterSnapshot(
        child: SizedBox(
          // Takes only what it needs, or the available width when overflowing. FadeEdges fades the overflowing end.
          width: min(full, widget.maxWidth),
          height: widget.size,
          child: FadeEdges(
            child: SizedBox(
              width: full,
              height: widget.size,
              child: Stack(
                children: [
                  for (var i = 0; i < icons.length; i++)
                    Positioned(
                      left: i * widget.step,
                      child: _StackedIcon(url: icons[i], size: widget.size),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the left [progress] fraction of its child.
class _WipeClipper extends CustomClipper<Rect> {
  _WipeClipper(this.progress) : super(reclip: progress);

  final Animation<double> progress;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * progress.value, size.height);

  @override
  bool shouldReclip(_WipeClipper oldClipper) => oldClipper.progress != progress;
}

/// One overlapping icon, ringed in the card color to separate it from the icon behind.
class _StackedIcon extends StatelessWidget {
  const _StackedIcon({required this.url, required this.size});

  /// Icon size without the ring. Precaching must use the same size to hit the same cached image.
  static double iconSize(double size) => size - 3;

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final back = Theme.of(context).colorScheme.surfaceContainerLow;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: back,
        border: Border.all(color: back, width: 1.5),
      ),
      child: NetworkIcon(url, size: iconSize(size)),
    );
  }
}

class _LevelCountLine extends StatelessWidget {
  const _LevelCountLine({required this.pack});

  final LevelPack pack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Text(l10n.levelCount(pack.levelCount), style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
        if (pack.isPinned) ...[
          const SizedBox(width: 6),
          HoverTip(
            message: l10n.pinnedPack,
            child: _PinIcon(Icons.push_pin_outlined, size: 16, color: muted),
          ),
        ],
      ],
    );
  }
}

class _Likes extends StatelessWidget {
  const _Likes({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) =>
      InfoChip(icon: Icons.favorite_border, label: formatNumber(count), tip: l10n.likeCount(count));
}

/// Preview row: difficulty icon and song name.
class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.song, required this.icon});

  final String song;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: Corners.small,
      ),
      child: Row(
        children: [
          NetworkIcon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: SlideOverflow(child: slidingText(song, style: theme.textTheme.bodySmall)),
          ),
        ],
      ),
    );
  }
}
