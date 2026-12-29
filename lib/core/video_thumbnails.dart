import 'dart:async';

import 'tuf_api_client.dart';
import 'video_links.dart';

/// Level video link → thumbnail URL, remembered while the app runs.
///
/// YouTube URLs are built from the video id (no request); other sites
/// (Bilibili, Douyin) are looked up through the TUF API.
/// With several links, the thumbnail of the first (main) video is used.
class VideoThumbnails {
  VideoThumbnails(this._api, {this.maxEntries = 2000});

  final TufApiClient _api;

  /// Maximum cached entries per map; oldest unused entries are evicted first.
  final int maxEntries;

  final _pending = <String, Future<String?>>{};
  final _resolved = <String, String?>{};

  /// Video links of levels that were looked up by id (null for levels without a video).
  final _levelLinks = <int, String?>{};
  final _pendingLevels = <int, Completer<String?>>{};
  final _queuedLevels = <int>[];

  static void _putLru<K, V>(Map<K, V> cache, K key, V value, int maxEntries) {
    cache.remove(key);
    cache[key] = value;
    while (cache.length > maxEntries) {
      cache.remove(cache.keys.first);
    }
  }

  /// The resolved URL, or null if not resolved yet (also null when there is no thumbnail).
  String? peek(String videoLink) => _resolved[videoLink];

  /// Whether the link was already looked up, so the page knows whether to wait.
  bool isResolved(String videoLink) => _resolved.containsKey(videoLink);

  Future<String?> resolve(String videoLink) {
    if (_resolved.containsKey(videoLink)) {
      final value = _resolved.remove(videoLink);
      _resolved[videoLink] = value;
      return Future.value(value);
    }
    return _pending.putIfAbsent(videoLink, () => _resolve(videoLink));
  }

  /// The video link of a level that was looked up before.
  String? peekLevelLink(int levelId) => _levelLinks[levelId];

  bool isLevelKnown(int levelId) => _levelLinks.containsKey(levelId);

  /// Thumbnail of a level whose video link isn't known (a player's pass list leaves it out).
  Future<String?> resolveLevel(int levelId) async {
    final link = isLevelKnown(levelId) ? peekLevelLink(levelId) : await _lookUpLevel(levelId);
    return link == null ? null : resolve(link);
  }

  /// Levels asked for in the same frame are looked up together.
  Future<String?> _lookUpLevel(int levelId) => _pendingLevels.putIfAbsent(levelId, () {
    if (_queuedLevels.isEmpty) scheduleMicrotask(_lookUpQueued);
    _queuedLevels.add(levelId);
    return Completer();
  }).future;

  Future<void> _lookUpQueued() async {
    final batches = TufApiClient.idBatches(_queuedLevels);
    _queuedLevels.clear();
    for (final ids in batches) {
      try {
        final found = {for (final level in await _api.getLevelsByIds(ids)) level.id: level.videoLink};
        for (final id in ids) {
          _putLru(_levelLinks, id, found[id], maxEntries);
        }
      } on TufApiException {
        // Not remembered, like in [_resolve].
      } finally {
        for (final id in ids) {
          _pendingLevels.remove(id)?.complete(_levelLinks[id]);
        }
      }
    }
  }

  Future<String?> _resolve(String videoLink) async {
    try {
      final primary = VideoLinks.primary(videoLink);
      final youtubeId = VideoLinks.youtubeId(primary);
      final url = primary == null
          ? null
          : youtubeId != null
          ? 'https://i.ytimg.com/vi/$youtubeId/hqdefault.jpg'
          : await _api.getVideoThumbnailUrl(primary);
      _putLru(_resolved, videoLink, url, maxEntries);
      return url;
    } on TufApiException {
      // Not cached; tried again the next time the card appears.
      return null;
    } finally {
      _pending.remove(videoLink);
    }
  }

  /// YouTube video id, or null if the main link isn't YouTube.
  static String? youtubeVideoId(String link) {
    var text = link.trim();
    // Also accept links without a scheme, like 'youtu.be/…'.
    if (text.isNotEmpty && !text.contains('://')) text = 'https://$text';
    return VideoLinks.youtubeId(text);
  }
}
