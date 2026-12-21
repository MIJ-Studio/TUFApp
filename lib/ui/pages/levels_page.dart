import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/search_models.dart';
import '../widgets/common.dart';
import '../widgets/difficulty_slider.dart';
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
              child: _FilterCard(levels: levels, catalog: catalog),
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
        DropdownMenu<SortOption>(
          // Recreate the menu when the sort changes from outside (like a reset) or the language changes.
          key: ValueKey((levels.sort.key, appLanguage)),
          initialSelection: levels.sort,
          label: Text(l10n.sort),
          width: 180,
          onSelected: (option) {
            if (option != null) levels.setSort(option);
          },
          dropdownMenuEntries: [
            for (final option in sortOptions) DropdownMenuEntry(value: option, label: option.label),
          ],
        ),
        const SizedBox(width: 8),
        OrderButton(descending: !levels.ascending, onPressed: levels.toggleOrder),
        const SizedBox(width: 8),
        FilterButton(open: levels.filterOpen, count: levels.activeFilterCount, onPressed: levels.toggleFilterOpen),
      ],
    );
  }
}

// ───────────────────────── Filter card ─────────────────────────

class _FilterCard extends StatelessWidget {
  const _FilterCard({required this.levels, required this.catalog});

  /// Width of one picker button; three sit side by side.
  static const _pickerWidth = 168.0;

  final LevelsController levels;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.difficulty, style: theme.textTheme.titleMedium),
                      Text(
                        l10n.dragTheSliderTo,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                FilterChip(
                  avatar: NetworkIcon(levels.qIconUrl, size: 18),
                  label: Text(l10n.includeQDifficulties),
                  selected: levels.includeQ,
                  onSelected: levels.setIncludeQ,
                ),
              ],
            ),
            const SizedBox(height: 12),
            DifficultySlider(
              difficulties: catalog.pgu,
              lower: levels.pguLower,
              upper: levels.pguUpper,
              onChanged: levels.setPguRange,
            ),
            const SizedBox(height: 8),
            // Three pickers on the left, the Q difficulty slider on the right (when Q is included).
            Row(
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: _pickerWidth,
                      child: _SpecialPicker(levels: levels),
                    ),
                    SizedBox(
                      width: _pickerWidth,
                      child: _FacetPicker(
                        label: l10n.curationTypes,
                        emptyLabel: l10n.noCurationTypes,
                        description: l10n.findByTheGrades,
                        catalog: levels.curationCatalog,
                        selected: levels.selectedCurationIds,
                        matchAll: levels.curationsMatchAll,
                        onToggle: levels.toggleCuration,
                        onClear: levels.clearCurations,
                        onMatchAllChanged: levels.setCurationsMatchAll,
                        levels: levels,
                      ),
                    ),
                    SizedBox(
                      width: _pickerWidth,
                      child: _FacetPicker(
                        label: l10n.tags,
                        emptyLabel: l10n.noTags,
                        description: l10n.findByTheTags,
                        catalog: levels.tagCatalog,
                        selected: levels.selectedTagIds,
                        matchAll: levels.tagsMatchAll,
                        onToggle: levels.toggleTag,
                        onClear: levels.clearTags,
                        onMatchAllChanged: levels.setTagsMatchAll,
                        levels: levels,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Reveal(
                    visible: levels.includeQ,
                    child: DifficultySlider(
                      difficulties: catalog.q,
                      lower: levels.qLower,
                      upper: levels.qUpper,
                      onChanged: levels.setQRange,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 32),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Labeled(
                    label: l10n.clearedLevels,
                    child: _StateChoice(value: levels.clearedFilter, onChanged: levels.setClearedFilter),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _Labeled(
                    label: l10n.downloadable,
                    child: _StateChoice(value: levels.availableDlFilter, onChanged: levels.setAvailableDlFilter),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: levels.resetAll,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.resetAll),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      child,
    ],
  );
}

class _StateChoice extends StatelessWidget {
  const _StateChoice({required this.value, required this.onChanged});

  final FilterState value;
  final ValueChanged<FilterState> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<FilterState>(
    showSelectedIcon: false,
    segments: [
      ButtonSegment(value: FilterState.show, label: Text(l10n.filterAll)),
      ButtonSegment(value: FilterState.hide, label: Text(l10n.filterHide)),
      ButtonSegment(value: FilterState.only, label: Text(l10n.filterOnly)),
    ],
    selected: {value},
    onSelectionChanged: (selection) => onChanged(selection.first),
  );
}

/// Picker button showing how many items are selected.
class _PickerButton extends StatelessWidget {
  const _PickerButton({required this.label, required this.count, required this.controller});

  final String label;
  final int count;
  final MenuController controller;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: () => controller.isOpen ? controller.close() : controller.open(),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(40),
      padding: const EdgeInsets.only(left: 16, right: 8),
    ),
    child: Row(
      children: [
        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          child: count > 0
              ? Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Badge(label: Text('$count')),
                )
              : const SizedBox.shrink(),
        ),
        AnimatedRotation(
          turns: controller.isOpen ? 0.5 : 0,
          duration: Motion.medium,
          curve: Motion.curve,
          child: const Icon(Icons.arrow_drop_down),
        ),
      ],
    ),
  );
}

