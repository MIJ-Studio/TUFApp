import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'app_window.dart';
import 'json.dart';
import 'l10n.dart';
import 'level_downloader.dart';
import 'tuf_api_client.dart';

/// A version of the app published on GitHub.
class AppRelease {
  const AppRelease({required this.version, required this.page, this.notes = '', this.installer});

  /// Without the "v" of the tag.
  final String version;

  /// The release's web page.
  final String page;

  /// What changed, as plain text.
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
      notes: plainNotes(asStringOrNull(json['body']) ?? ''),
      installer: asObjectList(json['assets']).map(AppInstaller.fromJson).nonNulls.firstOrNull,
    );
  }

  static final _tag = RegExp(r'^v?(\d+\.\d+\.\d+)$');

  bool isNewerThan(String other) {
    final (mine, theirs) = (_numbers(version), _numbers(other));
    for (var i = 0; i < 3; i++) {
      if (mine[i] != theirs[i]) return mine[i] > theirs[i];
    }
    return false;
  }

  static List<int> _numbers(String version) => [for (final part in version.split('.')) int.parse(part)];

  /// Release notes are Markdown; this keeps their text and lists.
  static String plainNotes(String markdown) => markdown
      .replaceAll('\r', '')
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
      .replaceAll(RegExp(r'^\**Full Changelog\**:.*$', multiLine: true), '')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (match) => match[1]!)
      .replaceAll(RegExp(r'^#+ +', multiLine: true), '')
      .replaceAllMapped(RegExp(r'^( *)[-*] +', multiLine: true), (match) => '${match[1]}•  ')
      .replaceAll(RegExp(r'\*\*|`'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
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

  final TufApiClient _api;
  final Directory _folder;

  Future<String?> currentVersion() => AppWindow.version();

  /// Whether the setup program put the app here. It would install a copy next to one that was only unpacked.
  bool get isInstalled => File(p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe')).existsSync();

  /// The latest release, if it is newer than [current].
  Future<AppRelease?> findNewer(String current) async {
    await _deleteOld();
    final http.StreamedResponse response;
    try {
      response = await _api.openDownload('https://api.github.com/repos/$repository/releases/latest');
    } on TufApiException catch (e) {
      if (e.statusCode == 404) return null; // Nothing is released yet.
      rethrow;
    }
    final json = jsonDecode(await response.stream.bytesToString().timeout(TufApiClient.requestTimeout));
    final release = json is Map<String, Object?> ? AppRelease.fromJson(json) : null;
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
  Future<File> download(
    AppInstaller installer, {
    void Function(DownloadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    await _folder.create(recursive: true);
    final file = File(p.join(_folder.path, installer.name));
    await LevelDownloader(_api).download(installer.url, file.path, onProgress: onProgress, cancelToken: cancelToken);
    if ('${await sha256.bind(file.openRead()).first}' != installer.sha256) {
      await file.delete();
      throw TufApiException(l10n.appUpdateDamaged);
    }
    return file;
  }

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
        '/UPDATEWINDOW=$window',
      ]);
    } on ProcessException catch (e) {
      // For example blocked by Windows, because it isn't signed. Dart adds where in its own source this happened.
      throw TufApiException(e.message.replaceFirst(RegExp(r'\s*\(at [^)]*\)\s*$'), ''));
    }
    await setup.exitCode;
  }
}
