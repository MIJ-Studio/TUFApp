import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/l10n.dart';
import '../core/models/difficulty.dart';
import '../core/models/facet.dart';
import '../core/models/level.dart';
import '../core/models/search_models.dart';
import '../core/tuf_api_client.dart';
import 'view_state.dart';
// ───────────────────────── Levels ─────────────────────────

class SortOption {
  const SortOption(this.key);

  final LevelSortKey key;

  String get label => switch (key) {
    LevelSortKey.recent => l10n.levelSortRecent,
    LevelSortKey.diff => l10n.levelSortDiff,
    LevelSortKey.clears => l10n.levelSortClears,
    LevelSortKey.totalClears => l10n.levelSortTotalClears,
    LevelSortKey.likes => l10n.levelSortLikes,
    LevelSortKey.baseScore => l10n.levelSortBaseScore,
    LevelSortKey.bpm => l10n.levelSortBpm,
    LevelSortKey.tiles => l10n.levelSortTiles,
    LevelSortKey.time => l10n.levelSortTime,
    LevelSortKey.random => l10n.levelSortRandom,
  };
}

/// The website's default list order: most clears first.
const defaultLevelSort = SortOption(LevelSortKey.clears);

const sortOptions = [
  SortOption(LevelSortKey.recent),
  SortOption(LevelSortKey.diff),
  SortOption(LevelSortKey.clears),
  SortOption(LevelSortKey.totalClears),
  SortOption(LevelSortKey.likes),
  SortOption(LevelSortKey.baseScore),
  SortOption(LevelSortKey.bpm),
  SortOption(LevelSortKey.tiles),
  SortOption(LevelSortKey.time),
  SortOption(LevelSortKey.random),
];

/// Search text, filters, sort and the infinite level list.
class LevelsController extends ChangeNotifier implements RemembersView, DifficultyChoice {
  LevelsController({required this.api, required this.onStatus});

  static const pageSize = 30;
  static const _searchDebounce = Duration(milliseconds: 500);

  final TufApiClient api;
  final void Function(String message) onStatus;

  DifficultyCatalog? catalog;

  // Search
  String _searchText = '';
  String _committedQuery = '';
  Timer? _debounceTimer;

  String get searchText => _searchText;
  bool get isSearchPending => _searchText.trim() != _committedQuery;

  bool filterOpen = false;

  // Difficulty
  @override
  int pguLower = 0;
  @override
  int pguUpper = 0;
  @override
  int qLower = 0;
  @override
  int qUpper = 0;
  @override
  bool includeQ = false;
  @override
  final Set<String> selectedSpecials = {};

  // Filters / sort / view
  FilterState clearedFilter = FilterState.show;
  FilterState availableDlFilter = FilterState.show;
  FilterState installedFilter = FilterState.show;
  SortOption sort = defaultLevelSort;
  bool ascending = false;
  bool compact = false;

  // Results
  final List<Level> levels = [];
  bool isSearching = false;
  bool isLoadingMore = false;
  bool hasMore = false;
  bool hasSearched = false;

  /// Why the last search failed. The list is empty then: the old results wouldn't match the new filters.
  String? error;

  /// Why loading the next page failed. While set, the next page is not requested again until [retryLoadMore].
  String? loadMoreError;
  int total = 0;

  /// Incremented on every new search; the page scrolls back to the top when it changes.
  int searchGeneration = 0;
  int _nextOffset = 0;
  int? _seed;

  int get activeFilterCount {
    final current = catalog;
    if (current == null) return 0;
    return [
      pguLower != 0 || pguUpper != current.pgu.length - 1,
      includeQ,
      selectedSpecials.isNotEmpty,
      selectedTagIds.isNotEmpty,
      selectedCurationIds.isNotEmpty,
      clearedFilter != FilterState.show,
      availableDlFilter != FilterState.show,
      installedFilter != FilterState.show,
    ].where((changed) => changed).length;
  }

  /// Selected tags and curation types. Each can match any (default) or all.
  final Set<int> selectedTagIds = {};
  bool tagsMatchAll = false;
  final Set<int> selectedCurationIds = {};
  bool curationsMatchAll = false;

  FacetCatalog? tagCatalog;
  FacetCatalog? curationCatalog;

  void toggleTag(int id) {
    selectedTagIds.contains(id) ? selectedTagIds.remove(id) : selectedTagIds.add(id);
    search();
  }

  void clearTags() {
    if (selectedTagIds.isEmpty) return;
    selectedTagIds.clear();
    search();
  }

  void setTagsMatchAll(bool value) {
    if (tagsMatchAll == value) return;
    tagsMatchAll = value;
    selectedTagIds.length > 1 ? search() : notifyListeners();
  }

