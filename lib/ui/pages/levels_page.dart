import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/models/search_models.dart';
import '../widgets/common.dart';
import '../widgets/connected_buttons.dart';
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
  LevelsController? _levels;
  int _lastGeneration = -1;

  /// Incremented when new results arrive; part of the card keys so new results replay the entrance animation.
  int _resultsVersion = 0;
  bool _wasSearching = false;
  FilterState _lastInstalledFilter = FilterState.show;

  /// Cards before this index were already shown, so they are built without the animation.
  int _shownCount = 0;
  int _autoLoadedPages = 0;
  bool _postFrameScheduled = false;
  bool _pendingScrollToTop = false;

  static const _maxAutoLoadedPages = 5;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    _autoLoadedPages = 0;
    _maybeLoadMore();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final levels = AppScope.of(context).levels;
    if (!identical(levels, _levels)) {
      _levels?.removeListener(_onLevelsChanged);
      _levels = levels..addListener(_onLevelsChanged);
      _lastGeneration = levels.searchGeneration;
      _wasSearching = levels.isSearching;
      _lastInstalledFilter = levels.installedFilter;
      _shownCount = levels.levels.length;
      if (_search.text != levels.searchText) _search.text = levels.searchText;
      _schedulePostFrame();
    }
  }

  @override
  void dispose() {
    _levels?.removeListener(_onLevelsChanged);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onLevelsChanged() {
    final levels = _levels;
    if (levels == null) return;
    if (levels.searchGeneration != _lastGeneration) {
      _lastGeneration = levels.searchGeneration;
      _autoLoadedPages = 0;
      _pendingScrollToTop = true;
    }
    if ((_wasSearching && !levels.isSearching) || levels.installedFilter != _lastInstalledFilter) {
      _resultsVersion++;
      _shownCount = 0;
      _autoLoadedPages = 0;
    }
    _wasSearching = levels.isSearching;
    _lastInstalledFilter = levels.installedFilter;
    _schedulePostFrame();
  }

  void _schedulePostFrame() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      final levels = _levels;
      if (!mounted || levels == null) return;
      final visible = _visibleLevels(levels, AppScope.of(context).library);
      _shownCount = visible.length;

      if (_search.text != levels.searchText) {
        _search.value = TextEditingValue(
          text: levels.searchText,
          selection: TextSelection.collapsed(offset: levels.searchText.length),
        );
      }
      if (_pendingScrollToTop) {
        _pendingScrollToTop = false;
        if (_scroll.hasClients && _scroll.offset > 0) {
          if (_scroll.offset < _animateToTopLimit) {
            _scroll.animateTo(0, duration: Motion.slow, curve: Motion.curve);
          } else {
            _scroll.jumpTo(0);
          }
        }
      }
      if (levels.hasMore && !levels.isLoadingMore && _canAutoLoadMore(levels, AppScope.of(context).library)) {
        _maybeLoadMore(auto: true);
      }
    });
  }

  bool _canAutoLoadMore(LevelsController levels, LibraryController library) {
    if (levels.installedFilter == FilterState.show) return true;
    if (levels.installedFilter == FilterState.only && library.installedCount == 0) return false;
    return _autoLoadedPages < _maxAutoLoadedPages;
  }

  void _maybeLoadMore({bool auto = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final app = AppScope.of(context);
    if (auto && !_canAutoLoadMore(app.levels, app.library)) return;
    if (_scroll.position.extentAfter < _loadMoreThreshold) {
      if (auto && app.levels.installedFilter != FilterState.show) _autoLoadedPages++;
      app.levels.loadMore();
    }
  }

  List<Level> _visibleLevels(LevelsController levels, LibraryController library) => switch (levels.installedFilter) {
    FilterState.show => levels.levels,
    FilterState.only => [
      for (final level in levels.levels)
        if (library.isInstalled(level.id)) level,
    ],
    FilterState.hide => [
      for (final level in levels.levels)
        if (!library.isInstalled(level.id)) level,
    ],
  };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final levels = app.levels;

    // The status message changes often during downloads. Not listening to the app here
    // keeps the whole list from rebuilding on every progress update.
    final content = ListenableBuilder(
      listenable: Listenable.merge([levels, app.library]),
      builder: (context, _) {
        final catalog = levels.catalog;
        return FadeSwitcher(
          duration: Motion.slow,
          child: catalog == null
              ? ListenableBuilder(
                  key: const ValueKey('startup'),
                  listenable: app,
                  builder: (context, _) => _StartupState(error: app.startupError, onRetry: app.initialize),
                )
              : KeyedSubtree(
                  key: const ValueKey('content'),
                  child: _buildContent(levels, app.library, catalog),
                ),
        );
      },
    );
    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: app.startupError != null ? app.initialize : levels.search),
      child: content,
    );
  }

  Widget _buildContent(LevelsController levels, LibraryController library, DifficultyCatalog catalog) {
    final visible = _visibleLevels(levels, library);
    return SmoothScrollbar(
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
                title: l10n.levels,
                trailing: [IconButton(tooltip: l10n.refresh, onPressed: levels.search, icon: const Icon(Icons.refresh))],
              ),
            ),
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
            child: Reveal(
              visible: !levels.filterOpen && levels.activeFilterCount > 0,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _ActiveFilterSummary(levels: levels, catalog: catalog),
              ),
            ),
          ),
          PageSection(
            child: Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: _ResultsHeader(levels: levels, visibleCount: visible.length),
            ),
          ),
          // Dim the previous results while a new search runs.
          SliverAnimatedOpacity(
            opacity: levels.isSearching && visible.isNotEmpty ? 0.45 : 1,
            duration: Motion.medium,
            curve: Motion.standard,
            sliver: _LevelRows(
              scroll: _scroll,
              compact: levels.compact,
              count: visible.length,
              itemBuilder: (context, index) {
                final level = visible[index];
                final isNew = index >= _shownCount;
                return Appear(
                  key: ValueKey((_resultsVersion, level.id)),
                  animate: isNew,
                  // Stagger cards that appear together.
                  delay: Appear.stagger(index - _shownCount),
                  child: LevelCard(level: level, compact: levels.compact),
                );
              },
            ),
          ),
          PageSection(child: _Footer(levels: levels, visibleCount: visible.length)),
        ],
      ),
    );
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
          ? EmptyState.loading(key: const ValueKey('loading'), title: l10n.loadingDifficulties)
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

