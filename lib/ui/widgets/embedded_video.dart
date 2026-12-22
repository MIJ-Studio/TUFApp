import 'package:material_ui/material_ui.dart';

import '../../core/video_links.dart';
import 'embedded_page.dart';

/// Plays videos inside the app (the YouTube, Bilibili and Douyin players).
///
/// Like on the website, the player just loads and the user presses play.
/// Calls [onUnavailable] if the player can't be shown; the caller then opens the browser instead.
class EmbeddedVideo extends StatelessWidget {
  const EmbeddedVideo({super.key, required this.videoLink, required this.onUnavailable});

  /// A link that [canPlay].
  final String videoLink;
  final VoidCallback onUnavailable;

  /// Whether the video can play in the app (YouTube, Bilibili, Douyin).
  static bool canPlay(String? videoLink) => VideoLinks.embedUrl(videoLink) != null;

  @override
  Widget build(BuildContext context) => EmbeddedPage(
    url: VideoLinks.embedUrl(videoLink)!,
    framed: true,
    referrerPolicy: VideoLinks.referrerPolicy(videoLink),
    onUnavailable: onUnavailable,
  );
}
