import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/image_cache_store.dart';
import '../core/library_organizer.dart';
import '../core/library_storage.dart';
import '../core/web_view_cache.dart';
import 'controllers.dart';

enum StorageSort { size, oldest, name }

/// Data that can be deleted without losing anything: it is downloaded again when needed.
enum StorageCache { webView, images, leftovers }

/// State of the storage page: what takes space, and the levels chosen for deletion.
class StorageController extends ChangeNotifier {
  StorageController(this.library, {ImageCacheStore? images, WebViewCache? webView})
    : _images = images ?? ImageCacheStore.instance,
      _webView = webView ?? WebViewCache();

  final LibraryController library;
  final ImageCacheStore _images;
  final WebViewCache _webView;

  /// Null until the library was measured for the first time.
  LibraryStorage? storage;

  /// Bytes per cache; missing while still being measured.
  final Map<StorageCache, int> caches = {};

  /// The caches being cleared now.
  final Set<StorageCache> clearing = {};

  /// Whether the last attempt to clear the browser cache failed because the browser is running.
  bool webViewInUse = false;

  bool isDeleting = false;
  bool isRefreshing = false;
  bool _disposed = false;

  StorageSort sort = StorageSort.size;
  bool descending = true;
  String _searchQuery = '';

  static bool defaultDescending(StorageSort sort) => sort == StorageSort.size;

  String get searchQuery => _searchQuery;

  /// Paths of the chosen levels.
  final Set<String> selection = {};
  String? _anchor;

  List<StoredLevel> _allLevels = const [];
  List<StoredLevel> _levels = const [];

  /// Every level in the chosen order (filtered by [searchQuery]).
  List<StoredLevel> get levels => _levels;

  /// Size of the largest level, which the bars of the others are compared with.
  int get largest => _allLevels.fold(0, (max, level) => level.bytes > max ? level.bytes : max);

  void setSearchQuery(String value) {
    if (_searchQuery == value) return;
    _searchQuery = value;
    _rebuildFiltered();
    _changed();
  }

  List<StoredLevel> get selected => [
    for (final level in _levels)
      if (selection.contains(level.entry.relativePath)) level,
  ];

  int get selectedBytes => selected.fold(0, (sum, level) => sum + level.bytes);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Measures everything again.
  Future<void> refresh() async {
    isRefreshing = true;
    _changed();
    try {
      await (_measureLibrary(), _measureCaches()).wait;
    } finally {
      isRefreshing = false;
      _changed();
    }
  }

  Future<void> _measureLibrary() async {
    final current = library.library;
    if (current == null) return;
    final measured = await LibraryStorage.measure(current);
    storage = measured;
    caches[StorageCache.leftovers] = measured.leftovers;
    _sort();
    final paths = {for (final level in _levels) level.entry.relativePath};
    selection.removeWhere((path) => !paths.contains(path));
    _changed();
  }

  Future<void> _measureCaches() async {
    final (images, webView) = await (_images.size(), _webView.size()).wait;
    caches[StorageCache.images] = images;
    caches[StorageCache.webView] = webView;
    _changed();
  }

  void setSort(StorageSort value) {
    if (sort == value) return;
    sort = value;
    descending = defaultDescending(value);
    _sort();
    _changed();
  }

  void toggleOrder() {
    descending = !descending;
    _sort();
    _changed();
  }

  void _sort() {
    int byName(StoredLevel a, StoredLevel b) => titleOf(a).toLowerCase().compareTo(titleOf(b).toLowerCase());
    final sign = descending ? -1 : 1;
    _allLevels = [...?storage?.levels]
      ..sort((a, b) {
        final order = switch (sort) {
          StorageSort.size => a.bytes.compareTo(b.bytes),
          StorageSort.oldest => _addedAt(a).compareTo(_addedAt(b)),
          StorageSort.name => byName(a, b),
        };
        return order != 0 ? order * sign : byName(a, b);
      });
    _rebuildFiltered();
  }

  void _rebuildFiltered() {
    final tokens = _searchQuery
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    if (tokens.isEmpty) {
      _levels = _allLevels;
      return;
    }
    _levels = [
      for (final item in _allLevels)
        if (_matches(item, tokens)) item,
    ];
  }

  static bool _matches(StoredLevel item, List<String> tokens) {
    final haystack = switch (item.entry) {
      LevelEntry(:final level, :final relativePath) =>
        '${level.song} ${level.artist} ${level.creator ?? ''} #${level.levelId} $relativePath',
      final entry => '${entry.name} ${entry.relativePath}',
    }.toLowerCase();
    return tokens.every(haystack.contains);
  }

  static String titleOf(StoredLevel level) => switch (level.entry) {
    LevelEntry(:final level) => level.song,
    final entry => entry.name,
  };

  /// Levels added by hand have no date, so they come last.
  static DateTime _addedAt(StoredLevel level) => switch (level.entry) {
    LevelEntry(:final level) => level.installedAt,
    _ => DateTime(9999),
  };

  /// Chooses [level] or takes it back. With [range], everything from the last clicked level up to it is chosen.
  void toggle(StoredLevel level, {bool range = false}) {
    final path = level.entry.relativePath;
    final anchor = range ? _levels.indexWhere((level) => level.entry.relativePath == _anchor) : -1;
    if (anchor >= 0) {
      final index = _levels.indexOf(level);
      final (from, to) = anchor < index ? (anchor, index) : (index, anchor);
      selection.addAll([for (final level in _levels.sublist(from, to + 1)) level.entry.relativePath]);
    } else {
      if (!selection.remove(path)) selection.add(path);
      _anchor = path;
    }
    _changed();
  }

  void selectAll() {
    selection.addAll([for (final level in _levels) level.entry.relativePath]);
    _changed();
  }

  void clearSelection() {
    if (selection.isEmpty) return;
    selection.clear();
    _anchor = null;
    _changed();
  }

  Future<void> delete(List<StoredLevel> levels) async {
    if (isDeleting) return;
    isDeleting = true;
    _changed();
    try {
      await library.deleteEntries([for (final level in levels) level.entry]);
      await _measureLibrary();
    } finally {
      isDeleting = false;
      _changed();
    }
  }

  /// Files of running downloads are in the same folder as the leftovers.
  bool canClear(StorageCache cache) =>
      (caches[cache] ?? 0) > 0 &&
      !clearing.contains(cache) &&
      (cache != StorageCache.leftovers || library.installs.activeCount == 0);

  Future<void> clear(StorageCache cache) async {
    if (!canClear(cache)) return;
    clearing.add(cache);
    _changed();
    try {
      switch (cache) {
        case StorageCache.webView:
          webViewInUse = !await _webView.clear();
          await _measureCaches();
        case StorageCache.images:
          await _images.clear();
          await _measureCaches();
        case StorageCache.leftovers:
          await _clearLeftovers();
          await _measureLibrary();
      }
    } finally {
      clearing.remove(cache);
      _changed();
    }
  }

  Future<void> _clearLeftovers() async {
    final current = library.library;
    if (current == null) return;
    try {
      await Directory(current.tempPath).delete(recursive: true);
    } on FileSystemException {
      // Whatever is still in use stays, and is measured again.
    }
  }
}
