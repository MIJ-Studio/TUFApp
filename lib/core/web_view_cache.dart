import 'dart:io';

import 'package:path/path.dart' as p;

import 'disk.dart';

/// Files the browser inside the app (videos, WebADOFAI) keeps to load pages faster. They can reach hundreds of MB.
///
/// Cookies and site data are in other folders of the same profile and are never touched, so logins stay.
class WebViewCache {
  WebViewCache({String? profilePath}) : _profile = profilePath ?? _defaultProfile();

  final String? _profile;

  static const _folders = [
    'Default/Cache',
    'Default/Code Cache',
    'Default/GPUCache',
    'Default/DawnGraphiteCache',
    'Default/DawnWebGPUCache',
    'GrShaderCache',
    'GraphiteDawnCache',
    'ShaderCache',
  ];

  /// Where webview_windows puts the profile when no other place is given.
  static String? _defaultProfile() {
    final appData = Platform.environment['LOCALAPPDATA'];
    if (!Platform.isWindows || appData == null) return null;
    final app = p.basenameWithoutExtension(Platform.resolvedExecutable);
    return p.join(appData, 'flutter_webview_windows', app, 'EBWebView');
  }

  /// Added to a folder's name while it is being deleted.
  static const _deleting = '.deleting';

  List<String> _paths(String profile) => [for (final folder in _folders) p.normalize(p.join(profile, folder))];

  Future<int> size() async {
    final profile = _profile;
    if (profile == null) return 0;
    return Disk.measure([
      for (final path in _paths(profile)) ...[path, '$path$_deleting'],
    ]);
  }

  /// Deletes the cache. Returns false when the browser is running and still uses it.
  Future<bool> clear() async {
    final profile = _profile;
    if (profile == null) return true;
    var free = true;
    for (final path in _paths(profile)) {
      final folder = Directory(path);
      final moved = Directory('$path$_deleting');
      try {
        if (await moved.exists()) await moved.delete(recursive: true);
        if (!await folder.exists()) continue;
        // A folder with open files can't be renamed, so a cache in use is left alone instead of being half deleted.
        await folder.rename(moved.path);
        await moved.delete(recursive: true);
      } on FileSystemException {
        free = false;
      }
    }
    return free;
  }
}
