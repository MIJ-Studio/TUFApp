import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/frame_log.dart';
import '../core/l10n.dart';
import '../core/level_downloader.dart';
import '../core/level_library.dart';
import '../core/level_manager.dart';
import '../core/level_sizes.dart';
import '../core/library_maintenance.dart';
import '../core/library_organizer.dart';
import '../core/models/level.dart';
import '../core/tuf_api_client.dart';
import 'install_controller.dart';
import 'navigation_history.dart';
import 'view_state.dart';
/// Sort order of the library list.
enum LibrarySort { name, size, recent }

Map<LibrarySort, String> get librarySortLabels => {
  LibrarySort.name: l10n.sortByName,
  LibrarySort.size: l10n.sortBySize,
  LibrarySort.recent: l10n.sortByRecent,
};

// ───────────────────────── Library ─────────────────────────

class LibraryController extends ChangeNotifier implements RemembersView {
  LibraryController({
    required this.api,
    required this.installs,
    this.metadataCache,
    required this.onStatus,
    void Function(String message)? onError,
  }) : onError = onError ?? onStatus;

  final TufApiClient api;
  final InstallCenter installs;
  final LevelSizes? metadataCache;
  final void Function(String message) onStatus;

  /// Failures, shown more prominently than [onStatus].
  final void Function(String message) onError;

  AppSettings? settings;
  LevelLibrary? library;
  LibraryOrganizer? organizer;

  /// Records folders left by going up so "forward" can return to them.
  NavigationHistory? history;

  /// What was repaired when the library index was found broken (null if nothing).
  String? recovery;

  /// The folder being viewed, relative to the library root (empty for the root).
  String currentPath = '';
  FolderContents? contents;

  /// Paths of the selected entries. Ctrl/Shift multi-select works like Explorer.
  final Set<String> selection = {};

  /// Notifies selection changes alone; rebuilding the whole list makes clicks feel sluggish.
  final ValueNotifier<int> selectionRevision = ValueNotifier(0);

  void _selectionChanged() => selectionRevision.value++;

  /// Anchor entry for Shift range selection.
  String? _selectionAnchor;

  /// The entry selected last (the moving end of a Shift range); arrow keys move from here.
  String? get selectionCursor => _selectionCursor;
  String? _selectionCursor;

  LibrarySort sort = LibrarySort.name;
  bool descending = false;
  String _searchQuery = '';
  bool _updatesOnly = false;
  List<LibraryEntry>? _cachedEntries;
  FolderContents? _cachedForContents;
  LibrarySort? _cachedForSort;
  bool? _cachedForDescending;

  static bool defaultDescending(LibrarySort sort) => sort != LibrarySort.name;

  String get searchQuery => _searchQuery;
  bool get updatesOnly => _updatesOnly;
  bool get isFiltering => _searchQuery.trim().isNotEmpty || _updatesOnly;
  bool isInstalled(int levelId) => library?.get(levelId) != null;

  void setSearchQuery(String value) {
    if (_searchQuery == value) return;
    _searchQuery = value;
    _cachedEntries = null;
    clearSelection();
    notifyListeners();
  }

  void setUpdatesOnly(bool value) {
    if (_updatesOnly == value) return;
    _updatesOnly = value;
    _cachedEntries = null;
    clearSelection();
    notifyListeners();
  }

  void clearFilters() {
    if (!isFiltering) return;
    _searchQuery = '';
    _updatesOnly = false;
    _cachedEntries = null;
    clearSelection();
    notifyListeners();
  }

  @override
  ViewState saveView() => {
    if (sort != LibrarySort.name) 'sort': sort.name,
    if (descending != defaultDescending(sort)) 'descending': descending,
  };

  @override
  void restoreView(ViewState saved) {
    sort = saved.choice('sort', LibrarySort.values) ?? sort;
    descending = saved['descending'] is bool ? saved['descending'] as bool : defaultDescending(sort);
    _cachedEntries = null;
    notifyListeners();
  }

