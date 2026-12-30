import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'chart_metadata.dart';
import 'folder_template.dart';
import 'l10n.dart';
import 'level_downloader.dart';
import 'level_library.dart';
import 'level_sizes.dart';
import 'models/level.dart';
import 'models/search_models.dart';
import 'tuf_api_client.dart';

enum InstallStage { fetchingInfo, downloading, extracting, completed }

class InstallProgress {
  const InstallProgress(this.levelId, this.stage, [this.download]);

  final int levelId;
  final InstallStage stage;
  final DownloadProgress? download;
}

/// A level that can't be downloaded from the TUF CDN (external link, Workshop only, etc.).
class LevelNotDownloadableException implements Exception {
  const LevelNotDownloadableException(this.level);

  final Level level;

  /// A link to suggest instead.
  String? get alternativeLink => [level.dlLink, level.workshopLink, level.legacyDllink].whereType<String>().firstOrNull;

  @override
  String toString() => l10n.levelHasNoTUF(level.id);
}

class LevelUpdateInfo {
  const LevelUpdateInfo(this.installed, this.remote);

  final InstalledLevel installed;
  final Level remote;
}

/// Result of [LevelManager.checkUpdates].
class LevelUpdateCheck {
  const LevelUpdateCheck({
    required this.updates,
    required this.total,
    this.unchecked = 0,
    this.metadataUpdated = 0,
    this.error,
  });

  final List<LevelUpdateInfo> updates;
  final int total;

  /// Levels that couldn't be checked, and why.
  final int unchecked;

  /// Installed levels whose stored metadata (difficulty, song, artist, creator) was refreshed from the server.
  final int metadataUpdated;
  final String? error;
}

/// Entry point for downloading, updating and deleting levels.
class LevelManager {
  /// [settings] gives the current settings (folder name template, filling in level info); read on every download.
  LevelManager(this._api, this.library, {AppSettings? Function()? settings, this.metadataCache})
    : _downloader = LevelDownloader(_api),
      _settings = settings ?? _noSettings;

  static const _updateCheckConcurrency = 3;

  /// Longest name of one folder. Long paths break the game, so names are kept short.
  static const maxFolderNameLength = 80;

  final TufApiClient _api;
  final LevelLibrary library;
  final LevelDownloader _downloader;
  final AppSettings? Function() _settings;
  final LevelSizes? metadataCache;
  int _tempCounter = 0;
  Future<void> _commitChain = Future.value();

  static AppSettings? _noSettings() => null;

  String _nextToken() => '${DateTime.now().microsecondsSinceEpoch}-${++_tempCounter}';

