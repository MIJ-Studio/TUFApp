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
  LevelsController({required this.api, required this.onStatus, this.installedIds});

  static const pageSize = 30;
  static const _searchDebounce = Duration(milliseconds: 500);
  static const _installedFetchConcurrency = 4;
  static const _minHideFill = 15;
  static const _maxHideExtraPages = 5;

  final TufApiClient api;
  final void Function(String message) onStatus;

  /// IDs of levels currently installed in the local library, used by [installedFilter].
  final Iterable<int> Function()? installedIds;

  /// Cached remote [Level] objects for installed IDs so filtering/sorting "installed only" is instant.
  final Map<int, Level> _installedCache = {};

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
    _filtersChanged();
  }

  /// Keeps the visible list in sync when levels are downloaded or deleted while [installedFilter] is active.
  void onLibraryChanged() {
    if (!hasSearched || isSearching || installedFilter == FilterState.show) return;
    if (installedFilter == FilterState.only) {
      unawaited(search());
      return;
    }
    final hidden = (installedIds?.call() ?? const <int>[]).toSet();
    final before = levels.length;
    levels.removeWhere((level) => hidden.contains(level.id));
    if (levels.length != before) notifyListeners();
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
  Future<void> search({bool refreshInstalled = false}) async {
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
      if (installedFilter == FilterState.only) {
        await _searchInstalled(generation, forceRefresh: refreshInstalled);
      } else {
        await _searchServer(generation);
      }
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

  Future<void> _searchServer(int generation) async {
    final page = await api.searchLevels(_buildQuery(0));
    if (generation != searchGeneration) return;

    final hidden = installedFilter == FilterState.hide
        ? (installedIds?.call() ?? const <int>[]).toSet()
        : const <int>{};
    final collected = <Level>[
      for (final level in page.results)
        if (!hidden.contains(level.id)) level,
    ];
    final known = {for (final level in collected) level.id};
    var nextOffset = page.results.length;
    var more = page.hasMore;

    if (installedFilter == FilterState.hide) {
      var extraPages = 0;
      while (collected.length < _minHideFill && more && extraPages < _maxHideExtraPages) {
        extraPages++;
        final extra = await api.searchLevels(_buildQuery(nextOffset));
        if (generation != searchGeneration) return;
        for (final level in extra.results) {
          if (!hidden.contains(level.id) && known.add(level.id)) collected.add(level);
        }
        nextOffset += extra.results.length;
        more = extra.hasMore && extra.results.isNotEmpty;
      }
    }

    levels
      ..clear()
      ..addAll(collected);
    _nextOffset = nextOffset;
    hasMore = more;
    total = page.total;
    hasSearched = true;
  }

  Future<void> _searchInstalled(int generation, {required bool forceRefresh}) async {
    final ids = (installedIds?.call() ?? const <int>[]).toSet();
    if (ids.isEmpty) {
      levels.clear();
      _nextOffset = 0;
      hasMore = false;
      total = 0;
      hasSearched = true;
      return;
    }

    if (forceRefresh) _installedCache.clear();
    _installedCache.removeWhere((id, _) => !ids.contains(id));

    final missing = [
      for (final id in ids)
        if (!_installedCache.containsKey(id)) id,
    ];
    if (missing.isNotEmpty) {
      final batches = TufApiClient.idBatches(missing);
      var nextBatch = 0;
      Future<void> worker() async {
        while (nextBatch < batches.length && generation == searchGeneration) {
          final batch = batches[nextBatch++];
          final fetched = await api.getLevelsByIds(batch);
          if (generation != searchGeneration) return;
          for (final level in fetched) {
            _installedCache[level.id] = level;
          }
        }
      }

      await Future.wait([for (var i = 0; i < min(_installedFetchConcurrency, batches.length); i++) worker()]);
      if (generation != searchGeneration) return;
    }

    final matched = [
      for (final id in ids)
        if (_installedCache[id] case final level? when _matchesInstalled(level)) level,
    ];
    _sortInstalled(matched);

    levels
      ..clear()
      ..addAll(matched);
    _nextOffset = matched.length;
    hasMore = false;
    total = matched.length;
    hasSearched = true;
  }

  bool _matchesInstalled(Level level) {
    final cat = catalog!;
    final filter = cat.createFilter(
      pguLower: pguLower,
      pguUpper: pguUpper,
      qLower: qLower,
      qUpper: qUpper,
      includeQ: includeQ,
    );
    final diff = cat.byId(level.diffId) ?? level.difficulty;
    final inPgu =
        diff != null &&
        diff.type == 'PGU' &&
        diff.sortOrder >= filter.pguFrom.sortOrder &&
        diff.sortOrder <= filter.pguTo.sortOrder;
    final inQ = filter.includeQ && diff != null && filter.qNames.contains(diff.name);
    final inSpecial = diff != null && selectedSpecials.contains(diff.name);
    if (!inPgu && !inQ && !inSpecial) return false;

    if (selectedTagIds.isNotEmpty) {
      final tagIds = {for (final tag in level.tags) tag.id};
      final ok = tagsMatchAll ? selectedTagIds.every(tagIds.contains) : selectedTagIds.any(tagIds.contains);
      if (!ok) return false;
    }
    if (selectedCurationIds.isNotEmpty) {
      final curationIds = level.curationTypeIds.toSet();
      final ok = curationsMatchAll
          ? selectedCurationIds.every(curationIds.contains)
          : selectedCurationIds.any(curationIds.contains);
      if (!ok) return false;
    }
    if (clearedFilter == FilterState.only && level.clears <= 0) return false;
    if (clearedFilter == FilterState.hide && level.clears > 0) return false;
    final hasDl = level.dlLink?.isNotEmpty ?? false;
    if (availableDlFilter == FilterState.only && !hasDl) return false;
    if (availableDlFilter == FilterState.hide && hasDl) return false;

    if (_committedQuery.isNotEmpty) {
      final trimmed = _committedQuery.trim();
      final idQuery = RegExp(r'^#?(\d+)$').firstMatch(trimmed);
      if (idQuery != null && int.tryParse(idQuery.group(1)!) == level.id) return true;
      final tokens = trimmed.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
      final haystack = [
        '#${level.id}',
        level.song,
        level.artist,
        level.creatorDisplay ?? '',
        level.team ?? '',
        for (final alias in level.aliases) alias.alias,
      ].join(' ').toLowerCase();
      if (!tokens.every(haystack.contains)) return false;
    }
    return true;
  }

  void _sortInstalled(List<Level> list) {
    if (sort.key == LevelSortKey.random) {
      list.shuffle(Random(_seed));
      return;
    }
    final cat = catalog!;
    int diffOrder(Level level) => (cat.byId(level.diffId) ?? level.difficulty)?.sortOrder ?? -1;
    int scoreOf(Level level) => level.baseScoreOverride ?? (cat.byId(level.diffId) ?? level.difficulty)?.baseScore ?? 0;

    list.sort((a, b) {
      final cmp = switch (sort.key) {
        LevelSortKey.recent => (a.createdAt?.millisecondsSinceEpoch ?? a.id).compareTo(
          b.createdAt?.millisecondsSinceEpoch ?? b.id,
        ),
        LevelSortKey.diff => diffOrder(a).compareTo(diffOrder(b)),
        LevelSortKey.clears => a.clears.compareTo(b.clears),
        LevelSortKey.totalClears => a.clears.compareTo(b.clears),
        LevelSortKey.likes => a.likes.compareTo(b.likes),
        LevelSortKey.baseScore => scoreOf(a).compareTo(scoreOf(b)),
        LevelSortKey.bpm => (a.bpm ?? 0).compareTo(b.bpm ?? 0),
        LevelSortKey.tiles => (a.tilecount ?? 0).compareTo(b.tilecount ?? 0),
        LevelSortKey.time => (a.levelLengthInMs ?? 0).compareTo(b.levelLengthInMs ?? 0),
        LevelSortKey.random => 0,
      };
      final ordered = ascending ? cmp : -cmp;
      return ordered != 0 ? ordered : b.id.compareTo(a.id);
    });
  }

  /// Called by the page near the end of the list; appends the next page.
  Future<void> loadMore() async {
    if (catalog == null || !hasMore || isSearching || isLoadingMore || loadMoreError != null) return;

    final generation = searchGeneration;
    isLoadingMore = true;
    notifyListeners();

    try {
      final hidden = installedFilter == FilterState.hide
          ? (installedIds?.call() ?? const <int>[]).toSet()
          : const <int>{};
      final known = {for (final level in levels) level.id};
      var added = 0;
      var extraPages = 0;

      do {
        final page = await api.searchLevels(_buildQuery(_nextOffset));
        if (generation != searchGeneration) return;

        // The order can shift between two requests, which brings a level again.
        for (final level in page.results) {
          if (!hidden.contains(level.id) && known.add(level.id)) {
            levels.add(level);
            added++;
          }
        }
        _nextOffset += page.results.length;
        // An empty page would be asked for over and over.
        hasMore = page.hasMore && page.results.isNotEmpty;
        extraPages++;
      } while (installedFilter == FilterState.hide && added < _minHideFill && hasMore && extraPages < _maxHideExtraPages);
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