  void toggleCuration(int id) {
    selectedCurationIds.contains(id) ? selectedCurationIds.remove(id) : selectedCurationIds.add(id);
    search();
  }

  void clearCurations() {
    if (selectedCurationIds.isEmpty) return;
    selectedCurationIds.clear();
    search();
  }

  void setCurationsMatchAll(bool value) {
    if (curationsMatchAll == value) return;
    curationsMatchAll = value;
    selectedCurationIds.length > 1 ? search() : notifyListeners();
  }

  @override
  ViewState saveView() {
    final (pgu, q) = (catalog?.pgu ?? const [], catalog?.q ?? const []);
    return {
      if (sort.key != defaultLevelSort.key) 'sort': sort.key.name,
      if (ascending) 'ascending': true,
      if (compact) 'compact': true,
      if (filterOpen) 'filterOpen': true,
      if (pgu.isNotEmpty && (pguLower != 0 || pguUpper != pgu.length - 1))
        'pgu': [pgu[pguLower].name, pgu[pguUpper].name],
      if (includeQ) 'includeQ': true,
      if (q.isNotEmpty && (qLower != 0 || qUpper != q.length - 1)) 'q': [q[qLower].name, q[qUpper].name],
      if (selectedSpecials.isNotEmpty) 'special': [...selectedSpecials],
      if (selectedTagIds.isNotEmpty) 'tags': [...selectedTagIds],
      if (tagsMatchAll) 'tagsMatchAll': true,
      if (selectedCurationIds.isNotEmpty) 'curations': [...selectedCurationIds],
      if (curationsMatchAll) 'curationsMatchAll': true,
      if (clearedFilter != FilterState.show) 'cleared': clearedFilter.name,
      if (availableDlFilter != FilterState.show) 'downloadable': availableDlFilter.name,
      if (installedFilter != FilterState.show) 'installed': installedFilter.name,
    };
  }

  /// Needs the catalogs ([setCatalogs]): difficulties are saved by name.
  @override
  void restoreView(ViewState saved) {
    List<String> names(List<Difficulty>? list) => [for (final d in list ?? const <Difficulty>[]) d.name];

    final key = saved.choice('sort', LevelSortKey.values);
    sort = sortOptions.where((option) => option.key == key).firstOrNull ?? sort;
    ascending = saved.flag('ascending');
    compact = saved.flag('compact');
    filterOpen = saved.flag('filterOpen');
    if (saved.range('pgu', names(catalog?.pgu)) case (final lower, final upper)) {
      pguLower = lower;
      pguUpper = upper;
    }
    if (saved.range('q', names(catalog?.q)) case (final lower, final upper)) {
      qLower = lower;
      qUpper = upper;
    }
    includeQ = saved.flag('includeQ');
    final specials = names(catalog?.special);
    selectedSpecials.addAll(saved.items<String>('special').where(specials.contains));
    selectedTagIds.addAll(saved.items('tags'));
    tagsMatchAll = saved.flag('tagsMatchAll');
    selectedCurationIds.addAll(saved.items('curations'));
    curationsMatchAll = saved.flag('curationsMatchAll');
    clearedFilter = saved.choice('cleared', FilterState.values) ?? clearedFilter;
    availableDlFilter = saved.choice('downloadable', FilterState.values) ?? availableDlFilter;
    installedFilter = saved.choice('installed', FilterState.values) ?? installedFilter;
    notifyListeners();
  }

  Future<void> initialize(DifficultyCatalog value, {FacetCatalog? tags, FacetCatalog? curationTypes}) {
    setCatalogs(value, tags: tags, curationTypes: curationTypes);
    return search();
  }

  /// What the filters choose from. Call before [search].
  void setCatalogs(DifficultyCatalog value, {FacetCatalog? tags, FacetCatalog? curationTypes}) {
    catalog = value;
    tagCatalog = tags;
    curationCatalog = curationTypes;
    _applyDefaultRange();
  }