/// Summary chips of active filters shown while the filter card is collapsed, each removable with one click.
class _ActiveFilterSummary extends StatelessWidget {
  const _ActiveFilterSummary({required this.levels, required this.catalog});

  final LevelsController levels;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) {
    final pgu = catalog.pgu;
    final q = catalog.q;
    final chips = <Widget>[];

    if (pgu.isNotEmpty && (levels.pguLower != 0 || levels.pguUpper != pgu.length - 1)) {
      chips.add(
        InputChip(
          label: Text('${pgu[levels.pguLower].name} – ${pgu[levels.pguUpper].name}'),
          onDeleted: () => levels.setPguRange(0, pgu.length - 1),
        ),
      );
    }
    if (levels.includeQ) {
      final qLabel = q.isNotEmpty ? 'Q: ${q[levels.qLower].name} – ${q[levels.qUpper].name}' : l10n.includeQDifficulties;
      chips.add(InputChip(label: Text(qLabel), onDeleted: () => levels.setIncludeQ(false)));
    }
    for (final name in levels.selectedSpecials) {
      chips.add(InputChip(label: Text(name), onDeleted: () => levels.toggleSpecial(name)));
    }
    if (levels.curationCatalog case final curations?) {
      for (final item in curations.resolve(levels.selectedCurationIds)) {
        chips.add(InputChip(label: Text(item.name), onDeleted: () => levels.toggleCuration(item.id)));
      }
    }
    if (levels.tagCatalog case final tags?) {
      for (final item in tags.resolve(levels.selectedTagIds)) {
        chips.add(InputChip(label: Text(item.name), onDeleted: () => levels.toggleTag(item.id)));
      }
    }
    if (levels.clearedFilter != FilterState.show) {
      final state = levels.clearedFilter == FilterState.only ? l10n.clearedFilterYes : l10n.clearedFilterNo;
      chips.add(
        InputChip(
          label: Text('${l10n.clearedFilter}: $state'),
          onDeleted: () => levels.setClearedFilter(FilterState.show),
        ),
      );
    }
    if (levels.availableDlFilter != FilterState.show) {
      final state = levels.availableDlFilter == FilterState.only ? l10n.downloadFilterYes : l10n.downloadFilterNo;
      chips.add(
        InputChip(
          label: Text('${l10n.downloadFilter}: $state'),
          onDeleted: () => levels.setAvailableDlFilter(FilterState.show),
        ),
      );
    }
    if (levels.installedFilter != FilterState.show) {
      final state = levels.installedFilter == FilterState.only ? l10n.installedFilterYes : l10n.installedFilterNo;
      chips.add(
        InputChip(
          label: Text('${l10n.installedFilter}: $state'),
          onDeleted: () => levels.setInstalledFilter(FilterState.show),
        ),
      );
    }

    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ...chips,
        TextButton(onPressed: levels.resetFilters, child: Text(l10n.resetFilters)),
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
              FilterPicker.specials(choice: levels, catalog: catalog),
              FilterPicker.facet(
                label: l10n.curationTypes,
                catalog: levels.curationCatalog,
                selected: levels.selectedCurationIds,
                matchAll: levels.curationsMatchAll,
                onToggle: levels.toggleCuration,
                onClear: levels.clearCurations,
                onMatchAllChanged: levels.setCurationsMatchAll,
              ),
              FilterPicker.facet(
                label: l10n.tags,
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
          Expanded(
            child: FilterOption(
              label: l10n.installedFilter,
              expand: true,
              values: _states,
              labelOf: (value) => switch (value) {
                FilterState.show => l10n.filterAll,
                FilterState.only => l10n.installedFilterYes,
                FilterState.hide => l10n.installedFilterNo,
              },
              selected: levels.installedFilter,
              onChanged: levels.setInstalledFilter,
            ),
          ),
        ],
      ),
    ],
  );
}

class _ResultsHeader extends StatelessWidget {
  const _ResultsHeader({required this.levels, required this.visibleCount});

  final LevelsController levels;
  final int visibleCount;

  @override
  Widget build(BuildContext context) {
    final text = levels.hasSearched && levels.error == null
        ? l10n.levelCount(levels.installedFilter == FilterState.show ? levels.total : visibleCount)
        : '';

    return Row(
      children: [
        ResultCount(text: text, replacing: levels.isSearching && visibleCount > 0),
        const Spacer(),
        ConnectedButtons<bool>(
          choices: [
            ConnectedChoice(false, icon: Icons.view_agenda_outlined, tooltip: l10n.detailedView),
            ConnectedChoice(true, icon: Icons.view_headline, tooltip: l10n.compactView),
          ],
          selected: levels.compact,
          onChanged: levels.setCompact,
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.levels, required this.visibleCount});

  final LevelsController levels;
  final int visibleCount;

  @override
  Widget build(BuildContext context) {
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
    } else if (levels.isLoadingMore || (levels.isSearching && visibleCount == 0)) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(16),
        child: Center(child: LoadingIndicator()),
      );
    } else if (levels.hasSearched && !levels.isSearching && visibleCount == 0) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.search_off), title: l10n.noLevelsMatch),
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