/// Picker for id-based lists like tags and curation types.
class _FacetPicker extends StatelessWidget {
  const _FacetPicker({
    required this.label,
    required this.emptyLabel,
    required this.description,
    required this.catalog,
    required this.selected,
    required this.matchAll,
    required this.onToggle,
    required this.onClear,
    required this.onMatchAllChanged,
    required this.levels,
  });

  final String label;

  /// Shown on the disabled button when there is nothing to pick.
  final String emptyLabel;
  final String description;
  final FacetCatalog? catalog;
  final Set<int> selected;
  final bool matchAll;
  final ValueChanged<int> onToggle;
  final VoidCallback onClear;
  final ValueChanged<bool> onMatchAllChanged;
  final LevelsController levels;

  @override
  Widget build(BuildContext context) {
    final items = catalog;
    if (items == null || items.all.isEmpty) {
      return OutlinedButton(
        onPressed: null,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(40)),
        child: Text(emptyLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }

    return MenuAnchor(
      // Listen separately so changes made inside the menu show up immediately.
      menuChildren: [
        ListenableBuilder(
          listenable: levels,
          builder: (context, _) => _FacetPanel(
            title: label,
            description: description,
            catalog: items,
            selected: selected,
            matchAll: matchAll,
            onToggle: onToggle,
            onClear: onClear,
            onMatchAllChanged: onMatchAllChanged,
          ),
        ),
      ],
      builder: (context, controller, _) => _PickerButton(label: label, count: selected.length, controller: controller),
    );
  }
}

class _FacetPanel extends StatelessWidget {
  const _FacetPanel({
    required this.title,
    required this.description,
    required this.catalog,
    required this.selected,
    required this.matchAll,
    required this.onToggle,
    required this.onClear,
    required this.onMatchAllChanged,
  });

  final String title;
  final String description;
  final FacetCatalog catalog;
  final Set<int> selected;
  final bool matchAll;
  final ValueChanged<int> onToggle;
  final VoidCallback onClear;
  final ValueChanged<bool> onMatchAllChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 520,
        // There are many tags, so long lists scroll.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 440),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleMedium),
                          Text(
                            description,
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    TextButton(onPressed: selected.isEmpty ? null : onClear, child: Text(l10n.clearSelection)),
                  ],
                ),
                const SizedBox(height: 8),
                // Only meaningful with several selected.
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: false, label: Text(l10n.matchAny)),
                    ButtonSegment(value: true, label: Text(l10n.includeAll)),
                  ],
                  selected: {matchAll},
                  onSelectionChanged: (value) => onMatchAllChanged(value.first),
                ),
                for (final group in catalog.groups) ...[
                  const SizedBox(height: 12),
                  Text(group.title, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in group.items)
                        FilterChip(
                          avatar: NetworkIcon(item.icon, size: 20),
                          label: Text(item.name),
                          selected: selected.contains(item.id),
                          onSelected: (_) => onToggle(item.id),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpecialPicker extends StatelessWidget {
  const _SpecialPicker({required this.levels});

  final LevelsController levels;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    // Listen separately so changes made inside the menu show up immediately.
    menuChildren: [
      ListenableBuilder(
        listenable: levels,
        builder: (context, _) => _SpecialPanel(levels: levels),
      ),
    ],
    builder: (context, controller, _) =>
        _PickerButton(label: l10n.specialDifficulties, count: levels.selectedSpecials.length, controller: controller),
  );
}

class _SpecialPanel extends StatelessWidget {
  const _SpecialPanel({required this.levels});

  final LevelsController levels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.specialDifficulties, style: theme.textTheme.titleMedium),
                      Text(
                        l10n.selectedDifficultiesAreShown,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: levels.toggleAllSpecials,
                  child: Text(levels.selectedSpecials.isEmpty ? l10n.selectAll : l10n.deselectAll),
                ),
              ],
            ),
            for (final group in levels.specialGroups) ...[
              const SizedBox(height: 12),
              Text(group.title, style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final difficulty in group.items)
                    FilterChip(
                      avatar: NetworkIcon(difficulty.icon, size: 20),
                      label: Text(difficulty.name),
                      selected: levels.selectedSpecials.contains(difficulty.name),
                      onSelected: (_) => levels.toggleSpecial(difficulty.name),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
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