  /// Entries in the chosen sort order, folders first.
  /// While searching or filtering by updates, searches across the whole library (including subfolders).
  List<LibraryEntry> get entries {
    final current = contents;
    if (current == null) return const [];
    if (_cachedEntries != null &&
        identical(_cachedForContents, current) &&
        _cachedForSort == sort &&
        _cachedForDescending == descending) {
      return _cachedEntries!;
    }
    _cachedForContents = current;
    _cachedForSort = sort;
    _cachedForDescending = descending;
    if (!isFiltering) {
      return _cachedEntries = List.unmodifiable([..._sorted(current.folders), ..._sorted(current.levels)]);
    }
    final tokens = _searchQuery
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    bool matchesText(String haystack) => tokens.every(haystack.contains);

    final matchedLevels = <LibraryEntry>[];
    for (final level in installed) {
      if (_updatesOnly && !_pendingUpdates.containsKey(level.levelId)) continue;
      final path = _pathOf(level);
      if (tokens.isNotEmpty) {
        final haystack = '${level.song} ${level.artist} ${level.creator ?? ''} ${level.difficulty ?? ''} #${level.levelId} $path'
            .toLowerCase();
        if (!matchesText(haystack)) continue;
      }
      final slash = path.lastIndexOf('/');
      final name = slash < 0 ? path : path.substring(slash + 1);
      matchedLevels.add(LevelEntry(name: name, relativePath: path, level: level));
    }
    final matchedFolders = <LibraryEntry>[];
    if (!_updatesOnly && tokens.isNotEmpty) {
      for (final folder in current.folders) {
        if (matchesText('${folder.name} ${folder.relativePath}'.toLowerCase())) {
          matchedFolders.add(folder);
        }
      }
      for (final external in current.levels.whereType<ExternalLevelEntry>()) {
        if (matchesText('${external.name} ${external.relativePath}'.toLowerCase())) {
          matchedLevels.add(external);
        }
      }
    }
    return _cachedEntries = List.unmodifiable([..._sorted(matchedFolders), ..._sorted(matchedLevels)]);
  }

  List<LibraryEntry> get selectedEntries => [
    for (final entry in entries)
      if (selection.contains(entry.relativePath)) entry,
  ];

