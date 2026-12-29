import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_update.dart';
import '../core/folder_template.dart';
import '../core/frame_log.dart';
import '../core/l10n.dart';
import '../core/level_downloader.dart';
import '../core/level_library.dart';
import '../core/level_manager.dart';
import '../core/level_sizes.dart';
import '../core/library_maintenance.dart';
import '../core/library_organizer.dart';
import '../core/models/difficulty.dart';
import '../core/models/facet.dart';
import '../core/models/level.dart';
import '../core/models/search_models.dart';
import '../core/tuf_api_client.dart';
import '../core/video_links.dart';
import '../core/video_thumbnails.dart';
import 'browse_controllers.dart';
import 'navigation_history.dart';
import 'packs_controller.dart';
import 'update_controller.dart';
import 'view_state.dart';

export '../core/library_maintenance.dart' show FolderRename, LibraryApplyPlan;
export 'browse_controllers.dart';
export 'navigation_history.dart';
export 'packs_controller.dart';
export 'update_controller.dart';
export 'view_state.dart';

enum AppPage { levels, packs, clears, leaderboard, creators, library }

enum LevelInstallState { notInstalled, installed, updateAvailable, notDownloadable }

/// Exposes [AppController] to the widget tree.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.controller, required super.child});

  final AppController controller;

  static AppController of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.controller;

  @override
  bool updateShouldNotify(AppScope oldWidget) => controller != oldWidget.controller;
}

/// App-wide state: current page, status message, startup and the page controllers.
class AppController extends ChangeNotifier {
  /// [api] and [updater] are only passed by tests to plug in a fake server.
  AppController({TufApiClient? api, AppUpdater? updater}) : api = api ?? TufApiClient() {
    installs = InstallCenter(
      onStatus: setStatus,
      onError: reportError,
      canStart: () => updates.phase != UpdatePhase.installing,
    );
    levels = LevelsController(api: this.api, onStatus: setStatus);
    library = LibraryController(
      api: this.api,
      installs: installs,
      metadataCache: levelSizes,
      onStatus: setStatus,
      onError: reportError,
    );
    packs = PacksController(
      api: this.api,
      levels: levels,
      installs: installs,
      onStatus: setStatus,
      onError: reportError,
    );
    clears = ClearsController(this.api, catalog: () => levels.catalog);
    leaderboard = LeaderboardController(this.api);
    creators = CreatorsController(this.api);
    updates = UpdateController(
      updater ?? AppUpdater(this.api),
      isBusy: () => (downloadProgress ?? library.workProgress) != null,
      work: Listenable.merge([installs, packs, library]),
    );
    installs.addListener(library.onInstallsChanged);
    packs.history = history;
    library.history = history;
  }

  /// Forward history for back/forward navigation (keyboard shortcuts and mouse side buttons).
  final history = NavigationHistory();

  final TufApiClient api;
  late final VideoThumbnails thumbnails = VideoThumbnails(api);
  late final LevelSizes levelSizes = LevelSizes(api);
  late final InstallCenter installs;
  late final LevelsController levels;
  late final LibraryController library;
  late final PacksController packs;
  late final ClearsController clears;
  late final LeaderboardController leaderboard;
  late final CreatorsController creators;
  late final UpdateController updates;

  /// Overall progress (0-1) of all downloads, or null when there are none.
  double? get downloadProgress => switch (packs.download) {
    final download? => download.progress(installs.fractionOf),
    null => installs.activeCount == 0 ? null : installs.progress,
  };

  /// Overall progress (0-1) of the work going on in the background, or null when there is none.
  double? get workProgress => downloadProgress ?? library.workProgress ?? updates.progress;

  final ValueNotifier<AppPage> pageNotifier = ValueNotifier(AppPage.levels);
  final ValueNotifier<String> statusNotifier = ValueNotifier(l10n.loading);
  final ValueNotifier<double> zoomNotifier = ValueNotifier(1);

  AppPage get page => pageNotifier.value;
  set page(AppPage value) => pageNotifier.value = value;
  String get status => statusNotifier.value;
  set status(String value) => statusNotifier.value = value;
  String? startupError;