  /// Does not notify on every keystroke: rebuilding the whole list makes typing lag.
  void setSearchText(String value) {
    if (value == _searchText) return;
    _searchText = value;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_searchDebounce, search);
  }

  void toggleFilterOpen() {
    filterOpen = !filterOpen;
    notifyListeners();
  }

  @override
  void setPguRange(int lower, int upper) {
    pguLower = lower;
    pguUpper = upper;
    _filtersChanged();
  }

  @override
  void setQRange(int lower, int upper) {
    qLower = lower;
    qUpper = upper;
    _filtersChanged();
  }

  @override
  void setIncludeQ(bool value) {
    includeQ = value;
    _filtersChanged();
  }

  @override
  void toggleSpecial(String name) {
    if (!selectedSpecials.remove(name)) selectedSpecials.add(name);
    _filtersChanged();
  }

  @override
  void toggleAllSpecials() {
    if (selectedSpecials.isNotEmpty) {
      selectedSpecials.clear();
    } else {
      selectedSpecials.addAll([for (final d in catalog?.special ?? const <Difficulty>[]) d.name]);
    }
    _filtersChanged();
  }

  void setClearedFilter(FilterState value) {
    clearedFilter = value;
    _filtersChanged();
  }

  void setAvailableDlFilter(FilterState value) {
    availableDlFilter = value;
    _filtersChanged();
  }

  void setInstalledFilter(FilterState value) {
    if (installedFilter == value) return;
    installedFilter = value;
    notifyListeners();
  }

  void setSort(SortOption value) {
    sort = value;
    _filtersChanged();
  }

  void toggleOrder() {
    ascending = !ascending;
    _filtersChanged();
  }

  void setCompact(bool value) {
    compact = value;
    notifyListeners();
  }

  /// Search text, sort and view stay as they are.
  void resetFilters() {
    _applyDefaultRange();
    includeQ = false;
    selectedSpecials.clear();
    selectedTagIds.clear();
    selectedCurationIds.clear();
    tagsMatchAll = false;
    curationsMatchAll = false;
    clearedFilter = FilterState.show;
    availableDlFilter = FilterState.show;
    installedFilter = FilterState.show;
    search();
  }

  void _applyDefaultRange() {
    final current = catalog;
    if (current == null) return;
    pguLower = 0;
    pguUpper = current.pgu.length - 1;
    qLower = 0;
    qUpper = max(0, current.q.length - 1);
  }

  void _filtersChanged() {
    notifyListeners();
    search();
  }

  /// Searches again from the first page. Late responses from earlier searches are ignored.
  Future<void> search() async {
    if (catalog == null) return;
    _debounceTimer?.cancel();

    _committedQuery = _searchText.trim();
    _seed = sort.key == LevelSortKey.random ? Random().nextInt(0x7FFFFFFE) + 1 : null;
    final generation = ++searchGeneration;
    isSearching = true;
    isLoadingMore = false;
    error = null;
    loadMoreError = null;
    notifyListeners();

    try {
      final page = await api.searchLevels(_buildQuery(0));
      if (generation != searchGeneration) return;

      levels
        ..clear()
        ..addAll(page.results);
      _nextOffset = page.results.length;
      hasMore = page.hasMore;
      total = page.total;
      hasSearched = true;
    } on Object catch (e) {
      // Unexpected errors too (like a changed response format), so the list never stays loading forever.
      if (generation != searchGeneration) return;
      error = TufApiException.messageOf(e);
      levels.clear();
      hasMore = false;
      total = 0;
      onStatus(l10n.searchFailed(error!));
    } finally {
      if (generation == searchGeneration) {
        isSearching = false;
        notifyListeners();
      }
    }
  }

  /// Called by the page near the end of the list; appends the next page.
  Future<void> loadMore() async {
    if (catalog == null || !hasMore || isSearching || isLoadingMore || loadMoreError != null) return;

    final generation = searchGeneration;
    isLoadingMore = true;
    notifyListeners();

    try {
      final page = await api.searchLevels(_buildQuery(_nextOffset));
      if (generation != searchGeneration) return;

      // The order can shift between two requests, which brings a level again.
      final known = {for (final level in levels) level.id};
      levels.addAll(page.results.where((level) => known.add(level.id)));
      _nextOffset += page.results.length;
      // An empty page would be asked for over and over.
      hasMore = page.hasMore && page.results.isNotEmpty;
    } on Object catch (e) {
      if (generation == searchGeneration) loadMoreError = TufApiException.messageOf(e);
    } finally {
      if (generation == searchGeneration) {
        isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  /// Retries a failed next page ("Retry" at the bottom of the list).
  Future<void> retryLoadMore() {
    loadMoreError = null;
    return loadMore();
  }

  LevelSearchQuery _buildQuery(int offset) => LevelSearchQuery(
    query: _committedQuery.isEmpty ? null : _committedQuery,
    sort: LevelSort(sort.key, ascending ? SortDirection.asc : SortDirection.desc),
    difficultyFilter: catalog!.createFilter(
      pguLower: pguLower,
      pguUpper: pguUpper,
      qLower: qLower,
      qUpper: qUpper,
      includeQ: includeQ,
    ),
    specialDifficulties: selectedSpecials.toList(),
    facetQuery: buildFacetQuery(
      tags: FacetSelection(ids: selectedTagIds, matchAll: tagsMatchAll),
      curationTypes: FacetSelection(ids: selectedCurationIds, matchAll: curationsMatchAll),
    ),
    clearedFilter: clearedFilter,
    availableDlFilter: availableDlFilter,
    offset: offset,
    limit: pageSize,
    seed: _seed,
  );

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}