  List<LibraryEntry> _sorted(List<LibraryEntry> items) {
    final sorted = [...items];
    final sign = descending ? -1 : 1;
    sorted.sort((a, b) {
      final order = switch (sort) {
        LibrarySort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        LibrarySort.size => _sizeOf(a).compareTo(_sizeOf(b)),
        LibrarySort.recent => _installedAt(a).compareTo(_installedAt(b)),
      };
      if (order != 0) return order * sign;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return sorted;
  }

  static int _sizeOf(LibraryEntry entry) => entry is LevelEntry ? entry.level.sizeBytes : 0;

  static DateTime _installedAt(LibraryEntry entry) =>
      entry is LevelEntry ? entry.level.installedAt : DateTime.fromMillisecondsSinceEpoch(0);

  void setSort(LibrarySort value) {
    if (sort == value) return;
    sort = value;
    descending = defaultDescending(value);
    _cachedEntries = null;
    notifyListeners();
  }

  void toggleOrder() {
    descending = !descending;
    _cachedEntries = null;
    notifyListeners();
  }

  /// Explorer-style selection: click selects one, Ctrl toggles, Shift selects a range.
  void select(LibraryEntry entry, {bool toggle = false, bool range = false}) {
    _selectionCursor = entry.relativePath;
    final all = entries;
    if (range && _selectionAnchor != null) {
      final from = all.indexWhere((item) => item.relativePath == _selectionAnchor);
      final to = all.indexWhere((item) => item.relativePath == entry.relativePath);
      if (from >= 0 && to >= 0) {
        selection
          ..clear()
          ..addAll(all.sublist(min(from, to), max(from, to) + 1).map((item) => item.relativePath));
        _selectionChanged();
        return;
      }
    }

    if (toggle) {
      selection.contains(entry.relativePath) ? selection.remove(entry.relativePath) : selection.add(entry.relativePath);
    } else {
      selection
        ..clear()
        ..add(entry.relativePath);
    }
    _selectionAnchor = entry.relativePath;
    _selectionChanged();
  }

  void selectAll() {
    selection
      ..clear()
      ..addAll(entries.map((entry) => entry.relativePath));
    _selectionChanged();
  }

  void clearSelection() {
    if (selection.isEmpty) return;
    selection.clear();
    _selectionAnchor = _selectionCursor = null;
    _selectionChanged();
  }

  /// Dragging a selected entry moves the whole selection; otherwise just that entry.
  List<LibraryEntry> dragGroupFor(LibraryEntry entry) =>
      selection.contains(entry.relativePath) && selection.length > 1 ? selectedEntries : [entry];

  Future<void> goUp() {
    final index = currentPath.lastIndexOf('/');
    return openPath(index < 0 ? '' : currentPath.substring(0, index));
  }

  /// Path segments up to the current folder: [('Root', ''), ('Camellia', 'Camellia'), ...]
  List<(String name, String path)> get breadcrumb {
    final parts = currentPath.split('/').where((part) => part.isNotEmpty).toList();
    final crumbs = <(String, String)>[(l10n.root, '')];
    var path = '';
    for (final part in parts) {
      path = path.isEmpty ? part : '$path/$part';
      crumbs.add((part, path));
    }
    return crumbs;
  }

  /// Result of the last update check (level ID → newer level from the server).
  final Map<int, Level> _pendingUpdates = {};
  bool isCheckingUpdates = false;

  List<InstalledLevel> get installed => library?.getAll() ?? const [];
  int get installedCount => installed.length;
  int get totalSize => installed.fold(0, (sum, level) => sum + level.sizeBytes);
  int get updateCount => _pendingUpdates.length;
  String get rootPath => library?.rootPath ?? '';

  Level? updateFor(int levelId) => _pendingUpdates[levelId];

  /// Downloaded levels with an update, by song, wherever they are in the library.
  List<({InstalledLevel installed, Level remote})> get pendingUpdates => [
    for (final MapEntry(key: id, value: remote) in _pendingUpdates.entries)
      if (library?.get(id) case final installed?) (installed: installed, remote: remote),
  ];

  /// Updates of levels anywhere inside [folderPath].
  List<Level> updatesInside(String folderPath) => [
    for (final update in pendingUpdates)
      if (_pathOf(update.installed).startsWith('$folderPath/')) update.remote,
  ];

  /// Updates of [entries]: the levels themselves and the ones inside folders.
  List<Level> updatesOf(Iterable<LibraryEntry> entries) => [
    for (final entry in entries)
      ...switch (entry) {
        LevelEntry(:final level) => [?updateFor(level.levelId)],
        FolderEntry(:final relativePath) => updatesInside(relativePath),
        ExternalLevelEntry() => const <Level>[],
      },
  ];

  static String _pathOf(InstalledLevel level) => level.folderName.replaceAll(r'\', '/');

  /// The folder a level is in, relative to the library root (empty for the root).
  static String folderOf(InstalledLevel level) {
    final path = _pathOf(level);
    final index = path.lastIndexOf('/');
    return index < 0 ? '' : path.substring(0, index);
  }

  /// The entry [reveal] wants on screen; the library page scrolls to it and clears this.
  String? pendingReveal;

  /// Opens the folder a level is in and selects the level.
  Future<void> reveal(int levelId) async {
    final level = library?.get(levelId);
    if (level == null) return;
    if (isFiltering) clearFilters();
    final folder = folderOf(level);
    if (folder != currentPath) await openPath(folder);
    final entry = entries.where((entry) => entry is LevelEntry && entry.level.levelId == levelId).firstOrNull;
    if (entry == null) return;
    pendingReveal = entry.relativePath;
    select(entry);
  }

  Future<void> open(String path) async {
    _updateCheckToken?.cancel();
    final opened = await LevelLibrary.open(path);
    recovery = opened.recovery;
    await opened.pruneMissing();
    library = opened;
    organizer = LibraryOrganizer(opened);
    installs.manager = LevelManager(api, opened, settings: () => settings, metadataCache: metadataCache);
    _pendingUpdates.clear();
    _searchQuery = '';
    _updatesOnly = false;
    _cachedEntries = null;
    lastUpdateCheck = null;
    currentPath = '';

    // Renames folders the game cannot load (names with '+'), including ones added by hand.
    final renamed = await organizer!.fixUnloadableNames();
    if (renamed > 0) {
      onStatus(l10n.replacedPlusInFolders(renamed));
    }

    await refreshContents();
  }

  int _contentsRequest = 0;
  Future<void> _reading = Future.value();

  /// Reloads the current folder; goes back to the root if it no longer exists.
  Future<void> refreshContents() => _reading = _readContents(++_contentsRequest);

  Future<void> _readContents(int request) async {
    final current = organizer;
    if (current == null) return;

    final watch = Stopwatch()..start();
    try {
      var path = currentPath;
      if (path.isNotEmpty && !await Directory(current.fullPath(path)).exists()) path = '';
      final read = await current.list(path);
      // Another folder was opened, or something changed again, while this one was being read.
      if (request != _contentsRequest) return await _reading;
      currentPath = path;
      contents = read;
      FrameLog.note('read folder', watch.elapsed, detail: path.isEmpty ? '(root)' : path);
      final alive = {for (final entry in read.all) entry.relativePath};
      selection.removeWhere((path) => !alive.contains(path));
      _selectionChanged();
    } on LibraryOperationException catch (e) {
      onError(e.message);
    } on FileSystemException catch (e) {
      onError(l10n.couldNotReadFolder(e.message));
    }
    notifyListeners();
  }

  Future<void> openPath(String relativePath) async {
    final from = currentPath;
    if (relativePath != from) {
      // Going up to a parent can be redone with "forward"; going anywhere else starts a new history.
      if (relativePath.isEmpty || from.startsWith('$relativePath/')) {
        history?.recordBack(() => openPath(from));
      } else {
        history?.clearForward();
      }
    }
    currentPath = relativePath;
    _searchQuery = '';
    _updatesOnly = false;
    _cachedEntries = null;
    clearSelection();
    await refreshContents();
  }

  Future<void> createFolder(String name) => _organize((organizer) async {
    final created = await organizer.createFolder(currentPath, name);
    return l10n.createdFolder(created);
  });

  /// Whether touching this entry would collide with a running download:
  /// the downloading level itself, or any folder while downloads run (a pack download may be writing into it).
  /// Deleting or moving these would make the level reappear in the wrong place once the download finishes.
  bool _isBusy(LibraryEntry entry) => switch (entry) {
    LevelEntry(:final level) => installs.jobFor(level.levelId) != null,
    FolderEntry() => installs.activeCount > 0,
    ExternalLevelEntry() => false,
  };

  static String get _busyMessage => l10n.cantDoThisWhile;

  /// Drops entries that collide with downloads; also returns a note about how many were skipped.
  ({List<LibraryEntry> items, String skipped}) _withoutBusy(List<LibraryEntry> items) {
    final free = items.where((entry) => !_isBusy(entry)).toList();
    final skipped = items.length - free.length;
    return (items: free, skipped: skipped == 0 ? '' : l10n.skippedStillDownloading(skipped));
  }

  Future<void> renameEntry(LibraryEntry entry, String newName) => _organize((organizer) async {
    if (_isBusy(entry)) return _busyMessage;
    await organizer.rename(entry, newName);
    return l10n.renamedTo(newName);
  });

  /// Moves entries into one folder. One failure does not stop the rest.
  Future<void> moveEntries(List<LibraryEntry> all, String targetFolder) => _organize((organizer) async {
    final (:items, :skipped) = _withoutBusy(all);
    var moved = 0;
    final failures = <String>[];
    for (final entry in items) {
      try {
        await organizer.move(entry, targetFolder);
        moved++;
      } on LibraryOperationException catch (e) {
        failures.add('${entry.name}: ${e.message}');
      }
    }

    final where = targetFolder.isEmpty ? l10n.root : targetFolder;
    if (failures.isEmpty) {
      return l10n.movedItems(moved, where, skipped);
    }
    return l10n.movedButCouldNot(moved, failures.length, failures.first, skipped);
  });

  /// Deletes entries. Downloaded levels are also removed from the index.
  Future<void> deleteEntries(List<LibraryEntry> all) => _organize((organizer) async {
    final (:items, :skipped) = _withoutBusy(all);
    var count = 0;
    for (final entry in items) {
      if (entry is LevelEntry) {
        await installs.manager?.uninstall(entry.level.levelId);
        _pendingUpdates.remove(entry.level.levelId);
      } else {
        await organizer.delete(entry);
      }
      count++;
    }
    installs.refresh();
    return l10n.deletedItems(count, skipped);
  });

  Future<void> moveEntry(LibraryEntry entry, String targetFolder) => _organize((organizer) async {
    if (_isBusy(entry)) return _busyMessage;
    await organizer.move(entry, targetFolder);
    final where = targetFolder.isEmpty ? l10n.root : targetFolder;
    return l10n.movedEntry(entry.name, where);
  });

  /// Deletes a folder or an unindexed level folder entirely.
  Future<void> deleteEntry(LibraryEntry entry) => _organize((organizer) async {
    if (_isBusy(entry)) return _busyMessage;
    final removed = await organizer.delete(entry);
    installs.refresh();
    return removed == 0 ? l10n.deletedEntry(entry.name) : l10n.deletedWithLevels(removed, entry.name);
  });

  /// Lists one folder at a time for the move dialog, so large libraries stay fast.
  Future<FolderContents> browse(String relativePath) async {
    final current = organizer;
    if (current == null) return const FolderContents(path: '', folders: [], levels: []);
    try {
      return await current.list(relativePath);
    } on FileSystemException {
      return FolderContents(path: relativePath, folders: const [], levels: const []);
    }
  }

  Future<void> _organize(Future<String> Function(LibraryOrganizer organizer) action) async {
    final current = organizer;
    if (current == null) return;

    try {
      onStatus(await action(current));
    } on LibraryOperationException catch (e) {
      onError(e.message);
    } on FileSystemException catch (e) {
      onError(l10n.folderOperationFailed(e.message));
    }
    await refreshContents();
  }

  int _seenCompleted = 0;

  /// Called when downloads change; clears update marks of levels that now have the new version.
  void onInstallsChanged() {
    if (_disposed) return;
    // Only a successful download changes the folder; failed or cancelled ones leave disk untouched.
    final completed = _seenCompleted != installs.completedCount;
    if (completed) {
      _seenCompleted = installs.completedCount;
      unawaited(refreshContents());
    }
    final current = library;
    final before = _pendingUpdates.length;
    _pendingUpdates.removeWhere((id, remote) {
      final item = current?.get(id);
      return item == null || item.fileId.toLowerCase() == (remote.fileId ?? '').toLowerCase();
    });
    if (completed || _pendingUpdates.length != before) {
      if (_pendingUpdates.isEmpty) _updatesOnly = false;
      _cachedEntries = null;
      notifyListeners();
    }
  }

  /// When updates were last checked, or null if not yet.
  DateTime? lastUpdateCheck;

  /// Levels checked so far while [isCheckingUpdates].
  ({int done, int total}) updateCheckProgress = (done: 0, total: 0);

  /// Whether the user didn't ask for the check that is running.
  bool _isQuietCheck = false;
  CancelToken? _updateCheckToken;
  bool _disposed = false;

  /// Progress (0-1) of a change to the whole library or of a check for updates the user asked for, or null.
  double? get workProgress {
    final (:done, :total) = isMaintaining ? _maintained : updateCheckProgress;
    final isWorking = isMaintaining || isCheckingUpdates && !_isQuietCheck;
    return !isWorking
        ? null
        : total == 0
        ? 0
        : done / total;
  }

  /// Checks for updates the first time the library is shown, without a message unless there are some.
  Future<void> checkUpdatesOnce() async {
    if (lastUpdateCheck == null && installedCount > 0) await checkUpdates(quiet: true);
  }

  Future<void> checkUpdates({bool quiet = false}) async {
    final manager = installs.manager;
    if (manager == null || isCheckingUpdates) return;

    isCheckingUpdates = true;
    _isQuietCheck = quiet;
    final token = _updateCheckToken = CancelToken();
    updateCheckProgress = (done: 0, total: installedCount);
    if (!quiet) onStatus(l10n.checkingForUpdates);
    notifyListeners();

    try {
      final missing = await manager.library.pruneMissing(isBusy: (id) => installs.jobFor(id) != null);
      final result = await manager.checkUpdates(
        cancelToken: token,
        onProgress: (done, total) {
          updateCheckProgress = (done: done, total: total);
          if (!_disposed) notifyListeners();
        },
      );
      // Another library folder was opened meanwhile.
      if (installs.manager != manager || token.isCancelled) return;

      if (result.total > 0 && result.unchecked == result.total) {
        if (!quiet) onError(l10n.couldNotCheckForUpdates(result.error ?? ''));
        return;
      }
      _pendingUpdates
        ..clear()
        ..addEntries(result.updates.map((u) => MapEntry(u.installed.levelId, u.remote)));
      if (_pendingUpdates.isEmpty) _updatesOnly = false;
      _cachedEntries = null;
      lastUpdateCheck = DateTime.now();
      if (result.metadataUpdated > 0 || missing.isNotEmpty) await refreshContents();

      if (quiet && result.updates.isEmpty && missing.isEmpty) return;
      final updates = result.updates.length;
      onStatus(
        [
          updates == 0 ? l10n.everythingIsUpTo : l10n.updatesAvailable(updates),
          if (missing.isNotEmpty) l10n.removedMissingLevels(missing.length),
          if (result.unchecked > 0) l10n.levelsNotChecked(result.unchecked),
        ].join(),
      );
    } on OperationCancelledException {
      // Stopped because the folder changed or the controller was disposed.
    } on FileSystemException catch (e) {
      if (!quiet) onError(l10n.couldNotCheckForUpdates(e.message));
    } finally {
      if (_updateCheckToken == token) _updateCheckToken = null;
      isCheckingUpdates = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Updates the stored metadata (difficulty, song, artist, creator) of an already-installed level if changed.
  Future<void> syncLevelMetadata(Level remote) async {
    final current = library?.get(remote.id);
    if (current == null || remote.isDeleted) return;
    final song = remote.song.isNotEmpty ? remote.song : current.song;
    final artist = remote.artist.isNotEmpty ? remote.artist : current.artist;
    final creator = remote.creatorDisplay ?? current.creator;
    final difficulty = remote.difficulty?.name ?? current.difficulty;
    if (song == current.song &&
        artist == current.artist &&
        creator == current.creator &&
        difficulty == current.difficulty) {
      return;
    }
    await library!.set(current.copyWith(song: song, artist: artist, creator: creator, difficulty: difficulty));
    _cachedEntries = null;
    await refreshContents();
  }

  Future<void> updateAll() => update(_pendingUpdates.values.toList());

  /// Queues every level at once, so each one shows that it is waiting.
  Future<void> update(List<Level> levels) async {
    final several = levels.length > 1;
    final running = [for (final level in levels) installs.install(level, quiet: several)];
    final jobs = [for (final level in levels) ?installs.jobFor(level.id)];
    await Future.wait(running);
    final failed = jobs.where((job) => job.phase == InstallPhase.failed).length;
    if (several && failed > 0) onError(l10n.updatesFailed(failed));
  }

  Future<void> uninstall(InstalledLevel level) async {
    final manager = installs.manager;
    if (manager == null || installs.jobFor(level.levelId) != null) return;

    try {
      await manager.uninstall(level.levelId);
      _pendingUpdates.remove(level.levelId);
      await refreshContents();
      onStatus(l10n.deletedLevel(level.song));
    } on FileSystemException catch (e) {
      onError(l10n.couldNotDelete(e.message));
    } finally {
      notifyListeners();
      // Also refresh the download buttons on the levels page.
      installs.refresh();
    }
  }

  // ── Applying the download settings to levels already in the library ──

  /// What is being done to the downloaded levels ("Getting level info (50/389)"), or null when idle.
  String? maintenanceProgress;

  /// Levels done so far while [isMaintaining].
  ({int done, int total}) _maintained = (done: 0, total: 0);

  bool get isMaintaining => maintenanceProgress != null;

  void _reportMaintenance(String? progress, [int done = 0, int total = 0]) {
    maintenanceProgress = progress;
    _maintained = (done: done, total: total);
    notifyListeners();
  }

  /// Runs [work] unless downloads are running (they write into the library) or another run is going.
  /// Returns null (with the reason in the status) when it didn't run or TUF couldn't be reached.
  Future<T?> _maintain<T>(Future<T> Function(LibraryMaintenance maintenance) work) async {
    final current = library;
    if (current == null || isMaintaining) return null;
    if (installs.activeCount > 0) {
      onError(l10n.cantDoThisWhile);
      return null;
    }
    try {
      return await work(LibraryMaintenance(api, current));
    } on TufApiException catch (e) {
      onError(l10n.couldNotGetLevelInfo(e.message));
      return null;
    } finally {
      _reportMaintenance(null);
    }
  }

  Future<Map<int, Level>> _fetchInstalledInfo(LibraryMaintenance maintenance, List<InstalledLevel> levels) {
    _reportMaintenance(l10n.gettingLevelInfo(0, levels.length));
    return maintenance.fetchInfo(
      levels,
      onProgress: (done, total) => _reportMaintenance(l10n.gettingLevelInfo(done, total), done, total),
    );
  }

  /// What applying the download settings would do: the folders [template] names differently, plus the TUF info
  /// that filling in level files needs. null if it couldn't run.
  Future<LibraryApplyPlan?> planApply(String template) => _maintain((maintenance) async {
    final levels = installed;
    final info = await _fetchInstalledInfo(maintenance, levels);
    return LibraryApplyPlan(renames: LibraryMaintenance.planRenames(levels, info, template), info: info);
  });

  /// Renames the planned folders, then (with [fill]) writes TUF's song, artist and author into every downloaded
  /// level's file where they are empty or differ.
  Future<void> apply(LibraryApplyPlan plan, {required bool fill}) async {
    await _maintain((maintenance) async {
      final messages = <String>[];
      if (plan.renames.isNotEmpty) {
        final result = await maintenance.rename(
          plan.renames,
          skip: (levelId) => installs.jobFor(levelId) != null,
          onProgress: (done, total) => _reportMaintenance(l10n.renamingFolders(done, total), done, total),
        );
        messages.add(
          result.failures.isEmpty
              ? l10n.renamedFolders(result.renamed)
              : l10n.renamedFoldersWithFailures(result.renamed, result.failures.length, result.failures.first),
        );
      }
      if (fill) {
        // Read the levels again: the folders may have just moved.
        final result = await maintenance.fillCharts(
          installed,
          plan.info,
          onProgress: (done, total) => _reportMaintenance(l10n.checkingLevelFiles(done, total), done, total),
        );
        messages.add(
          l10n.filledLevelFiles(result.changed) + (result.failed > 0 ? l10n.levelFilesNotEdited(result.failed) : ''),
        );
      }
      onStatus(messages.join(' '));
    });
    await refreshContents();
  }

  Future<void> changeFolder() async {
    if (installs.activeCount > 0) {
      onError(l10n.cantChangeTheFolder);
      return;
    }

    final path = await getDirectoryPath(confirmButtonText: l10n.useThisFolder);
    if (path == null) return;

    try {
      await open(path);
      final current = settings ?? AppSettings(libraryPath: path);
      current.libraryPath = library!.rootPath;
      settings = current;
      await current.save();
      onStatus(l10n.libraryFolderChanged(library!.rootPath));
      installs.refresh();
      if (recovery case final message?) onError(message);
    } on FileSystemException catch (e) {
      onError(l10n.couldNotOpenFolder(e.message));
    }
  }

  Future<void> openFolder([InstalledLevel? level]) async {
    final current = library;
    if (current == null) return;
    await openFolderPath(level == null ? '' : level.folderName);
  }

  /// Opens a library-relative path in Explorer; the current folder if omitted.
  Future<void> openFolderPath([String? relativePath]) async {
    final current = organizer;
    if (current == null) return;
    try {
      final path = current.fullPath(relativePath?.isNotEmpty == true ? relativePath! : currentPath);
      if (!await Directory(path).exists()) return;
      await launchUrl(Uri.directory(path));
    } on LibraryOperationException catch (e) {
      onError(e.message);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _updateCheckToken?.cancel();
    selectionRevision.dispose();
    super.dispose();
  }
}
