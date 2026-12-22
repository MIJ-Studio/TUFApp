import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:webview_windows/webview_windows.dart';

import '../../core/video_links.dart';
import 'motion.dart';

/// Plays videos inside the app (YouTube, Bilibili and Douyin players in Edge WebView2 on Windows).
///
/// Calls [onUnavailable] if the player can't be shown; the caller then opens the browser instead.
class EmbeddedVideo extends StatefulWidget {
  const EmbeddedVideo({super.key, required this.videoLink, required this.onUnavailable, this.autoplay = false});

  final String videoLink;
  final VoidCallback onUnavailable;

  /// Starts playing immediately. By default, like the website, the player just loads and the user presses play.
  final bool autoplay;

  /// Whether the video can play in the app (YouTube, Bilibili, Douyin).
  static bool canPlay(String? videoLink) => embedUrl(videoLink) != null;

  /// Player URL for the first (main) link, or null for sites that can't play in the app.
  static String? embedUrl(String? videoLink, {bool autoplay = false}) =>
      VideoLinks.embedUrl(videoLink, autoplay: autoplay);

  @override
  State<EmbeddedVideo> createState() => _EmbeddedVideoState();
}

class _EmbeddedVideoState extends State<EmbeddedVideo> {
  final _controller = WebviewController();

  /// Keeps the player as it is when it moves between the page and the full window.
  final _playerKey = GlobalKey();
  final _fullWindow = OverlayPortalController();
  final _subscriptions = <StreamSubscription<Object?>>[];

  /// The web view exists and can be shown.
  bool _ready = false;

  /// The player page has loaded.
  bool _loaded = false;

  /// Whether the controller was created; disposing one that never was throws.
  bool _created = false;

  double? _zoom;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _start();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    // Throws again if creating the web view failed.
    if (_created) _controller.dispose().catchError((Object _) {});
    super.dispose();
  }

  Future<void> _start() async {
    final url = EmbeddedVideo.embedUrl(widget.videoLink, autoplay: widget.autoplay);
    try {
      // Some Windows installs lack WebView2; fall back to the browser then.
      if (url == null || await WebviewController.getWebViewVersion() == null) {
        if (mounted) widget.onUnavailable();
        return;
      }

      // Opening the player URL directly makes YouTube fail with "Error 153" because it can't verify the origin.
      // Like the website, it has to be opened in an iframe on a page from our own origin.
      final page = await _writePlayerPage(url, VideoLinks.referrerPolicy(widget.videoLink));
      if (!mounted) return;

      _created = true;
      await _controller.initialize();
      // Keep the player from opening new windows (ads or "Watch on ...").
      await _controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await _controller.setBackgroundColor(Colors.transparent);
      await _controller.addVirtualHostNameMapping(_host, p.dirname(page), WebviewHostResourceAccessKind.allow);
      if (!mounted) return;
      _subscriptions
        ..add(
          _controller.loadingState.where((state) => state == LoadingState.navigationCompleted).listen((_) {
            setState(() => _loaded = true);
          }),
        )
        ..add(
          _controller.containsFullScreenElementChanged.listen(
            (full) => setState(full ? _fullWindow.show : _fullWindow.hide),
          ),
        );
      setState(() => _ready = true);
      await _controller.loadUrl('https://$_host/${p.basename(page)}');
    } on Exception {
      if (mounted) widget.onUnavailable();
    }
  }

  /// Esc leaves the full window. The player never gets key presses, so it can't do this itself.
  bool _onKey(KeyEvent event) {
    if (!_fullWindow.isShowing || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    _controller.executeScript('document.exitFullscreen()');
    return true;
  }

  /// Fake host used only inside the app; the page on it hosts the player.
  static const _host = 'player.tufapp.local';

  /// Writes the page hosting the player to a temp folder and returns its path.
  /// The level and pass pages can be open on top of each other, so each video gets its own file.
  Future<String> _writePlayerPage(String embedUrl, String referrerPolicy) async {
    final folder = await Directory(p.join(Directory.systemTemp.path, 'tufapp-player')).create(recursive: true);
    final page = File(p.join(folder.path, 'player-${embedUrl.hashCode.toUnsigned(32)}.html'));
    await page.writeAsString('''
<!DOCTYPE html>
<html>
  <head><meta charset="utf-8"><style>
    html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
    iframe { border: 0; width: 100%; height: 100%; display: block; }
  </style></head>
  <body>
    <iframe src="${const HtmlEscape(HtmlEscapeMode.attribute).convert(embedUrl)}" referrerpolicy="$referrerPolicy" scrolling="no"
      allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe>
  </body>
</html>
''');
    return page.path;
  }

  /// The web view, drawn with exactly as many pixels as it covers on screen.
  ///
  /// The plugin draws the page at its layout size times the monitor's scale and cuts off fractions. It knows nothing
  /// of the UI zoom, so the picture would be resized afterwards, which breaks up text and thin lines. Instead it is
  /// laid out in screen pixels at scale 1, and the page itself is zoomed to keep its controls the same size.
  Widget _player(double pixelRatio) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth * pixelRatio).ceilToDouble();
      final height = (constraints.maxHeight * pixelRatio).ceilToDouble();
      if (pixelRatio != _zoom) {
        _zoom = pixelRatio;
        _controller.setZoomFactor(pixelRatio);
      }
      return ClipRect(
        // Rounded up to whole pixels, so it can stick out by less than one.
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: width / pixelRatio,
          minHeight: height / pixelRatio,
          maxWidth: width / pixelRatio,
          maxHeight: height / pixelRatio,
          child: FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(
              width: width,
              height: height,
              child: KeyedSubtree(key: _playerKey, child: Webview(_controller, scaleFactor: 1)),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _fullWindow,
    overlayChildBuilder: (context) => Positioned.fill(
      child: ColoredBox(
        color: Colors.black,
        // The page around the video may be scaled (a profile's bio), the overlay is not.
        child: _player(MediaQuery.devicePixelRatioOf(Overlay.of(context).context)),
      ),
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (_ready && !_fullWindow.isShowing) _player(MediaQuery.devicePixelRatioOf(context)),
        IgnorePointer(
          child: FadeSwitcher(
            child: _loaded
                ? const SizedBox.expand(key: ValueKey('loaded'))
                : const Center(key: ValueKey('loading'), child: CircularProgressIndicator()),
          ),
        ),
      ],
    ),
  );
}