  void setPage(AppPage value) {
    if (page == value) return;
    pageNotifier.value = value;
    history.clearForward();
    // Lists other than levels are loaded the first time their page is shown.
    switch (value) {
      case AppPage.packs:
        packs.ensureLoaded();
      case AppPage.clears:
        clears.ensureLoaded();
      case AppPage.leaderboard:
        leaderboard.ensureLoaded();
      case AppPage.creators:
        creators.ensureLoaded();
      case AppPage.library:
        unawaited(library.checkUpdatesOnce());
      case AppPage.levels:
        break;
    }
    notifyListeners();
  }

  void setStatus(String message) {
    statusNotifier.value = message;
  }

  final _errors = StreamController<String>.broadcast();

  /// Failures that the page itself doesn't show. TufApp pops them up, since the status line is easy to miss and
  /// other pages cover it.
  Stream<String> get errors => _errors.stream;

  void reportError(String message) {
    setStatus(message);
    _errors.add(message);
  }

  /// The chosen UI language. null follows the system language.
  AppLanguage? languageChoice;

  /// Changes the UI language and saves it to the settings file. null follows the system language.
  /// [TufApp] listens and rebuilds the whole tree.
  Future<void> setLanguage(AppLanguage? choice) async {
    languageChoice = choice;
    appLanguage = choice ?? AppLanguage.system;
    notifyListeners();
    await _saveSettings((settings) => settings.language = choice);
  }

  /// UI zoom factor (1 = 100%). The whole UI is scaled, like zooming a web page.
  double get zoom => zoomNotifier.value;
  set zoom(double value) => zoomNotifier.value = value;

