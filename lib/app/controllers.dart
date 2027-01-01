import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_update.dart';
import '../core/folder_template.dart';
import '../core/l10n.dart';
import '../core/level_manager.dart';
import '../core/level_sizes.dart';
import '../core/models/difficulty.dart';
import '../core/models/facet.dart';
import '../core/models/search_models.dart';
import '../core/tuf_api_client.dart';
import '../core/video_links.dart';
import '../core/video_thumbnails.dart';
import 'browse_controllers.dart';
import 'install_controller.dart';
import 'levels_controller.dart';
import 'library_controller.dart';
import 'navigation_history.dart';
import 'packs_controller.dart';
import 'update_controller.dart';
import 'view_state.dart';

export '../core/library_maintenance.dart' show FolderRename, LibraryApplyPlan;
export 'browse_controllers.dart';
export 'install_controller.dart';
export 'levels_controller.dart';
export 'library_controller.dart';
export 'navigation_history.dart';
export 'packs_controller.dart';
export 'update_controller.dart';
export 'view_state.dart';
enum AppPage { levels, packs, clears, leaderboard, creators, library }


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
    levels = LevelsController(
      api: this.api,
      onStatus: setStatus,
      installedIds: () => library.library?.getAll().map((item) => item.levelId) ?? const [],
    );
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
    library.addListener(levels.onLibraryChanged);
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

  /// True on first launch (no settings.json yet) until the user completes the initial setup dialog.
  bool needsSetup = false;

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
    // Defer writing settings.json until initial setup finishes so closing mid-setup re-prompts next time.
    if (needsSetup) return Future.value();
    return _settingsSaving = _settingsSaving.then((_) async {
      try {
        await settings.save();
      } on FileSystemException catch (e) {
        reportError(l10n.couldNotSaveSettings(e.message));
      }
    });
  }

  /// Applies the user's choices from the first-run setup dialog, opens the chosen library folder,
  /// and writes settings.json. Returns false if the folder could not be opened.
  Future<bool> completeSetup({
    required String libraryPath,
    required AppLanguage? language,
    required String levelFolderTemplate,
    required bool fillChartMetadata,
  }) async {
    try {
      await library.open(libraryPath);
    } on FileSystemException catch (e) {
      reportError(l10n.couldNotOpenFolder(e.message));
      return false;
    }

    languageChoice = language;
    appLanguage = language ?? AppLanguage.system;

    final normalizedTemplate =
        levelFolderTemplate.trim().isEmpty || levelFolderTemplate == LevelFolderTemplate.defaultTemplate
        ? null
        : levelFolderTemplate;
    final settings = library.settings ?? AppSettings(libraryPath: library.library!.rootPath);
    settings
      ..libraryPath = library.library!.rootPath
      ..language = language
      ..levelFolderTemplate = normalizedTemplate
      ..fillChartMetadata = fillChartMetadata;
    library.settings = settings;

    await (_settingsSaving = _settingsSaving.then((_) async {
      try {
        await settings.save();
      } on FileSystemException catch (e) {
        reportError(l10n.couldNotSaveSettings(e.message));
      }
    }));

    needsSetup = false;
    notifyListeners();
    installs.refresh();
    levels.onLibraryChanged();
    if (library.recovery case final message?) reportError(message);
    return true;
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
      if (settings.isFirstRun) {
        needsSetup = true;
        notifyListeners();
      }
      _rememberView('packs', packs);
      _rememberView('clears', clears);
      _rememberView('leaderboard', leaderboard);
      _rememberView('creators', creators);
      _rememberView('library', library);
      final tags = _tryList(api.getTags());
      final curations = _tryList(api.getCurationTypes());
      // On first run, wait for the setup dialog before opening (and creating) the library folder.
      final List<Difficulty> difficultyList;
      if (needsSetup) {
        difficultyList = await api.getDifficulties();
      } else {
        // Wait for both together; awaiting them one by one would leave the second failure unhandled if the first throws.
        final ready = await Future.wait([library.open(settings.libraryPath), api.getDifficulties()]);
        difficultyList = ready[1] as List<Difficulty>;
      }
      final catalog = DifficultyCatalog(difficultyList);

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
    library.removeListener(levels.onLibraryChanged);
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
