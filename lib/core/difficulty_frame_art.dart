import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tuf_api_client.dart';

/// One frame image and how it sits around a difficulty icon.
class FrameArt {
  const FrameArt({required this.url, this.scale = 1, this.x = 0, this.y = 0});

  factory FrameArt.fromJson(Map<String, dynamic> json) => FrameArt(
    url: json['url'] as String,
    scale: (json['scale'] as num?)?.toDouble() ?? 1,
    x: (json['x'] as num?)?.toDouble() ?? 0,
    y: (json['y'] as num?)?.toDouble() ?? 0,
  );

  final String url;

  /// Frame size relative to the difficulty icon.
  final double scale;

  /// Nudge in pixels on a 32 px icon, as the website writes them.
  final double x;
  final double y;

  Map<String, Object> toJson() => {'url': url, 'scale': scale, 'x': x, 'y': y};
}

/// The difficulty frame images of the TUF website, found on tuforums.com instead of shipped with the app.
///
/// The website builds them into its scripts under names that change with every release
/// (/assets/g-pp.D1eQZiFE.png), so they are looked up from the page: index.html → the main script → the
/// difficulty panel's script, which lists every frame ("p-wf", "g-pp", ..., keyed by band and kind) with its size.
/// What was found is kept on disk; the images themselves go through the image cache.
class DifficultyFrameArt {
  DifficultyFrameArt._({http.Client? client, this._directory, Uri? site})
    : _client = client ?? http.Client(),
      _site = site ?? Uri.parse('https://tuforums.com/');

  static DifficultyFrameArt instance = DifficultyFrameArt._();

  @visibleForTesting
  factory DifficultyFrameArt.forTesting({required http.Client client, required Directory directory, Uri? site}) =>
      DifficultyFrameArt._(client: client, directory: directory, site: site);

  /// A saved lookup older than this is checked again (in the background, the saved one is used meanwhile).
  static const _maxAge = Duration(days: 7);
  static Map<String, String> get _headers => {'User-Agent': TufApiClient.userAgent};

  final http.Client _client;
  final Directory? _directory;
  final Uri _site;

  Future<Map<String, FrameArt>>? _frames;
  bool _refreshed = false;

  /// Frames by key ("u-wfpp"). Empty when the website can't be reached or no longer lists them.
  Future<Map<String, FrameArt>> frames() => _frames ??= _load();

  /// Looks the frames up again, once per session, after a saved image address stopped working (a new release).
  void refresh() {
    if (_refreshed) return;
    _refreshed = true;
    _frames = _discoverAndSave();
  }

  Future<Map<String, FrameArt>> _load() async {
    final saved = await _readSaved();
    if (saved == null) return _discoverAndSave();
    if (DateTime.now().difference(saved.checkedAt) > _maxAge && !_refreshed) {
      _refreshed = true;
      // Keep showing the saved frames; the next lookup replaces them once it succeeds.
      unawaited(_discoverAndSave().then((found) => _frames = Future.value(found.isEmpty ? saved.frames : found)));
    }
    return saved.frames;
  }

  Future<Map<String, FrameArt>> _discoverAndSave() async {
    try {
      final html = await _text(_site);
      final main = mainScriptOf(html);
      if (main == null) return const {};
      final panel = panelScriptOf(await _text(_site.resolve(main)));
      if (panel == null) return const {};
      final frames = framesOf(await _text(_site.resolve(panel)), _site);
      if (frames.isNotEmpty) await _save(frames);
      return frames;
    } on Exception {
      return const {};
    }
  }

  Future<String> _text(Uri uri) async {
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) throw HttpException('${response.statusCode}', uri: uri);
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  /// "/assets/index.DYZybs3T.js" from the page.
  @visibleForTesting
  static String? mainScriptOf(String html) => RegExp(r'/assets/index\.[A-Za-z0-9_-]+\.js').firstMatch(html)?.group(0);

  /// "assets/ProfileHeaderIconPanelPortal.CZ0eeDLB.js" from the main script.
  @visibleForTesting
  static String? panelScriptOf(String script) =>
      RegExp(r'assets/ProfileHeaderIconPanelPortal\.[A-Za-z0-9_-]+\.js').firstMatch(script)?.group(0);

  /// Every frame listed in the panel's script: `const V="/assets/p-wf.DoCV1bK4.png"` names the images, and
  /// `"p-wf":{source:V,options:{scale:2,y:3}}` places them.
  @visibleForTesting
  static Map<String, FrameArt> framesOf(String script, Uri site) {
    final images = {
      for (final match in RegExp(
        r'([A-Za-z_$][\w$]*)="(/assets/[pgu]-(?:wf|pp|wfpp)\.[A-Za-z0-9_-]+\.png)"',
      ).allMatches(script))
        match.group(1)!: match.group(2)!,
    };
    final frames = <String, FrameArt>{};
    final entries = RegExp(r'"([pgu]-(?:wf|pp|wfpp))":\{source:([A-Za-z_$][\w$]*),options:\{([^}]*)\}\}');
    for (final match in entries.allMatches(script)) {
      final image = images[match.group(2)!];
      if (image == null) continue;
      double option(String name) =>
          double.tryParse(RegExp('(?:^|,)$name:(-?[0-9.]+)').firstMatch(match.group(3)!)?.group(1) ?? '') ??
          (name == 'scale' ? 1 : 0);
      frames[match.group(1)!] = FrameArt(
        url: site.resolve(image).toString(),
        scale: option('scale'),
        x: option('x'),
        y: option('y'),
      );
    }
    return frames;
  }

  Future<File> _file() async {
    final directory = _directory ?? await _defaultDirectory();
    return File(p.join(directory.path, 'difficulty-frames.json'));
  }

  static Future<Directory> _defaultDirectory() async {
    final appData = Platform.environment['APPDATA'];
    final base = Platform.isWindows && appData != null
        ? p.join(appData, 'TUFApp')
        : (await getApplicationSupportDirectory()).path;
    return Directory(base).create(recursive: true);
  }

  Future<({DateTime checkedAt, Map<String, FrameArt> frames})?> _readSaved() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, dynamic> || json['frames'] is! Map<String, dynamic>) return null;
      final frames = {
        for (final entry in (json['frames'] as Map<String, dynamic>).entries)
          if (entry.value is Map<String, dynamic>) entry.key: FrameArt.fromJson(entry.value as Map<String, dynamic>),
      };
      final checkedAt = DateTime.tryParse(json['checkedAt'] as String? ?? '');
      if (frames.isEmpty || checkedAt == null) return null;
      return (checkedAt: checkedAt, frames: frames);
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> _save(Map<String, FrameArt> frames) async {
    try {
      await (await _file()).writeAsString(
        jsonEncode({
          'checkedAt': DateTime.now().toIso8601String(),
          'frames': {for (final entry in frames.entries) entry.key: entry.value.toJson()},
        }),
      );
    } on FileSystemException {
      // Looking them up again next time is fine.
    }
  }
}