  /// Zoom steps, the same as browsers use.
  static const zoomLevels = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0];

  void zoomIn() => setZoom(zoomLevels.firstWhere((level) => level > zoom + 0.001, orElse: () => zoomLevels.last));

  void zoomOut() => setZoom(zoomLevels.lastWhere((level) => level < zoom - 0.001, orElse: () => zoomLevels.first));

  void resetZoom() => setZoom(1);

  Future<void> setZoom(double value) async {
    final clamped = value.clamp(zoomLevels.first, zoomLevels.last);
    if (clamped == zoom) return;
    zoomNotifier.value = clamped;
    setStatus(l10n.zoomPercent((zoom * 100).round()));
    notifyListeners();
    await _saveSettings((settings) => settings.zoom = zoom == 1 ? null : zoom);
  }

  /// How new downloads are named, e.g. "{artist} - {song} [{id}]". Levels already in the library keep their folders.
  String get levelFolderTemplate => library.settings?.levelFolderTemplate ?? LevelFolderTemplate.defaultTemplate;

  /// An empty template (or the default) goes back to the default.
  Future<void> setLevelFolderTemplate(String template) async {
    final value = template.trim().isEmpty || template == LevelFolderTemplate.defaultTemplate ? null : template;
    if (library.settings?.levelFolderTemplate == value) return;
    final saving = _saveSettings((settings) => settings.levelFolderTemplate = value);
    // The page shows the change without waiting for the file.
    notifyListeners();
    await saving;
  }

  /// Whether downloads get the song, artist and author from TUF written into the level file.
  bool get fillChartMetadata => library.settings?.fillChartMetadata ?? false;

  Future<void> setFillChartMetadata(bool value) async {
    if (fillChartMetadata == value) return;
    final saving = _saveSettings((settings) => settings.fillChartMetadata = value);
    // The page shows the change without waiting for the file.
    notifyListeners();
    await saving;
  }

  /// Steps back within the current tab: closes the open pack, or goes up one library folder.
  /// Returns false if there is nothing to go back to.
  bool goBackInPage() {
    switch (page) {
      case AppPage.packs when packs.openedPack != null:
        packs.close();
        return true;
      case AppPage.library when library.currentPath.isNotEmpty:
        library.goUp();
        return true;
      default:
        return false;
    }
  }

  /// Saves run one after another, so quick changes (typing a template) never write the file at the same time.
  Future<void> _settingsSaving = Future.value();

  Future<void> _saveSettings(void Function(AppSettings settings) change) {
    final settings = library.settings;
    if (settings == null) return Future.value();
    change(settings);
    return _settingsSaving = _settingsSaving.then((_) async {
      try {
        await settings.save();
      } on FileSystemException catch (e) {
        reportError(l10n.couldNotSaveSettings(e.message));
      }
    });
  }

  // ── Remembering how pages were left ──

  final _rememberedViews = <String, ({RemembersView page, VoidCallback listener})>{};
  Timer? _viewSaveTimer;

  /// Restores the saved view of [page] and saves it from now on.
  void _rememberView(String key, RemembersView page) {
    if (_rememberedViews.containsKey(key)) return;
    if (library.settings?.views[key] case final saved?) page.restoreView(saved);
    void listener() => _onViewChanged(key, page);
    _rememberedViews[key] = (page: page, listener: listener);
    page.addListener(listener);
  }

  void _onViewChanged(String key, RemembersView page) {
    final views = library.settings?.views;
    if (views == null) return;
    final view = page.saveView();
    if (jsonEncode(view) == jsonEncode(views[key] ?? const {})) return;
    view.isEmpty ? views.remove(key) : views[key] = view;
    // Dragging a slider changes it many times.
    _viewSaveTimer?.cancel();
    _viewSaveTimer = Timer(const Duration(milliseconds: 400), () => _saveSettings((_) {}));
  }

  /// [settings] are the settings main() already read to pick the language early (read here if null).
  Future<void> initialize({AppSettings? settings}) async {
    if (startupError != null) {
      startupError = null;
      notifyListeners();
    }
    setStatus(l10n.loading);

    try {
      settings ??= await AppSettings.load();
      settings
        ..language = languageChoice
        ..zoom = zoom == 1 ? null : zoom;
      library.settings = settings;
      _rememberView('packs', packs);
      _rememberView('clears', clears);
      _rememberView('leaderboard', leaderboard);
      _rememberView('creators', creators);
      _rememberView('library', library);
      final tags = _tryList(api.getTags());
      final curations = _tryList(api.getCurationTypes());
      // Wait for both together; awaiting them one by one would leave the second failure unhandled if the first throws.
      final ready = await Future.wait([library.open(settings.libraryPath), api.getDifficulties()]);
      final catalog = DifficultyCatalog(ready[1] as List<Difficulty>);

      if (library.recovery case final message?) {
        reportError(message);
      } else {
        setStatus('');
      }
      final (tagCatalog, curationCatalog) = (FacetCatalog(await tags), FacetCatalog(await curations));
      levels.setCatalogs(catalog, tags: tagCatalog, curationTypes: curationCatalog);
      _rememberView('levels', levels);
      clears.onCatalogLoaded();
      await levels.search();
    } on TufApiException catch (e) {
      _failStartup(e.message);
    } on FileSystemException catch (e) {
      _failStartup(e.message);
    } on StateError catch (e) {
      _failStartup(e.message);
    } on Object catch (e) {
      // Unexpected errors must not leave the app stuck on "Loading"; the user can retry.
      _failStartup('$e');
    }
  }

  /// The rest of the app works without tags and curation types, so failures are swallowed.
  static Future<List<FacetItem>> _tryList(Future<List<FacetItem>> request) async {
    try {
      return await request;
    } on Object {
      return const [];
    }
  }

  void _failStartup(String message) {
    startupError = message;
    setStatus(l10n.couldNotStart(message));
    notifyListeners();
  }

  Difficulty? difficultyNamed(String? name) => levels.catalog?.named(name);

  /// Opens only http/https links in the browser.
  /// When several links are joined with spaces (like the video field), opens the first one.
  Future<void> openLink(String? url) async {
    final first = VideoLinks.primary(url);
    final uri = first == null ? null : Uri.tryParse(first);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        reportError(l10n.couldNotOpenLink(url ?? ''));
      }
    } on PlatformException {
      reportError(l10n.couldNotOpenLink(url ?? ''));
    }
  }

  @override
  void dispose() {
    for (final entry in _rememberedViews.values) {
      entry.page.removeListener(entry.listener);
    }
    _rememberedViews.clear();
    installs.removeListener(library.onInstallsChanged);
    updates.dispose();
    _viewSaveTimer?.cancel();
    _errors.close();
    pageNotifier.dispose();
    statusNotifier.dispose();
    zoomNotifier.dispose();
    levels.dispose();
    library.dispose();
    packs.dispose();
    clears.dispose();
    leaderboard.dispose();
    creators.dispose();
    installs.dispose();
    api.close();
    super.dispose();
  }
}