  /// Serializes folder reservation + rename + index update so concurrent installs with identical names never collide.
  Future<T> _withCommitLock<T>(Future<T> Function() action) {
    final next = _commitChain.catchError((Object _) {}).then((_) => action());
    _commitChain = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// Downloads a level into the library, replacing the existing version if present.
  Future<InstalledLevel> install(
    Level level, {
    void Function(InstallProgress progress)? onProgress,
    CancelToken? cancelToken,
    String? parentFolder,
  }) async {
    final dlLink = level.dlLink;
    if (dlLink == null || !LevelDownloader.isTufCdnLink(dlLink)) throw LevelNotDownloadableException(level);
    cancelToken?.throwIfCancelled();

    onProgress?.call(InstallProgress(level.id, InstallStage.fetchingInfo));
    final settings = _settings();
    final template = settings?.levelFolderTemplate ?? LevelFolderTemplate.defaultTemplate;
    final fillChart = settings?.fillChartMetadata ?? false;
    final (metadata, detailed) = await _raceCancel(
      (_tryGetCdnMetadata(level), _withCredits(level, template, fillChart)).wait,
      cancelToken,
    );
    level = detailed;
    cancelToken?.throwIfCancelled();

    await Directory(library.tempPath).create(recursive: true);
    final token = _nextToken();
    final zipPath = p.join(library.tempPath, '${level.id}-$token.zip');
    final stagingDir = p.join(library.tempPath, '${level.id}-$token');

    try {
      await _downloader.download(
        dlLink,
        zipPath,
        onProgress: (d) => onProgress?.call(InstallProgress(level.id, InstallStage.downloading, d)),
        cancelToken: cancelToken,
      );
      cancelToken?.throwIfCancelled();

      onProgress?.call(InstallProgress(level.id, InstallStage.extracting));
      final extracted = await _extractInBackground(zipPath, stagingDir);
      await _tryDeleteFile(zipPath);
      cancelToken?.throwIfCancelled();

      final mainChartPath = _pickMainChart(extracted.charts, metadata);
      var size = extracted.sizeBytes;
      if (fillChart && mainChartPath != null) {
        final chartFile = File(p.join(stagingDir, mainChartPath));
        final before = await chartFile.length();
        await _tryFillChart(chartFile.path, level);
        size += await chartFile.length() - before;
      }
      cancelToken?.throwIfCancelled();

      final installed = await _withCommitLock(() async {
        cancelToken?.throwIfCancelled();
        // A level already in the library stays where the user moved it; a new one goes under [parentFolder].
        // A recorded location that isn't a folder inside the library (like the
        // root) is not used, since it would be replaced wholesale.
        final existing = library.get(level.id);
        final folderParts = [
          if (parentFolder != null && parentFolder.isNotEmpty) parentFolder,
          folderNameFor(level, template),
        ];
        final folderName = existing != null && library.safeFolderPathOf(existing) != null
            ? existing.folderName
            : await library.freeFolderName(folderParts.join('/'), level.id);
        final finalDir = p.join(library.rootPath, folderName);
        await Directory(p.dirname(finalDir)).create(recursive: true);
        await _replaceDirectory(stagingDir, finalDir, '${level.id}-$token');

        final record = InstalledLevel(
          levelId: level.id,
          song: level.song,
          artist: level.artist,
          creator: level.creatorDisplay ?? existing?.creator,
          difficulty: level.difficulty?.name ?? existing?.difficulty,
          fileId: level.fileId ?? '',
          folderName: folderName,
          mainChartPath: mainChartPath,
          sizeBytes: size,
          installedAt: DateTime.now(),
        );
        await library.set(record);
        return record;
      });
      onProgress?.call(InstallProgress(level.id, InstallStage.completed));
      return installed;
    } finally {
      await _tryDeleteFile(zipPath);
      await _tryDeleteDirectory(stagingDir);
    }
  }

  /// Removes the level from the index and deletes its folder.
  Future<bool> uninstall(int levelId) async {
    final installed = library.get(levelId);
    if (installed == null) return false;

    // If the folder name is empty or points outside the library, only remove the entry (never delete the root).
    final path = library.safeFolderPathOf(installed);
    if (path != null) {
      final folder = Directory(path);
      if (await folder.exists()) await folder.delete(recursive: true);
    }
    return library.remove(levelId);
  }

  /// Finds downloaded levels whose file changed on the server (different fileId).
  ///
  /// Levels are asked for in batches, so a library of hundreds takes a few requests. Levels deleted from TUF have no
  /// update; levels in a failed batch are counted in [LevelUpdateCheck.unchecked].
  Future<LevelUpdateCheck> checkUpdates({
    void Function(int done, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final installed = {for (final item in library.getAll()) item.levelId: item};
    final batches = Queue.of(TufApiClient.idBatches(installed.keys.toList()));
    final updates = <LevelUpdateInfo>[];
    final refreshedMetadata = <int, Level>{};
    var done = 0;
    var unchecked = 0;
    String? error;

    Future<void> work() async {
      while (batches.isNotEmpty) {
        if (cancelToken?.isCancelled ?? false) return;
        final batch = batches.removeFirst();
        try {
          for (final remote in await _raceCancel(_api.getLevelsByIds(batch), cancelToken)) {
            final item = installed[remote.id];
            if (item == null || remote.isDeleted) continue;
            if (_metadataChanged(item, remote)) refreshedMetadata[remote.id] = remote;
            final remoteFileId = remote.fileId;
            if (remoteFileId == null) continue;
            if (remote.dlLink != null && !LevelDownloader.isTufCdnLink(remote.dlLink)) continue;
            if (remoteFileId.toLowerCase() != item.fileId.toLowerCase()) updates.add(LevelUpdateInfo(item, remote));
          }
        } on OperationCancelledException {
          return;
        } on TufApiException catch (e) {
          unchecked += batch.length;
          error = e.message;
        }
        done += batch.length;
        onProgress?.call(done, installed.length);
      }
    }

    onProgress?.call(0, installed.length);
    await Future.wait([for (var i = 0; i < _updateCheckConcurrency; i++) work()]);
    cancelToken?.throwIfCancelled();

    var metadataUpdated = 0;
    if (refreshedMetadata.isNotEmpty) {
      metadataUpdated = await _withCommitLock(() async {
        final toSave = <InstalledLevel>[];
        for (final MapEntry(key: id, value: remote) in refreshedMetadata.entries) {
          final current = library.get(id);
          if (current == null || !_metadataChanged(current, remote)) continue;
          toSave.add(_applyMetadata(current, remote));
        }
        return library.setAll(toSave);
      });
    }

    updates.sort((a, b) => a.installed.song.toLowerCase().compareTo(b.installed.song.toLowerCase()));
    return LevelUpdateCheck(
      updates: updates,
      total: installed.length,
      unchecked: unchecked,
      metadataUpdated: metadataUpdated,
      error: error,
    );
  }

  static bool _metadataChanged(InstalledLevel item, Level remote) {
    final song = remote.song.isNotEmpty ? remote.song : item.song;
    final artist = remote.artist.isNotEmpty ? remote.artist : item.artist;
    final creator = remote.creatorDisplay ?? item.creator;
    final difficulty = remote.difficulty?.name ?? item.difficulty;
    return song != item.song || artist != item.artist || creator != item.creator || difficulty != item.difficulty;
  }

  static InstalledLevel _applyMetadata(InstalledLevel item, Level remote) => item.copyWith(
    song: remote.song.isNotEmpty ? remote.song : item.song,
    artist: remote.artist.isNotEmpty ? remote.artist : item.artist,
    creator: remote.creatorDisplay ?? item.creator,
    difficulty: remote.difficulty?.name ?? item.difficulty,
  );

  /// Extracts the zip in a separate isolate.
  /// A closure captures its whole enclosing scope, so creating it inside [install] would try to send
  /// onProgress (and with it the widget tree) to the isolate and fail. It is created in a scope holding only two paths.
  static Future<ExtractedArchive> _extractInBackground(String zipPath, String destinationDir) async {
    try {
      return await Isolate.run(() => LevelArchive.extractWithCharts(zipPath, destinationDir));
    } on ZipInvalidPathException catch (e) {
      throw FormatException(l10n.zipInvalidPath(e.entryName));
    }
  }

  Future<CdnLevelMetadata?> _tryGetCdnMetadata(Level level) async {
    if (metadataCache case final cache?) return cache.resolveMetadata(level);
    try {
      return await _api.getLevelCdnMetadata(level.id);
    } on TufApiException {
      // Metadata is only used to find the main chart; installing works without it.
      return null;
    }
  }

  /// Search results and pack contents may lack the credit list, which the creator values and the level file's
  /// author need. Fetches the full level only when something uses them; on failure the level is used as is.
  Future<Level> _withCredits(Level level, String template, bool fillChart) async {
    if (level.credits.isNotEmpty || level.team != null) return level;
    final usesCredits =
        fillChart ||
        [
          FolderTag.creator,
          FolderTag.charter,
          FolderTag.vfxer,
          FolderTag.team,
        ].any((tag) => template.toLowerCase().contains(tag.token));
    if (!usesCredits) return level;
    try {
      final full = await _api.getLevel(level.id);
      // Keep what the caller filled in (a pack fills in the difficulty from the catalog).
      return full.difficulty == null && level.difficulty != null ? full.copyWith(difficulty: level.difficulty) : full;
    } on TufApiException {
      return level;
    }
  }

  /// A level that can't be edited (read-only, locked by the game, not UTF-8) is kept as downloaded.
  static Future<void> _tryFillChart(String path, Level level) async {
    try {
      await ChartMetadata.fill(path, ChartMetadata.infoOf(level));
    } on FileSystemException {
      // Filling in the info is a convenience; the download itself succeeded.
    }
  }

  /// The folder for [level] from a [template] like "{artist} - {song} [{id}]" ('/'-separated when it makes
  /// subfolders). The default is "#{id} {song}", e.g. "#5947 4'33''".
  /// Characters not allowed in Windows folder names become '_'.
  @visibleForTesting
  static String folderNameFor(Level level, [String template = LevelFolderTemplate.defaultTemplate]) =>
      LevelFolderTemplate.format(template, level);

  /// Makes any name (level, pack, folder in a pack) usable as a Windows folder name.
  /// '+' is allowed on Windows, but the game can't load levels whose path contains it, so it is replaced too.
  static String safeFolderName(String name) {
    var safe = name.replaceAll(RegExp(r'[<>:"/\\|?*+\x00-\x1F]'), '_').trim();
    if (safe.length > maxFolderNameLength) safe = safe.substring(0, maxFolderNameLength);
    // Windows doesn't allow trailing dots or spaces.
    safe = safe.replaceAll(RegExp(r'[. ]+$'), '');
    return safe.isEmpty ? '_' : safe;
  }

  /// Moves [source] to [target]. The existing folder is backed up, deleted on success and restored on failure.
  Future<void> _replaceDirectory(String source, String target, String backupSuffix) async {
    if (!await Directory(target).exists()) {
      await _renameWithRetry(Directory(source), target);
      return;
    }

    final backup = p.join(library.tempPath, 'backup-$backupSuffix');
    await _renameWithRetry(Directory(target), backup);
    try {
      await _renameWithRetry(Directory(source), target);
    } catch (_) {
      try {
        await _renameWithRetry(Directory(backup), target);
      } on FileSystemException {
        // Don't mask the original failure; backup stays under tempPath for recovery.
      }
      rethrow;
    }
    await _tryDeleteDirectory(backup);
  }

  /// Retries directory renames briefly on Windows, where antivirus scanners can hold a newly extracted folder.
  static Future<void> _renameWithRetry(Directory directory, String newPath) async {
    const delays = [Duration(milliseconds: 50), Duration(milliseconds: 150), Duration(milliseconds: 300)];
    for (var attempt = 0; ; attempt++) {
      try {
        await directory.rename(newPath);
        return;
      } on FileSystemException {
        if (!Platform.isWindows || attempt >= delays.length) rethrow;
        await Future<void>.delayed(delays[attempt]);
      }
    }
  }

  static Future<T> _raceCancel<T>(Future<T> future, CancelToken? cancelToken) {
    if (cancelToken == null) return future;
    unawaited(future.then((_) {}, onError: (Object _) {}));
    return Future.any([future, cancelToken.whenCancelled.then<T>((_) => throw const OperationCancelledException())]);
  }

  /// Relative path of the main .adofai. Prefers the CDN metadata, otherwise the largest .adofai file.
  static String? _pickMainChart(List<({String relative, int size})> charts, CdnLevelMetadata? metadata) {
    if (charts.isEmpty) return null;

    // The top-level folder may have been flattened during extraction, so compare by suffix.
    final target = metadata?.targetLevelRelativePath?.replaceAll('\\', '/').toLowerCase();
    if (target != null && target.isNotEmpty) {
      final matches = charts.where((c) {
        final relative = c.relative.toLowerCase();
        return target == relative || target.endsWith('/$relative');
      }).toList()..sort((a, b) => b.relative.length.compareTo(a.relative.length));
      if (matches.isNotEmpty) return matches.first.relative;
    }

    final bySize = [...charts]..sort((a, b) => b.size.compareTo(a.size));
    return bySize.first.relative;
  }

  static Future<void> _tryDeleteFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Ignore cleanup failures.
    }
  }

  static Future<void> _tryDeleteDirectory(String path) async {
    try {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Ignore cleanup failures.
    }
  }
}

/// App color theme preference. Default is [dark] so existing installs keep their look.
enum AppThemeMode {
  system,
  dark,
  light;

