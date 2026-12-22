import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/search_models.dart';
import '../widgets/common.dart';
import '../widgets/filters.dart';
import '../widgets/level_card.dart';
import '../widgets/motion.dart';
import '../widgets/page_layout.dart';
import '../app_shortcuts.dart';
import '../widgets/smooth_scroll.dart';
import 'browse_page.dart';

class LevelsPage extends StatefulWidget {
  const LevelsPage({super.key});

  @override
  State<LevelsPage> createState() => _LevelsPageState();
}

class _LevelsPageState extends State<LevelsPage> {
  /// Start loading the next page when this close to the end.
  static const _loadMoreThreshold = 600.0;

  /// On a new search, closer than this animates to the top; farther jumps.
  static const _animateToTopLimit = 1500.0;

  final _scroll = SmoothScrollController();
  final _search = TextEditingController();
  int _lastGeneration = -1;

  /// Incremented when new results arrive; part of the card keys so new results replay the entrance animation.
  int _resultsVersion = 0;
  bool _wasSearching = false;

  /// Cards before this index were already shown, so they are built without the animation.
  int _shownCount = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!mounted || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < _loadMoreThreshold) AppScope.of(context).levels.loadMore();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final levels = app.levels;

    // The status message changes often during downloads. Not listening to the app here
    // keeps the whole list from rebuilding on every progress update.
    final content = ListenableBuilder(
      listenable: levels,
      builder: (context, _) {
        _afterBuild(levels);

        final catalog = levels.catalog;
        return FadeSwitcher(
          duration: Motion.slow,
          child: catalog == null
              ? ListenableBuilder(
                  key: const ValueKey('startup'),
                  listenable: app,
                  builder: (context, _) => _StartupState(error: app.startupError, onRetry: app.initialize),
                )
              : KeyedSubtree(key: const ValueKey('content'), child: _buildContent(levels, catalog)),
        );
      },
    );
    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: app.startupError != null ? app.initialize : levels.search),
      child: content,
    );
  }

  Widget _buildContent(LevelsController levels, DifficultyCatalog catalog) => SmoothScrollbar(
    controller: _scroll,
    toTopButton: true,
    builder: (context, behavior) => CustomScrollView(
      controller: _scroll,
      scrollBehavior: behavior,
      slivers: [
        PageSection(
          child: const Padding(padding: EdgeInsets.only(top: 24), child: _Header()),
        ),
        PageSection(
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _Toolbar(levels: levels, searchController: _search),
          ),
        ),
        PageSection(
          child: Reveal(
            visible: levels.filterOpen,
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: _LevelFilters(levels: levels, catalog: catalog),
            ),
          ),
        ),
        PageSection(
          child: Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: _ResultsHeader(levels: levels),
          ),
        ),
        // Dim the previous results while a new search runs.
        SliverAnimatedOpacity(
          opacity: levels.isSearching && levels.levels.isNotEmpty ? 0.45 : 1,
          duration: Motion.medium,
          sliver: _LevelRows(
            scroll: _scroll,
            compact: levels.compact,
            count: levels.levels.length,
            itemBuilder: (context, index) {
              final level = levels.levels[index];
              final isNew = index >= _shownCount;
              return Appear(
                key: ValueKey((_resultsVersion, level.id)),
                animate: isNew,
                // Stagger cards that appear together.
                delay: Duration(milliseconds: 35 * (index - _shownCount).clamp(0, 10)),
                child: LevelCard(level: level, compact: levels.compact),
              );
            },
          ),
        ),
        PageSection(child: _Footer(levels: levels)),
      ],
    ),
  );

  /// Post-build work: prepare animations for new results, sync the search box, scroll
  /// to the top on a new search, and load more if the screen isn't full.
  void _afterBuild(LevelsController levels) {
    final generationChanged = levels.searchGeneration != _lastGeneration;
    _lastGeneration = levels.searchGeneration;

    if (_wasSearching && !levels.isSearching) {
      _resultsVersion++;
      _shownCount = 0;
    }
    _wasSearching = levels.isSearching;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _shownCount = levels.levels.length;

      if (_search.text != levels.searchText) {
        _search.value = TextEditingValue(
          text: levels.searchText,
          selection: TextSelection.collapsed(offset: levels.searchText.length),
        );
      }
      if (generationChanged && _scroll.hasClients && _scroll.offset > 0) {
        if (_scroll.offset < _animateToTopLimit) {
          _scroll.animateTo(0, duration: Motion.slow, curve: Motion.curve);
        } else {
          _scroll.jumpTo(0);
        }
      }
      if (levels.hasMore && !levels.isLoadingMore) _maybeLoadMore();
    });
  }
}