// ───────────────────────── Downloads ─────────────────────────

enum InstallPhase { queued, preparing, downloading, extracting, done, failed, cancelled }

/// Downloading a single level: waiting, running or finished.
class InstallJob extends ChangeNotifier {
  InstallJob(this.level, {this.parentFolder, this.isUpdate = false});

  final Level level;
  final String? parentFolder;

  /// Whether this replaces a level already in the library.
  final bool isUpdate;

  final CancelToken cancelToken = CancelToken();

  int get levelId => level.id;

  InstallPhase phase = InstallPhase.queued;

  /// null when progress is unknown (preparing or extracting).
  double? fraction = 0;

  /// How far it is (0-1), as part of the progress of several downloads. Extracting takes a moment after the whole file
  /// has arrived.
  double get completed => phase == InstallPhase.extracting ? 1 : fraction ?? 0;

  int bytesReceived = 0;
  int? totalBytes;

  /// Bytes per second over about the last second, or null until it is known.
  double? speed;

  /// Why it failed.
  String? error;

  /// Size on disk once downloaded.
  int? installedBytes;

  bool get isCancelling => cancelToken.isCancelled;

  /// Short status for the narrow button, e.g. "42%" or "Extracting".
  String get shortText => isCancelling
      ? l10n.cancelling
      : switch (phase) {
          InstallPhase.queued => l10n.waiting,
          InstallPhase.preparing => l10n.preparing,
          InstallPhase.downloading => switch (fraction) {
            final fraction? => '${(fraction * 100).round()}%',
            null => formatBytes(bytesReceived),
          },
          InstallPhase.extracting => l10n.extracting,
          InstallPhase.done => l10n.done,
          InstallPhase.failed => error ?? '',
          InstallPhase.cancelled => l10n.cancelled,
        };

  final _clock = Stopwatch();
  Duration _sampledAt = Duration.zero;
  int _sampledBytes = 0;
  final Completer<bool> _done = Completer<bool>();

  /// Completes with whether this job succeeded once it finishes.
  Future<bool> get done => _done.future;

  void report(InstallProgress progress) {
    switch (progress.stage) {
      case InstallStage.fetchingInfo:
        phase = InstallPhase.preparing;
        fraction = null;
      case InstallStage.downloading:
        phase = InstallPhase.downloading;
        fraction = progress.download?.fraction;
        bytesReceived = progress.download?.bytesReceived ?? 0;
        totalBytes = progress.download?.totalBytes;
        _measureSpeed();
      case InstallStage.extracting:
        phase = InstallPhase.extracting;
        fraction = null;
        speed = null;
      case InstallStage.completed:
        fraction = 1;
    }
    notifyListeners();
  }

  void _measureSpeed() {
    _clock.start();
    final passed = _clock.elapsed - _sampledAt;
    if (passed < const Duration(seconds: 1)) return;
    final instant = (bytesReceived - _sampledBytes) * Duration.microsecondsPerSecond / passed.inMicroseconds;
    speed = speed == null ? instant : speed! * 0.7 + instant * 0.3;
    _sampledAt = _clock.elapsed;
    _sampledBytes = bytesReceived;
  }

  void _finish(InstallPhase result, {String? error, int? installedBytes}) {
    _clock.stop();
    phase = result;
    this.error = error;
    this.installedBytes = installedBytes;
    if (!_done.isCompleted) _done.complete(result == InstallPhase.done);
    notifyListeners();
  }

  void cancel() {
    cancelToken.cancel();
    notifyListeners();
  }
}

/// Running, waiting and recently finished downloads. A level is never downloaded twice at once, and every page shows
/// the same progress.
class InstallCenter extends ChangeNotifier {
  InstallCenter({required this.onStatus, void Function(String message)? onError, bool Function()? canStart})
    : onError = onError ?? onStatus,
      _canStartCheck = canStart;

