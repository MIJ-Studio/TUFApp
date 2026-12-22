import 'dart:math';

import '../core/models/browse.dart';
import '../core/models/difficulty.dart';
import '../core/models/facet.dart';
import '../core/models/profile.dart';
import '../core/models/search_models.dart';
import 'paged_list.dart';
import 'view_state.dart';

/// Passes page: every pass on TUF. Searching, sorting and filtering happen on the server.
class ClearsController extends PagedList<PlayerPassEntry> implements RemembersView, DifficultyChoice {
  ClearsController(super.api, {required this.catalog});

  /// Difficulties for the slider (loaded at startup).
  final DifficultyCatalog? Function() catalog;

  static const pageSize = 30;

  String query = '';
  ClearSort sort = ClearSort.recent;
  bool descending = true;
  bool filterOpen = false;

  @override
  int? pguLower;
  @override
  int? pguUpper;
  @override
  int? qLower;
  @override
  int? qUpper;
  @override
  bool includeQ = false;
  @override
  final Set<String> selectedSpecials = {};

  /// Tags of the level. Matches any of them, or all with [tagsMatchAll].
  final Set<int> selectedTagIds = {};
  bool tagsMatchAll = false;
  KeyCountFilter keyCount = KeyCountFilter.all;
  WorldsFirstFilter worldsFirst = WorldsFirstFilter.none;
  GameVersionFilter version = GameVersionFilter.all;

  int? _seed;

  /// The saved slider ranges, until the difficulties they are looked up in are loaded.
  ViewState? _savedRanges;

  /// How a slider range is saved, or null for the full range.
  static List<String>? _namesOf(List<Difficulty> list, int? lower, int? upper) {
    if (list.isEmpty) return null;
    final (low, high) = (lower ?? 0, upper ?? list.length - 1);
    return low == 0 && high == list.length - 1 ? null : [list[low].name, list[high].name];
  }

  @override
  ViewState saveView() {
    final difficulties = catalog();
    return {
      if (sort != ClearSort.recent) 'sort': sort.name,
      if (!descending) 'ascending': true,
      if (filterOpen) 'filterOpen': true,
      if (_savedRanges case final saved?) ...{
        'pgu': ?saved['pgu'],
        'q': ?saved['q'],
      } else if (difficulties != null) ...{
        'pgu': ?_namesOf(difficulties.pgu, pguLower, pguUpper),
        'q': ?_namesOf(difficulties.q, qLower, qUpper),
      },
      if (includeQ) 'includeQ': true,
      if (selectedSpecials.isNotEmpty) 'special': [...selectedSpecials],
      if (selectedTagIds.isNotEmpty) 'tags': [...selectedTagIds],
      if (tagsMatchAll) 'tagsMatchAll': true,
      if (keyCount != KeyCountFilter.all) 'keyCount': keyCount.name,
      if (worldsFirst != WorldsFirstFilter.none) 'worldsFirst': worldsFirst.name,
      if (version != GameVersionFilter.all) 'version': version.name,
    };
  }

  @override
  void restoreView(ViewState saved) {
    sort = saved.choice('sort', ClearSort.values) ?? sort;
    descending = !saved.flag('ascending');
    filterOpen = saved.flag('filterOpen');
    includeQ = saved.flag('includeQ');
    selectedSpecials.addAll(saved.items('special'));
    selectedTagIds.addAll(saved.items('tags'));
    tagsMatchAll = saved.flag('tagsMatchAll');
    keyCount = saved.choice('keyCount', KeyCountFilter.values) ?? keyCount;
    worldsFirst = saved.choice('worldsFirst', WorldsFirstFilter.values) ?? worldsFirst;
    version = saved.choice('version', GameVersionFilter.values) ?? version;
    if (saved.containsKey('pgu') || saved.containsKey('q')) _savedRanges = saved;
    notifyListeners();
  }

  /// Applies the saved slider ranges once the difficulties are loaded.
  void onCatalogLoaded() {
    final saved = _savedRanges;
    _savedRanges = null;
    if (saved == null) return;
    final difficulties = catalog()!;
    if (saved.range('pgu', [for (final d in difficulties.pgu) d.name]) case (final lower, final upper)) {
      pguLower = lower;
      pguUpper = upper;
    }
    if (saved.range('q', [for (final d in difficulties.q) d.name]) case (final lower, final upper)) {
      qLower = lower;
      qUpper = upper;
    }
    // The page may have been opened before this.
    isStarted ? reload() : notifyListeners();
  }

