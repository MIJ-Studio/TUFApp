import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'app_window.dart';
import 'json.dart';
import 'l10n.dart';
import 'level_downloader.dart';
import 'tuf_api_client.dart';

enum NoteKind { heading, item, text }

/// A line of release notes, without its Markdown.
typedef NoteLine = ({NoteKind kind, String text});

/// A version of the app published on GitHub.
class AppRelease {
  const AppRelease({required this.version, required this.page, this.notes = '', this.installer});

  /// Without the "v" of the tag.
  final String version;

  /// The release's web page.
  final String page;

  /// What changed, in Markdown. See [notesIn].
  final String notes;

  /// null if the release has none that can be checked after downloading.
  final AppInstaller? installer;

  static AppRelease? fromJson(Map<String, Object?> json) {
    final version = _tag.firstMatch(asStringOrNull(json['tag_name']) ?? '')?[1];
    final page = asStringOrNull(json['html_url']);
    if (version == null || page == null) return null;
    return AppRelease(
      version: version,
      page: page,
      notes: asStringOrNull(json['body']) ?? '',
      installer: asObjectList(json['assets']).map(AppInstaller.fromJson).nonNulls.firstOrNull,
    );
  }

  static final _tag = RegExp(r'^v?(\d+\.\d+\.\d+)$');

  bool isNewerThan(String other) {
    final mine = _numbers(version);
    final theirs = _numbers(other);
    if (mine == null || theirs == null) return false;
    for (var i = 0; i < 3; i++) {
      if (mine[i] != theirs[i]) return mine[i] > theirs[i];
    }
    return false;
  }

  static List<int>? _numbers(String version) {
    final core = version.trim().split(RegExp(r'[-+]')).first;
    final match = _tag.firstMatch(core);
    if (match == null) return null;
    return [for (final part in match[1]!.split('.')) int.parse(part)];
  }

  /// The notes in one language.
  ///
  /// Releases repeat their notes in Korean and English, with a line (---) in between. Without a part in the language
  /// this is the first one.
  List<NoteLine> notesIn(AppLanguage language) {
    final parts = notes.replaceAll('\r', '').split(_line).map(_plain).where((part) => part.isNotEmpty).toList();
    final isKorean = language == AppLanguage.ko;
    final part = parts.where((part) => _hangul.hasMatch(part) == isKorean).firstOrNull ?? parts.firstOrNull ?? '';
    return [
      for (final line in part.split('\n'))
        if (line.trim() case final text when text.isNotEmpty)
          if (_heading.firstMatch(text) case final match?)
            (kind: NoteKind.heading, text: match[1]!)
          else if (_item.firstMatch(text) case final match?)
            (kind: NoteKind.item, text: match[1]!)
          else
            (kind: NoteKind.text, text: text),
    ];
  }

  static final _line = RegExp(r'^-{3,} *$', multiLine: true);
  static final _hangul = RegExp('[가-힣]');
  static final _heading = RegExp(r'^#+ +(.+)$');
  static final _item = RegExp(r'^[-*] +(.+)$');

  /// How to install the setup program by hand, which the app does itself.
  static final _installing = RegExp(r'^\*\*(?:설치|Install):?\*\*.*(?:\n.+)*', multiLine: true);

  /// Keeps the text, headings and lists of Markdown.
  static String _plain(String markdown) => markdown
      .replaceAll(_installing, '')
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
      .replaceAll(RegExp(r'^\**Full Changelog\**:.*$', multiLine: true), '')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (match) => match[1]!)
      .replaceAll(RegExp(r'\*\*|`'), '')
      .trim();
}

/// The setup program of a release.
class AppInstaller {
  const AppInstaller({required this.url, required this.name, required this.sha256, required this.bytes});

  final String url;
  final String name;

  /// What GitHub computed when the file was uploaded, in lowercase hex.
  final String sha256;
  final int bytes;

  static AppInstaller? fromJson(Map<String, Object?> json) {
    final name = asStringOrNull(json['name']) ?? '';
    final url = asStringOrNull(json['browser_download_url']) ?? '';
    final digest = _digest.firstMatch(asStringOrNull(json['digest']) ?? '')?[1];
    if (!_name.hasMatch(name) || !url.startsWith(_downloads) || digest == null) return null;
    return AppInstaller(url: url, name: name, sha256: digest, bytes: asInt(json['size']));
  }

  static final _name = RegExp(r'^TUFApp-Setup-[\d.]+\.exe$');
  static final _digest = RegExp(r'^sha256:([0-9a-f]{64})$');
  static const _downloads = 'https://github.com/${AppUpdater.repository}/releases/download/';
}

/// Finds, downloads and installs new versions of the app.
class AppUpdater {
  AppUpdater(this._api, {Directory? folder})
    : _folder = folder ?? Directory(p.join(Directory.systemTemp.path, 'tufapp-update'));