  /// Downloads beyond this many wait for their turn.
  static const maxParallel = 3;

  static const _maxRecent = 30;

  final void Function(String message) onStatus;

  /// Failures, shown more prominently than [onStatus].
  final void Function(String message) onError;
  final bool Function()? _canStartCheck;
  LevelManager? manager;

  /// Whether new downloads are allowed right now (false while the app is closing to install an update).
  bool get canStart => _canStartCheck?.call() ?? true;

  final Map<int, InstallJob> _jobs = {};
  final Set<InstallJob> _runningJobs = {};
  final List<InstallJob> _recent = [];
  bool _disposed = false;

  InstallJob? jobFor(int levelId) => _jobs[levelId];

  /// How far the download of a level is (0-1); 0 if it isn't running.
  double fractionOf(int levelId) => _jobs[levelId]?.completed ?? 0;

  /// Running and waiting downloads, in the order they were started.
  Iterable<InstallJob> get jobs => _jobs.values;

  /// Downloads currently holding a slot (at most [maxParallel]).
  Iterable<InstallJob> get runningJobs => _runningJobs;

  /// Downloaded and failed levels of this session, newest first. A level started again leaves this list.
  List<InstallJob> get recent => List.unmodifiable(_recent);

  int get activeCount => _jobs.length;

  int get failedCount => _recent.where((job) => job.phase == InstallPhase.failed).length;

  /// Goes up whenever a download ends, so listeners can tell finished files from other changes.
  int finishedCount = 0;

  /// Goes up only when a download succeeds and writes into the library.
  int completedCount = 0;

  /// Downloads started since nothing was running, for the overall [progress].
  int _batchTotal = 0;

  /// Overall progress (0-1) of everything started since nothing was running.
  double get progress {
    if (_jobs.isEmpty || _batchTotal <= 0) return 1;
    final running = _jobs.values.fold(0.0, (sum, job) => sum + job.completed);
    return ((_batchTotal - _jobs.length + running) / _batchTotal).clamp(0.0, 1.0);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void clearRecent() {
    _recent.clear();
    _notify();
  }

  void cancelAll() {
    for (final job in _jobs.values.toList()) {
      job.cancel();
    }
  }

  int _running = 0;
  final _waiting = Queue<Completer<void>>();

  /// Waits until fewer than [maxParallel] downloads run. Every return needs a [_releaseSlot].
  Future<void> _takeSlot(CancelToken token) async {
    if (_running < maxParallel) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await Future.any([turn.future, token.whenCancelled]);
    if (token.isCancelled) {
      // Not in the queue anymore: the turn came at the same moment, so hand it on.
      if (!_waiting.remove(turn)) _releaseSlot();
      throw const OperationCancelledException();
    }
  }

  void _releaseSlot() => _waiting.isEmpty ? _running-- : _waiting.removeFirst().complete();

  /// Redraws download buttons after the library changes (delete, folder change).
  void refresh() => _notify();

  LevelInstallState stateOf(Level level) {
    final installed = manager?.library.get(level.id);
    if (installed != null) {
      final remoteFileId = level.fileId;
      final isLatest = remoteFileId == null || remoteFileId.toLowerCase() == installed.fileId.toLowerCase();
      return isLatest ? LevelInstallState.installed : LevelInstallState.updateAvailable;
    }
    return LevelDownloader.isTufCdnLink(level.dlLink)
        ? LevelInstallState.notInstalled
        : LevelInstallState.notDownloadable;
  }

  /// Downloads a level, into [parentFolder] of the library if given ('/'-separated).
  /// Returns true on success.
  /// With [quiet], a failure is only a status message (the caller sums up several downloads).
  Future<bool> install(Level level, {String? parentFolder, bool quiet = false}) async {
    final current = manager;
    if (_disposed || current == null || !canStart || _jobs.containsKey(level.id)) return false;

    final job = InstallJob(level, parentFolder: parentFolder, isUpdate: current.library.get(level.id) != null);
    if (_jobs.isEmpty) _batchTotal = 0;
    _batchTotal++;
    _jobs[level.id] = job;
    _recent.removeWhere((old) => old.levelId == level.id);
    _notify();

    void fail(String reason, String status) {
      job._finish(InstallPhase.failed, error: reason);
      if (!_disposed) (quiet ? onStatus : onError)(status);
    }

    try {
      await _takeSlot(job.cancelToken);
      _runningJobs.add(job);
      _notify();
      try {
        final installed = await current.install(
          level,
          onProgress: job.report,
          cancelToken: job.cancelToken,
          parentFolder: parentFolder,
        );
        job._finish(InstallPhase.done, installedBytes: installed.sizeBytes);
      } finally {
        _runningJobs.remove(job);
        _releaseSlot();
      }
      if (!_disposed) onStatus(l10n.downloadedSong(level.song));
      return true;
    } on OperationCancelledException {
      job._finish(InstallPhase.cancelled);
      if (!_disposed) onStatus(l10n.downloadCancelled(level.song));
    } on LevelNotDownloadableException catch (e) {
      final link = e.alternativeLink;
      final text = link == null ? e.toString() : l10n.tryThisLinkInstead(e, link);
      fail(text, text);
    } on TufApiException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on FileSystemException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on FormatException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on Object catch (e) {
      // Anything else (a broken zip, ...) must show up as a failed download too, not just disappear.
      fail('$e', l10n.downloadFailed(level.song, '$e'));
    } finally {
      _jobs.remove(level.id);
      finishedCount++;
      if (job.phase == InstallPhase.done) {
        completedCount++;
      } else if (job.phase == InstallPhase.cancelled && _batchTotal > 0) {
        // Cancelled jobs must not count as 100% completed in the batch progress.
        _batchTotal--;
      }
      // The user knows about downloads they cancelled.
      if (job.phase != InstallPhase.cancelled) {
        _recent.insert(0, job);
        if (_recent.length > _maxRecent) _recent.removeLast();
      }
      _notify();
    }
    return false;
  }

  /// Starts a failed download again, into the same folder.
  Future<bool> retry(InstallJob job) => install(job.level, parentFolder: job.parentFolder);

  /// Retries every failed download in [recent].
  Future<void> retryFailed() async {
    final failed = _recent.where((job) => job.phase == InstallPhase.failed).toList();
    if (failed.isEmpty) return;
    final several = failed.length > 1;
    await Future.wait([for (final job in failed) install(job.level, parentFolder: job.parentFolder, quiet: several)]);
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAll();
    super.dispose();
  }
}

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
  String _searchQuery = '';
  bool _updatesOnly = false;
  List<LibraryEntry>? _cachedEntries;
  FolderContents? _cachedForContents;
  LibrarySort? _cachedForSort;