/// The level cards. Switching to compact view or back animates their height and keeps the card at the top in place.
class _LevelRows extends StatefulWidget {
  const _LevelRows({required this.scroll, required this.compact, required this.count, required this.itemBuilder});

  final ScrollController scroll;
  final bool compact;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_LevelRows> createState() => _LevelRowsState();
}

class _LevelRowsState extends State<_LevelRows> {
  final _list = GlobalKey();
  late double _extent = _target;

  double get _target => LevelCard.heightOf(compact: widget.compact) + PageRows.gap;

  /// Scrolls along with the changing row height, so the same card stays at the top.
  void _follow(double extent) {
    final before = _extent;
    _extent = extent;
    final list = _list.currentContext?.findRenderObject();
    if (extent == before || list is! RenderSliver || list.geometry == null || !widget.scroll.hasClients) return;
    final position = widget.scroll.position;
    final scrolled = position.pixels - list.constraints.precedingScrollExtent;
    if (scrolled > 0) position.correctPixels(position.pixels + scrolled * (extent / before - 1));
  }

  @override
  Widget build(BuildContext context) {
    // Made here, not in the animation, so the cards aren't rebuilt on every frame of it.
    final delegate = SliverChildBuilderDelegate(
      childCount: widget.count,
      // Cards animate their own height, in step with the rows, so they aren't forced into the row's height.
      (context, index) => OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: 0,
        maxHeight: double.infinity,
        child: PageRows.row(widget.itemBuilder(context, index)),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _target),
      duration: Motion.medium,
      curve: Motion.curve,
      builder: (context, extent, _) {
        _follow(extent);
        return SliverFixedExtentList(key: _list, itemExtent: extent, delegate: delegate);
      },
    );
  }
}

class _StartupState extends StatelessWidget {
  const _StartupState({required this.error, required this.onRetry});

  final String? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: FadeSwitcher(
      child: error == null
          ? EmptyState(
              key: const ValueKey('loading'),
              icon: const CircularProgressIndicator(),
              title: l10n.loadingDifficulties,
            )
          : EmptyState(
              key: const ValueKey('error'),
              icon: const Icon(Icons.cloud_off),
              title: l10n.couldntConnectToThe,
              message: error,
              action: FilledButton(onPressed: onRetry, child: Text(l10n.retry)),
            ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.levels, style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          l10n.findLevelsOnTUF,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

// ───────────────────────── Search / sort / filter buttons ─────────────────────────

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.levels, required this.searchController});

  final LevelsController levels;
  final TextEditingController searchController;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: BrowseSearchBar(
            controller: searchController,
            hint: l10n.searchBySongArtist,
            onChanged: levels.setSearchText,
            onSubmitted: levels.search,
          ),
        ),
        const SizedBox(width: 12),
        SortMenu<SortOption>(
          values: sortOptions,
          labelOf: (option) => option.label,
          selected: levels.sort,
          onChanged: levels.setSort,
        ),
        const SizedBox(width: 8),
        OrderButton(descending: !levels.ascending, onPressed: levels.toggleOrder),
        const SizedBox(width: 8),
        FilterButton(open: levels.filterOpen, count: levels.activeFilterCount, onPressed: levels.toggleFilterOpen),
      ],
    );
  }
}

// ───────────────────────── Filters ─────────────────────────

class _LevelFilters extends StatelessWidget {
  const _LevelFilters({required this.levels, required this.catalog});

  final LevelsController levels;
  final DifficultyCatalog catalog;

  /// In the order all, yes, no.
  static const _states = [FilterState.show, FilterState.only, FilterState.hide];