  static AppThemeMode? fromName(Object? value) => switch (value) {
    'system' => AppThemeMode.system,
    'dark' => AppThemeMode.dark,
    'light' => AppThemeMode.light,
    _ => null,
  };
}

/// Settings stored in %AppData%\TUFApp\settings.json, shared with the C# version.
class AppSettings {
  AppSettings({
    required this.libraryPath,
    this.language,
    this.themeMode,
    this.zoom,
    this.levelFolderTemplate,
    this.fillChartMetadata = false,
    Map<String, Map<String, Object?>>? views,
  }) : views = views ?? {};

  String libraryPath;

  /// The chosen UI language. null follows the system language.
  AppLanguage? language;

  /// The chosen UI theme. null means [AppThemeMode.dark].
  AppThemeMode? themeMode;

  /// UI zoom factor. null means 100%.
  double? zoom;

  /// How new downloads are named (see [LevelFolderTemplate]). null means [LevelFolderTemplate.defaultTemplate].
  String? levelFolderTemplate;

  /// Whether downloads get the song, artist and author from TUF written into the level file ([ChartMetadata]).
  bool fillChartMetadata;

  /// How each page was left, by page (see RemembersView).
  final Map<String, Map<String, Object?>> views;

  /// Where tests keep the settings file, so they never touch the real one.
  @visibleForTesting
  static String? directoryForTesting;