  String get searchQuery => _searchQuery;
  bool get updatesOnly => _updatesOnly;
  bool get isFiltering => _searchQuery.trim().isNotEmpty || _updatesOnly;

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
  ViewState saveView() => {if (sort != LibrarySort.name) 'sort': sort.name};

  @override
  void restoreView(ViewState saved) {
    sort = saved.choice('sort', LibrarySort.values) ?? sort;
    _cachedEntries = null;
    notifyListeners();
  }

  /// Entries in the chosen sort order, folders first.
  /// While searching or filtering by updates, searches across the whole library (including subfolders).
  List<LibraryEntry> get entries {
    final current = contents;
    if (current == null) return const [];
    if (_cachedEntries != null && identical(_cachedForContents, current) && _cachedForSort == sort) {
      return _cachedEntries!;
    }
    _cachedForContents = current;
    _cachedForSort = sort;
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
    switch (sort) {
      case LibrarySort.name:
        sorted.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case LibrarySort.size:
        sorted.sort((a, b) => _sizeOf(b).compareTo(_sizeOf(a)));
      case LibrarySort.recent:
        sorted.sort((a, b) => _installedAt(b).compareTo(_installedAt(a)));
    }
    return sorted;
  }

  static int _sizeOf(LibraryEntry entry) => entry is LevelEntry ? entry.level.sizeBytes : 0;

  static DateTime _installedAt(LibraryEntry entry) =>
      entry is LevelEntry ? entry.level.installedAt : DateTime.fromMillisecondsSinceEpoch(0);

  void setSort(LibrarySort value) {
    if (sort == value) return;
    sort = value;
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

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}