  @override
  Widget build(BuildContext context) => FilterCard(
    active: levels.activeFilterCount > 0,
    onReset: levels.resetFilters,
    children: [
      DifficultyFilterHeader(choice: levels, catalog: catalog),
      const SizedBox(height: 8),
      // Three pickers on the left, the Q difficulty slider on the right (when Q is included).
      Row(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterPicker<String>(
                label: l10n.specialDifficulties,
                description: l10n.selectedDifficultiesAreShown,
                groups: [
                  for (final group in catalog.specialGroups)
                    (
                      title: group.title,
                      items: [for (final d in group.items) (value: d.name, name: d.name, icon: d.icon)],
                    ),
                ],
                selected: levels.selectedSpecials,
                onToggle: levels.toggleSpecial,
                onClear: levels.toggleAllSpecials,
                onSelectAll: levels.toggleAllSpecials,
              ),
              FilterPicker.facet(
                label: l10n.curationTypes,
                description: l10n.findByTheGrades,
                catalog: levels.curationCatalog,
                selected: levels.selectedCurationIds,
                matchAll: levels.curationsMatchAll,
                onToggle: levels.toggleCuration,
                onClear: levels.clearCurations,
                onMatchAllChanged: levels.setCurationsMatchAll,
              ),
              FilterPicker.facet(
                label: l10n.tags,
                description: l10n.findByTheTags,
                catalog: levels.tagCatalog,
                selected: levels.selectedTagIds,
                matchAll: levels.tagsMatchAll,
                onToggle: levels.toggleTag,
                onClear: levels.clearTags,
                onMatchAllChanged: levels.setTagsMatchAll,
              ),
            ],
          ),
          const SizedBox(width: 24),
          Expanded(
            child: QDifficultySlider(choice: levels, catalog: catalog),
          ),
        ],
      ),
      const Divider(height: 32),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Expanded(
            child: FilterOption(
              label: l10n.clearedFilter,
              expand: true,
              values: _states,
              labelOf: (value) => switch (value) {
                FilterState.show => l10n.filterAll,
                FilterState.only => l10n.clearedFilterYes,
                FilterState.hide => l10n.clearedFilterNo,
              },
              selected: levels.clearedFilter,
              onChanged: levels.setClearedFilter,
            ),
          ),
          Expanded(
            child: FilterOption(
              label: l10n.downloadFilter,
              expand: true,
              values: _states,
              labelOf: (value) => switch (value) {
                FilterState.show => l10n.filterAll,
                FilterState.only => l10n.downloadFilterYes,
                FilterState.hide => l10n.downloadFilterNo,
              },
              selected: levels.availableDlFilter,
              onChanged: levels.setAvailableDlFilter,
            ),
          ),
        ],
      ),
    ],
  );
}

class _ResultsHeader extends StatelessWidget {
  const _ResultsHeader({required this.levels});

  final LevelsController levels;

  @override
  Widget build(BuildContext context) {
    final text = levels.hasSearched && levels.error == null ? l10n.levelCount(levels.total) : '';

    return Row(
      children: [
        FadeSwitcher(
          alignment: Alignment.centerLeft,
          child: Text(text, key: ValueKey(text), style: Theme.of(context).textTheme.titleSmall),
        ),
        AnimatedOpacity(
          opacity: levels.isSearching ? 1 : 0,
          duration: Motion.medium,
          // Merely making it transparent keeps it spinning and repainting every frame while invisible.
          child: TickerMode(
            enabled: levels.isSearching,
            child: const Padding(
              padding: EdgeInsets.only(left: 12),
              child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
        ),
        const Spacer(),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, icon: const Icon(Icons.view_agenda_outlined), tooltip: l10n.detailedView),
            ButtonSegment(value: true, icon: const Icon(Icons.view_headline), tooltip: l10n.compactView),
          ],
          selected: {levels.compact},
          onSelectionChanged: (selection) => levels.setCompact(selection.first),
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.levels});

  final LevelsController levels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final Widget content;
    if (levels.error case final message?) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadTheList,
          message: message,
          action: FilledButton(onPressed: levels.search, child: Text(l10n.retry)),
        ),
      );
    } else if (levels.loadMoreError case final message?) {
      content = LoadMoreError(key: const ValueKey('more-error'), message: message, onRetry: levels.retryLoadMore);
    } else if (levels.isLoadingMore || (levels.isSearching && levels.levels.isEmpty)) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (levels.hasSearched && !levels.isSearching && levels.levels.isEmpty) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.search_off),
          title: l10n.noLevelsMatch,
          message: l10n.tryADifferentSearch,
        ),
      );
    } else if (!levels.hasMore && levels.levels.isNotEmpty && !levels.isSearching) {
      content = Padding(
        key: const ValueKey('end'),
        padding: const EdgeInsets.all(16),
        child: Text(
          l10n.allLevelsLoaded,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 32),
      child: AnimatedSize(
        duration: Motion.medium,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: FadeSwitcher(alignment: Alignment.topCenter, child: content),
      ),
    );
  }
}