  /// Number of filters changed from their defaults (shown as a badge on the filter button).
  int get activeFilterCount {
    final pgu = catalog()?.pgu.length ?? 0;
    final rangeChanged = (pguLower ?? 0) != 0 || (pguUpper ?? pgu - 1) != pgu - 1;
    return [
      rangeChanged,
      includeQ,
      selectedSpecials.isNotEmpty,
      selectedTagIds.isNotEmpty,
      keyCount != KeyCountFilter.all,
      worldsFirst != WorldsFirstFilter.none,
      version != GameVersionFilter.all,
    ].where((changed) => changed).length;
  }

  @override
  Future<void> reload() {
    // Random sort reshuffles on every new search; later pages keep the same order.
    _seed = sort == ClearSort.random ? Random().nextInt(0x7FFFFFFF) + 1 : null;
    return super.reload();
  }

  @override
  Future<({List<PlayerPassEntry> items, int total, bool hasMore})> fetch(int offset) async {
    // "#123" finds that single pass.
    final id = RegExp(r'^#(\d+)$').firstMatch(query.trim())?.group(1);
    if (id != null) {
      if (offset > 0) return (items: const <PlayerPassEntry>[], total: total, hasMore: false);
      final found = await api.findPassesById(int.parse(id));
      return (items: found, total: found.length, hasMore: false);
    }

    final difficulties = catalog();
    final filter = difficulties?.createFilter(
      pguLower: pguLower ?? 0,
      pguUpper: pguUpper ?? difficulties.pgu.length - 1,
      qLower: qLower ?? 0,
      qUpper: qUpper ?? difficulties.q.length - 1,
      includeQ: includeQ,
    );
    final page = await api.searchPasses(
      ClearSearchQuery(
        query: query,
        sort: sort,
        descending: descending,
        minDifficulty: filter?.pguFrom.name,
        maxDifficulty: filter?.pguTo.name,
        specialDifficulties: [...?filter?.includedQNames, ...selectedSpecials],
        facetQuery: buildFacetQuery(
          tags: FacetSelection(ids: selectedTagIds, matchAll: tagsMatchAll),
        ),
        keyCount: keyCount,
        worldsFirst: worldsFirst,
        version: version,
        offset: offset,
        limit: pageSize,
        seed: _seed,
      ),
    );
    if (page.seed != null) _seed = page.seed;
    return (items: page.passes, total: page.total, hasMore: offset + page.passes.length < page.total);
  }

  @override
  Object keyOf(PlayerPassEntry item) => item.pass.id;

  void setQuery(String value) {
    if (value == query) return;
    query = value;
    reloadSoon();
  }

  void setSort(ClearSort value) {
    if (value == sort) return;
    sort = value;
    reload();
  }

  void toggleOrder() {
    descending = !descending;
    reload();
  }

  void toggleFilterOpen() {
    filterOpen = !filterOpen;
    notifyListeners();
  }

  @override
  void setPguRange(int lower, int upper) {
    pguLower = lower;
    pguUpper = upper;
    reload();
  }

  @override
  void setQRange(int lower, int upper) {
    qLower = lower;
    qUpper = upper;
    reload();
  }

  @override
  void setIncludeQ(bool value) {
    includeQ = value;
    reload();
  }

  @override
  void toggleSpecial(String name) {
    if (!selectedSpecials.remove(name)) selectedSpecials.add(name);
    reload();
  }

  @override
  void toggleAllSpecials() {
    if (selectedSpecials.isNotEmpty) {
      selectedSpecials.clear();
    } else {
      selectedSpecials.addAll([for (final d in catalog()?.special ?? const <Difficulty>[]) d.name]);
    }
    reload();
  }

  void toggleTag(int id) {
    if (!selectedTagIds.remove(id)) selectedTagIds.add(id);
    reload();
  }

  void clearTags() {
    if (selectedTagIds.isEmpty) return;
    selectedTagIds.clear();
    reload();
  }

  void setTagsMatchAll(bool value) {
    if (tagsMatchAll == value) return;
    tagsMatchAll = value;
    selectedTagIds.length > 1 ? reload() : notifyListeners();
  }

  void setKeyCount(KeyCountFilter value) {
    keyCount = value;
    reload();
  }

  void setWorldsFirst(WorldsFirstFilter value) {
    worldsFirst = value;
    reload();
  }

  void setVersion(GameVersionFilter value) {
    version = value;
    reload();
  }

  void resetFilters() {
    _savedRanges = null;
    pguLower = null;
    pguUpper = null;
    qLower = null;
    qUpper = null;
    includeQ = false;
    selectedSpecials.clear();
    selectedTagIds.clear();
    tagsMatchAll = false;
    keyCount = KeyCountFilter.all;
    worldsFirst = WorldsFirstFilter.none;
    version = GameVersionFilter.all;
    reload();
  }
}

