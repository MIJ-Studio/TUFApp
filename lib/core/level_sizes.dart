import 'dart:async';

import 'models/level.dart';
import 'models/search_models.dart';
import 'tuf_api_client.dart';

/// Cached CDN metadata (zip size and main chart path) per level file.
/// List responses don't include them, so each level is asked once when its card appears or when it is downloaded,
/// with only a few requests at a time.
class LevelSizes {
  LevelSizes(this._api);

  static const _maxConcurrent = 4;
  static const _maxEntries = 2000;

  final TufApiClient _api;
  final _resolved = <String, CdnLevelMetadata?>{};
  final _pending = <String, Future<CdnLevelMetadata?>>{};
  final _queue = <Completer<void>>[];
  int _running = 0;

  static String _keyOf(Level level) => '${level.id}:${level.fileId ?? ''}';

  /// Whether metadata for [level] is already in the cache (even if the server had none).
  bool isResolved(Level level) => _resolved.containsKey(_keyOf(level));

  /// The cached CDN metadata if already known, otherwise null.
  CdnLevelMetadata? peekMetadata(Level level) => _resolved[_keyOf(level)];

  /// The size if already known, otherwise null.
  int? peek(Level level) => _resolved[_keyOf(level)]?.archiveBytes;

  Future<CdnLevelMetadata?> resolveMetadata(Level level) {
    final key = _keyOf(level);
    if (_resolved.containsKey(key)) return Future.value(_resolved[key]);
    return _pending.putIfAbsent(key, () => _fetch(level.id, key));
  }

  Future<int?> resolve(Level level) {
    final key = _keyOf(level);
    if (_resolved.containsKey(key)) return Future.value(_resolved[key]?.archiveBytes);
    return resolveMetadata(level).then((metadata) => metadata?.archiveBytes);
  }

  Future<CdnLevelMetadata?> _fetch(int levelId, String key) async {
    while (_running >= _maxConcurrent) {
      final turn = Completer<void>();
      _queue.add(turn);
      await turn.future;
    }
    _running++;
    try {
      final metadata = await _api.getLevelCdnMetadata(levelId);
      if (_resolved.length >= _maxEntries) _resolved.remove(_resolved.keys.first);
      _resolved[key] = metadata;
      return metadata;
    } on TufApiException {
      // Not cached; asked again when the card shows up next time.
      return null;
    } finally {
      _running--;
      _pending.remove(key);
      if (_queue.isNotEmpty) _queue.removeAt(0).complete();
    }
  }
}
