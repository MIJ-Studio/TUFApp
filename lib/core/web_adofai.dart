/// Links to Web ADOFAI, the browser player TUF uses to show levels and auto-submitted passes.
abstract final class WebAdofai {
  static const _origin = 'https://web-adofai.impl1113.dev';
  static final _runId = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

  /// The level in the viewer. [embed] is the version without the site around it.
  static String levelUrl(int levelId, {bool embed = false}) => '$_origin/levels/$levelId${embed ? '?embed=true' : ''}';

  /// The replay of an auto-submitted pass, or null if [runId] isn't a replay id.
  ///
  /// The website puts this page in a frame and sends it the ids. The page only listens to tuforums.com, but opened
  /// on its own it takes them from the link.
  static String? replayUrl({required String? runId, required int passId, required int levelId}) =>
      runId == null || !_runId.hasMatch(runId)
      ? null
      : '$_origin/replay/embed?runId=$runId&passId=$passId&levelId=$levelId';

  /// Whether [url] is the level list, where the viewer goes when it is closed.
  static bool isLevelList(String url) => url == '$_origin/levels' || url == '$_origin/levels/';
}