  static Future<String> _settingsDirectory() async {
    if (directoryForTesting case final directory?) return directory;
    final appData = Platform.environment['APPDATA'];
    if (Platform.isWindows && appData != null) return p.join(appData, 'TUFApp');
    return (await getApplicationSupportDirectory()).path;
  }

  static Future<String> defaultLibraryPath() async =>
      p.join((await getApplicationDocumentsDirectory()).path, 'TUFApp', 'Levels');

  static Future<AppSettings> load() async {
    final file = File(p.join(await _settingsDirectory(), 'settings.json'));
    String? path;
    AppLanguage? language;
    AppThemeMode? themeMode;
    double? zoom;
    String? template;
    var fillChart = false;
    final views = <String, Map<String, Object?>>{};
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map<String, dynamic>) {
          if (json['libraryPath'] case final String value when value.trim().isNotEmpty) path = value;
          language = AppLanguage.fromCode(json['language']);
          themeMode = AppThemeMode.fromName(json['theme']);
          if (json['zoom'] case final num value when value > 0) zoom = value.toDouble();
          if (json['levelFolderTemplate'] case final String value when value.trim().isNotEmpty) template = value;
          fillChart = json['fillChartMetadata'] == true;
          if (json['views'] case final Map<String, dynamic> saved) {
            for (final MapEntry(:key, :value) in saved.entries) {
              if (value is Map<String, dynamic>) views[key] = value;
            }
          }
        }
      }
    } on FormatException {
      // Start with defaults if the settings file is broken.
    }
    return AppSettings(
      libraryPath: path ?? await defaultLibraryPath(),
      language: language,
      themeMode: themeMode,
      zoom: zoom,
      levelFolderTemplate: template,
      fillChartMetadata: fillChart,
      views: views,
    );
  }

  /// Saves run one after another, because they all go through the same temporary file.
  static Future<void> _saving = Future.value();

  Future<void> save() => _saving = _saving.then((_) => _write(), onError: (_) => _write());

  /// Only values that differ from the default are written, so the file stays readable by the C# version.
  Future<void> _write() async {
    final dir = Directory(await _settingsDirectory());
    await dir.create(recursive: true);
    // Written next to the old file and swapped in, so closing the app midway can't leave half a file.
    final file = File(p.join(dir.path, 'settings.json.tmp'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'libraryPath': libraryPath,
        'language': ?language?.code,
        'theme': ?themeMode?.name,
        'zoom': ?zoom,
        'levelFolderTemplate': ?levelFolderTemplate,
        if (fillChartMetadata) 'fillChartMetadata': true,
        if (views.isNotEmpty) 'views': views,
      }),
      flush: true,
    );
    await file.rename(p.join(dir.path, 'settings.json'));
  }
}