/// Leaderboard page: player rankings.
class LeaderboardController extends PagedList<LeaderboardPlayer> implements RemembersView {
  LeaderboardController(super.api);

  static const pageSize = 30;

  String query = '';
  LeaderboardSort sort = LeaderboardSort.rankedScore;
  bool descending = true;

  @override
  ViewState saveView() => {
    if (sort != LeaderboardSort.rankedScore) 'sort': sort.name,
    if (!descending) 'ascending': true,
  };

  @override
  void restoreView(ViewState saved) {
    sort = saved.choice('sort', LeaderboardSort.values) ?? sort;
    descending = !saved.flag('ascending');
    notifyListeners();
  }

  @override
  Future<({List<LeaderboardPlayer> items, int total, bool hasMore})> fetch(int offset) async {
    final page = await api.getLeaderboard(
      query: query,
      sort: sort,
      descending: descending,
      offset: offset,
      limit: pageSize,
    );
    return (items: page.players, total: page.total, hasMore: offset + page.players.length < page.total);
  }

  @override
  Object keyOf(LeaderboardPlayer item) => item.id;

  void setQuery(String value) {
    if (value == query) return;
    query = value;
    reloadSoon();
  }

  void setSort(LeaderboardSort value) {
    if (value == sort) return;
    sort = value;
    reload();
  }

  void toggleOrder() {
    descending = !descending;
    reload();
  }
}

/// Creators page: the creator list (the website's /creators).
class CreatorsController extends PagedList<CreatorListEntry> implements RemembersView {
  CreatorsController(super.api);

  static const pageSize = 30;

  String query = '';
  CreatorSort sort = CreatorSort.chartsTotal;
  bool descending = true;
  bool filterOpen = false;

  /// Verification status filter. null means all.
  CreatorVerification? verification;

  /// Only creators with levels of these curation types; with [curationsMatchAll], creators with all of them.
  final Set<int> curationTypeIds = {};
  bool curationsMatchAll = false;

  @override
  ViewState saveView() => {
    if (sort != CreatorSort.chartsTotal) 'sort': sort.name,
    if (!descending) 'ascending': true,
    if (filterOpen) 'filterOpen': true,
    'verification': ?verification?.name,
    if (curationTypeIds.isNotEmpty) 'curations': [...curationTypeIds],
    if (curationsMatchAll) 'curationsMatchAll': true,
  };

  @override
  void restoreView(ViewState saved) {
    sort = saved.choice('sort', CreatorSort.values) ?? sort;
    descending = !saved.flag('ascending');
    filterOpen = saved.flag('filterOpen');
    verification = saved.choice('verification', CreatorVerification.values);
    curationTypeIds.addAll(saved.items('curations'));
    curationsMatchAll = saved.flag('curationsMatchAll');
    notifyListeners();
  }

  int get activeFilterCount => [verification != null, curationTypeIds.isNotEmpty].where((on) => on).length;

  @override
  Future<({List<CreatorListEntry> items, int total, bool hasMore})> fetch(int offset) async {
    final page = await api.getCreators(
      query: query,
      sort: sort,
      descending: descending,
      verification: verification,
      facetQuery: buildFacetQuery(
        curationTypes: FacetSelection(ids: curationTypeIds, matchAll: curationsMatchAll),
      ),
      offset: offset,
      limit: pageSize,
    );
    return (items: page.creators, total: page.total, hasMore: offset + page.creators.length < page.total);
  }

  @override
  Object keyOf(CreatorListEntry item) => item.id;

  void setQuery(String value) {
    if (value == query) return;
    query = value;
    reloadSoon();
  }

  void setSort(CreatorSort value) {
    if (value == sort) return;
    sort = value;
    reload();
  }

  void toggleOrder() {
    descending = !descending;
    reload();
  }

  void toggleFilterOpen() {
    filterOpen = !filterOpen;
    notifyListeners();
  }

  void setVerification(CreatorVerification? value) {
    if (value == verification) return;
    verification = value;
    reload();
  }

  void toggleCuration(int id) {
    if (!curationTypeIds.remove(id)) curationTypeIds.add(id);
    reload();
  }

  void setCurationsMatchAll(bool value) {
    if (value == curationsMatchAll) return;
    curationsMatchAll = value;
    curationTypeIds.length > 1 ? reload() : notifyListeners();
  }

  void resetFilters() {
    verification = null;
    curationTypeIds.clear();
    curationsMatchAll = false;
    reload();
  }
}