  static const repository = 'MIJ-Studio/TUFApp';
  static const _latestReleaseUrl = 'https://api.github.com/repos/$repository/releases/latest';

  final TufApiClient _api;
  final Directory _folder;
  String? _lastEtag;
  AppRelease? _lastRelease;

  Future<String?> currentVersion() => AppWindow.version();

  /// Whether the setup program put the app here. It would install a copy next to one that was only unpacked.
  late final bool isInstalled = File(p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe')).existsSync();

  /// The latest release, if it is newer than [current].
  Future<AppRelease?> findNewer(String current) async {
    await _deleteOld();
    final http.StreamedResponse response;
    try {
      response = await _api.openDownload(
        _latestReleaseUrl,
        headers: {'Accept': 'application/vnd.github+json', 'If-None-Match': ?_lastEtag},
      );
    } on TufApiException catch (e) {
      if (e.statusCode == 404) return null; // Nothing is released yet.
      rethrow;
    }

    if (response.statusCode == 304) {
      await response.stream.drain<void>();
      final cached = _lastRelease;
      return cached != null && cached.isNewerThan(current) ? cached : null;
    }

    final Object? json;
    try {
      final body = await response.stream.bytesToString().timeout(TufApiClient.requestTimeout);
      json = jsonDecode(body);
    } on TimeoutException {
      throw TufApiException(l10n.serverNotResponding(_latestReleaseUrl));
    } on FormatException {
      throw TufApiException(l10n.couldNotReadTheResponse(_latestReleaseUrl));
    } on http.ClientException catch (e) {
      throw TufApiException(l10n.downloadRequestFailed(_latestReleaseUrl, e.message));
    } on IOException catch (e) {
      throw TufApiException(l10n.downloadRequestFailed(_latestReleaseUrl, e));
    }

    final release = json is Map<String, Object?> ? AppRelease.fromJson(json) : null;
    _lastEtag = response.headers['etag'];
    _lastRelease = release;
    return release != null && release.isNewerThan(current) ? release : null;
  }

  /// The installer of the last update.
  Future<void> _deleteOld() async {
    try {
      if (await _folder.exists()) await _folder.delete(recursive: true);
    } on FileSystemException {
      // Still finishing; next time.
    }
  }

  /// Downloads the setup program and makes sure that it arrived as it was uploaded.
  /// Reuses an already-downloaded file in [_folder] if its SHA-256 already matches.
  Future<File> download(
    AppInstaller installer, {
    void Function(DownloadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    await _folder.create(recursive: true);
    final file = File(p.join(_folder.path, installer.name));

    if (await file.exists() && await _verifySha256(file.path, installer.sha256, cancelToken)) {
      onProgress?.call(DownloadProgress(installer.bytes, installer.bytes > 0 ? installer.bytes : null));
      return file;
    }

    await LevelDownloader(_api).download(installer.url, file.path, onProgress: onProgress, cancelToken: cancelToken);
    cancelToken?.throwIfCancelled();
    if (!await _verifySha256(file.path, installer.sha256, cancelToken)) {
      try {
        await file.delete();
      } on FileSystemException {
        // Ignore cleanup failures.
      }
      throw TufApiException(l10n.appUpdateDamaged);
    }
    return file;
  }

  static Future<bool> _verifySha256(String path, String expected, CancelToken? cancelToken) async {
    final future = Isolate.run(() => _sha256OfFile(path));
    if (cancelToken == null) return await future == expected;
    unawaited(future.then((_) {}, onError: (Object _) {}));
    final actual = await Future.any([
      future,
      cancelToken.whenCancelled.then<String>((_) => throw const OperationCancelledException()),
    ]);
    cancelToken.throwIfCancelled();
    return actual == expected;
  }

  static Future<String> _sha256OfFile(String path) async => '${await sha256.bind(File(path).openRead()).first}';

  /// Starts the setup program, which closes the app, replaces it and starts it again (installer/tufapp.iss).
  /// Only returns if it didn't get that far, for example because the user didn't allow it to change this computer.
  Future<void> install(File installer) async {
    final window = await AppWindow.handle();
    final Process setup;
    try {
      setup = await Process.start(installer.path, [
        '/SILENT', // Only shows its progress.
        '/NOCANCEL',
        '/NORESTART',
        if (window != null && window != 0) '/UPDATEWINDOW=$window',
      ]);
    } on ProcessException catch (e) {
      // For example blocked by Windows, because it isn't signed. Dart adds where in its own source this happened.
      throw TufApiException(e.message.replaceFirst(RegExp(r'\s*\(at [^)]*\)\s*$'), ''));
    }
    unawaited(setup.stdout.drain<void>().catchError((Object _) {}));
    unawaited(setup.stderr.drain<void>().catchError((Object _) {}));
    await setup.exitCode;
  }
}
