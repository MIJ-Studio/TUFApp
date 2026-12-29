import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:webview_windows/webview_windows.dart';

import '../../core/app_window.dart';
import 'motion.dart';

/// A web page shown inside the app (Edge WebView2 on Windows).
///
/// Calls [onUnavailable] if it can't be shown; the caller then offers the browser instead.
/// The page's own full screen button covers the whole monitor, and Esc leaves it.
/// When another page is pushed over this one (or its tab is hidden), media is paused and the web view is suspended.
class EmbeddedPage extends StatefulWidget {
  const EmbeddedPage({
    super.key,
    required this.url,
    required this.onUnavailable,
    this.framed = false,
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.onUrlChanged,
    this.takesKeys = false,
  });

  /// Registered on [MaterialApp.navigatorObservers] so embedded pages pause when another [PageRoute] covers them.
  static final routeObserver = RouteObserver<PageRoute<void>>();

  final String url;
  final VoidCallback onUnavailable;

  /// Opens the page in a frame on a page of our own, like the website does with video players.
  /// Opening a YouTube player directly fails with "Error 153" because it can't verify the origin.
  final bool framed;

  /// Only for [framed] pages.
  final String referrerPolicy;

  /// The page went to another address. Not called for what happens inside a frame.
  final ValueChanged<String>? onUrlChanged;

  /// Passes key presses on to the page. The web view itself never gets the keyboard.
  /// Doesn't work for [framed] pages. In full screen, pages get the keys without this too.
  final bool takesKeys;

  @override
  State<EmbeddedPage> createState() => _EmbeddedPageState();
}

class _EmbeddedPageState extends State<EmbeddedPage> with RouteAware {
  final _controller = WebviewController();

  /// Keeps the page as it is when it moves between its place and full screen.
  final _pageKey = GlobalKey();
  final _fullScreen = OverlayPortalController();
  final _fullScreenFocus = FocusNode(debugLabel: 'full screen page');
  final _subscriptions = <StreamSubscription<Object?>>[];

  /// Kept here because [_fullScreen] no longer knows once this page is being closed.
  bool _isFullScreen = false;

  /// What had the focus before full screen.
  FocusNode? _focusBefore;

  /// Keys the page was told are down.
  final _keysDown = <PhysicalKeyboardKey>{};

  /// The web view exists and can be shown.
  bool _ready = false;

  /// The page has loaded.
  bool _loaded = false;

  PageRoute<void>? _subscribedRoute;
  bool _routeCovered = false;
  bool _tickerEnabled = true;
  bool _mediaPaused = false;
  bool _suspended = false;
  Timer? _suspendTimer;

  double? _zoom;
  File? _frameFile;
  bool _hostMapped = false;
  bool _mediaScriptRegistered = false;

  static int _frameSeq = 0;
  static bool _cleanedOldFrames = false;

  bool get _isHidden => _routeCovered || !_tickerEnabled;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(EmbeddedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url ||
        widget.framed != oldWidget.framed ||
        widget.referrerPolicy != oldWidget.referrerPolicy) {
      if (_ready) unawaited(_loadCurrent());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final pageRoute = route is PageRoute<void> ? route : null;
    if (!identical(pageRoute, _subscribedRoute)) {
      if (_subscribedRoute != null) EmbeddedPage.routeObserver.unsubscribe(this);
      _subscribedRoute = pageRoute;
      if (pageRoute != null) EmbeddedPage.routeObserver.subscribe(this, pageRoute);
    }
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncVisibility();
  }

  @override
  void didPushNext() {
    _routeCovered = true;
    _syncVisibility();
  }

  @override
  void didPopNext() {
    _routeCovered = false;
    _syncVisibility();
  }

  @override
  void dispose() {
    _suspendTimer?.cancel();
    _suspendTimer = null;
    if (_subscribedRoute != null) {
      EmbeddedPage.routeObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    if (_isFullScreen) AppWindow.setFullScreen(false);
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _fullScreenFocus.dispose();
    final frameFile = _frameFile;
    _frameFile = null;
    _OpenWebViews.close(_controller).whenComplete(() {
      if (frameFile != null) unawaited(frameFile.delete().catchError((_) => frameFile));
    });
    super.dispose();
  }

  void _syncVisibility() {
    if (!_ready) return;
    if (_isHidden) {
      if (_isFullScreen) {
        unawaited(_runScript('document.exitFullscreen?.()'));
        _setFullScreen(false);
      }
      _keysDown.clear();
      if (!_mediaPaused) {
        _mediaPaused = true;
        unawaited(_runScript('window.__tufPause?.()'));
      }
      if (!_suspended && _suspendTimer == null) {
        // Give the pause message a moment to stop audio before WebView2's TrySuspend runs.
        _suspendTimer = Timer(const Duration(milliseconds: 120), () {
          _suspendTimer = null;
          if (!mounted || !_ready || !_isHidden || _suspended) return;
          _suspended = true;
          unawaited(_controller.suspend().catchError((Object _) {}));
        });
      }
    } else {
      _suspendTimer?.cancel();
      _suspendTimer = null;
      if (_suspended) {
        _suspended = false;
        unawaited(
          _controller.resume().catchError((Object _) {}).whenComplete(() {
            if (!mounted || !_ready || _isHidden) return;
            if (_mediaPaused) {
              _mediaPaused = false;
              unawaited(_runScript('window.__tufResume?.()'));
            }
          }),
        );
      } else if (_mediaPaused) {
        _mediaPaused = false;
        unawaited(_runScript('window.__tufResume?.()'));
      }
    }
  }

  Future<void> _runScript(String script) async {
    if (!_ready) return;
    try {
      await _controller.executeScript(script);
    } on Exception {
      // Ignore script errors while closing or navigating.
    }
  }

  static const _mediaControlScript = '''
(() => {
  if (window.__tufMediaHooked) return;
  window.__tufMediaHooked = true;
  const contexts = [];
  const pausedContexts = new Set();
  const track = (Ctor) => {
    if (typeof Ctor !== 'function') return Ctor;
    return new Proxy(Ctor, {
      construct(target, args, newTarget) {
        const ctx = Reflect.construct(target, args, newTarget);
        contexts.push(typeof WeakRef === 'function' ? new WeakRef(ctx) : ctx);
        return ctx;
      },
    });
  };
  if (window.AudioContext) window.AudioContext = track(window.AudioContext);
  if (window.webkitAudioContext) window.webkitAudioContext = track(window.webkitAudioContext);
  const liveContexts = () => {
    const out = [];
    for (let i = contexts.length - 1; i >= 0; i--) {
      const item = contexts[i];
      const ctx = typeof WeakRef === 'function' && item instanceof WeakRef ? item.deref() : item;
      if (!ctx || ctx.state === 'closed') {
        contexts.splice(i, 1);
      } else {
        out.push(ctx);
      }
    }
    return out;
  };
  window.__tufPause = () => {
    document.querySelectorAll('video, audio').forEach((m) => { try { m.pause(); } catch (_) {} });
    for (const ctx of liveContexts()) {
      if (ctx.state === 'running') {
        pausedContexts.add(ctx);
        try { ctx.suspend(); } catch (_) {}
      }
    }
  };
  const resumeSuspended = () => {
    for (const ctx of pausedContexts) {
      if (ctx.state === 'suspended') {
        try { ctx.resume(); } catch (_) {}
      }
    }
    pausedContexts.clear();
  };
  window.__tufResume = () => {
    if (pausedContexts.size === 0) return;
    // Resume AudioContexts on the next user interaction so returning never blasts audio unasked.
    const wake = () => {
      window.removeEventListener('pointerdown', wake, true);
      window.removeEventListener('keydown', wake, true);
      resumeSuspended();
    };
    window.addEventListener('pointerdown', wake, true);
    window.addEventListener('keydown', wake, true);
  };
})();
''';

  Future<void> _start() async {
    try {
      // Some Windows installs lack WebView2; fall back to the browser then.
      if (await WebviewController.getWebViewVersion() == null) {
        if (mounted) widget.onUnavailable();
        return;
      }
      final frame = widget.framed ? await _writeFramePage() : null;
      if (!mounted) {
        if (frame != null) unawaited(frame.delete().catchError((_) => frame));
        return;
      }

      await _OpenWebViews.create(_controller);
      if (!mounted) {
        if (frame != null) unawaited(frame.delete().catchError((_) => frame));
        return;
      }
      // Keep the page from opening new windows (ads or "Watch on ...").
      await _controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await _controller.setBackgroundColor(Colors.transparent);
      if (frame != null) {
        await _controller.addVirtualHostNameMapping(_host, p.dirname(frame.path), WebviewHostResourceAccessKind.allow);
        _hostMapped = true;
      } else {
        await _controller.addScriptToExecuteOnDocumentCreated(_mediaControlScript);
        _mediaScriptRegistered = true;
      }
      if (!mounted) {
        if (frame != null) unawaited(frame.delete().catchError((_) => frame));
        return;
      }
      _frameFile = frame;
      _subscriptions
        ..add(
          _controller.loadingState.where((state) => state == LoadingState.navigationCompleted).listen((_) {
            if (!mounted) return;
            setState(() => _loaded = true);
            if (_isHidden) unawaited(_runScript('window.__tufPause?.()'));
          }),
        )
        ..add(
          _controller.containsFullScreenElementChanged.listen((on) {
            if (mounted) _setFullScreen(on);
          }),
        )
        ..add(
          _controller.url.listen((url) {
            if (mounted) widget.onUrlChanged?.call(url);
          }),
        )
        ..add(
          _controller.onLoadError
              // Not an error: the page went elsewhere before it finished loading.
              .where((error) => error != WebErrorStatus.WebErrorStatusOperationCanceled)
              .listen((_) {
                if (mounted) widget.onUnavailable();
              }),
        );
      setState(() => _ready = true);
      await _controller.loadUrl(frame == null ? widget.url : 'https://$_host/${p.basename(frame.path)}');
      if (mounted && _isHidden) _syncVisibility();
    } on Exception {
      if (mounted) widget.onUnavailable();
    }
  }

  Future<void> _loadCurrent() async {
    final targetUrl = widget.url;
    final targetFramed = widget.framed;
    final targetReferrer = widget.referrerPolicy;
    try {
      final frame = targetFramed ? await _writeFramePage(url: targetUrl, referrerPolicy: targetReferrer) : null;
      if (!mounted || widget.url != targetUrl || widget.framed != targetFramed) {
        if (frame != null) unawaited(frame.delete().catchError((_) => frame));
        return;
      }
      if (frame != null && !_hostMapped) {
        await _controller.addVirtualHostNameMapping(_host, p.dirname(frame.path), WebviewHostResourceAccessKind.allow);
        _hostMapped = true;
      } else if (frame == null && !_mediaScriptRegistered) {
        await _controller.addScriptToExecuteOnDocumentCreated(_mediaControlScript);
        _mediaScriptRegistered = true;
      }
      if (!mounted) {
        if (frame != null) unawaited(frame.delete().catchError((_) => frame));
        return;
      }
      final previous = _frameFile;
      _frameFile = frame;
      _mediaPaused = false;
      setState(() => _loaded = false);
      await _controller.loadUrl(frame == null ? targetUrl : 'https://$_host/${p.basename(frame.path)}');
      if (previous != null) unawaited(previous.delete().catchError((_) => previous));
      if (mounted && _isHidden) _syncVisibility();
    } on Exception {
      if (mounted) widget.onUnavailable();
    }
  }

  void _setFullScreen(bool on) {
    if (on == _isFullScreen) return;
    AppWindow.setFullScreen(on);
    setState(() {
      _isFullScreen = on;
      on ? _fullScreen.show() : _fullScreen.hide();
    });
    if (on) {
      _focusBefore = FocusManager.instance.primaryFocus;
      _fullScreenFocus.requestFocus();
    } else {
      if (_focusBefore?.context != null) _focusBefore!.requestFocus();
      _focusBefore = null;
    }
  }

  // ───────────────────────── Keys ─────────────────────────

  static final _domCodes = {for (final entry in kWebToPhysicalKey.entries) entry.value: entry.key};
  static final _domKeys = {for (final entry in kWebToLogicalKey.entries) entry.value: entry.key};

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_isFullScreen && event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) unawaited(_runScript('document.exitFullscreen?.()'));
      return KeyEventResult.handled;
    }
    // A frame's page belongs to another site, which scripts can't reach.
    if (widget.framed || !_loaded || _isHidden) return KeyEventResult.ignored;

    final code = _domCodes[event.physicalKey];
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent) {
      if (!_keysDown.remove(event.physicalKey)) return KeyEventResult.ignored;
    } else {
      // The app's own shortcuts (back, zoom, tabs) and moving the focus still work.
      if (code == null ||
          keyboard.isControlPressed ||
          keyboard.isAltPressed ||
          keyboard.isMetaPressed ||
          event.logicalKey == LogicalKeyboardKey.tab ||
          event.logicalKey == LogicalKeyboardKey.browserBack ||
          event.logicalKey == LogicalKeyboardKey.browserForward) {
        return KeyEventResult.ignored;
      }
      _keysDown.add(event.physicalKey);
    }

    final character = event.character;
    final printable = character != null && character.length == 1 && character.codeUnitAt(0) >= 0x20;
    final options = jsonEncode({
      'code': code,
      'key': printable ? character : _domKeys[event.logicalKey] ?? event.logicalKey.keyLabel.toLowerCase(),
      'repeat': event is KeyRepeatEvent,
      'shiftKey': keyboard.isShiftPressed,
      'bubbles': true,
      'cancelable': true,
    });
    final type = event is KeyUpEvent ? 'keyup' : 'keydown';
    // Made-up key events don't press the focused button, so that is done here.
    unawaited(
      _runScript('''
(() => {
  const target = document.activeElement || document.body;
  const event = new KeyboardEvent('$type', $options);
  if (target.dispatchEvent(event) && event.type === 'keydown' && !event.repeat &&
      (event.code === 'Space' || event.code === 'Enter') && target.matches('button, a, [role="button"]')) target.click();
})()'''),
    );
    return KeyEventResult.handled;
  }

  // ───────────────────────── Frame ─────────────────────────

  /// Fake host used only inside the app; the page on it holds the frame.
  static const _host = 'player.tufapp.local';

  /// Writes the page holding the frame to a temp folder and returns the created file.
  /// Each widget instance gets its own file so concurrent embeds never collide, and deletes it on dispose.
  Future<File> _writeFramePage({String? url, String? referrerPolicy}) async {
    final folder = await Directory(p.join(Directory.systemTemp.path, 'tufapp-player')).create(recursive: true);
    if (!_cleanedOldFrames) {
      _cleanedOldFrames = true;
      unawaited(_cleanOldFramePages(folder));
    }
    final page = File(p.join(folder.path, 'player-$pid-${++_frameSeq}.html'));
    const escape = HtmlEscape(HtmlEscapeMode.attribute);
    await page.writeAsString('''
<!DOCTYPE html>
<html>
  <head><meta charset="utf-8"><style>
    html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
    iframe { border: 0; width: 100%; height: 100%; display: block; }
  </style></head>
  <body>
    <iframe src="${escape.convert(url ?? widget.url)}" referrerpolicy="${referrerPolicy ?? widget.referrerPolicy}" scrolling="no"
      allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe>
    <script>
      const frame = document.querySelector('iframe');
      const originalSrc = frame.src;
      const isYouTube = /^https:\\/\\/www\\.youtube(?:-nocookie)?\\.com\\/embed\\//.test(originalSrc);
      if (isYouTube) {
        frame.addEventListener('load', () => {
          try {
            frame.contentWindow?.postMessage(JSON.stringify({ event: 'listening', id: 1 }), '*');
          } catch (_) {}
        });
      }
      window.__tufPause = () => {
        try {
          if (isYouTube && frame.contentWindow) {
            frame.contentWindow.postMessage(JSON.stringify({ event: 'listening', id: 1 }), '*');
            frame.contentWindow.postMessage(JSON.stringify({ event: 'command', func: 'pauseVideo', args: [] }), '*');
          } else if (frame.src !== 'about:blank') {
            frame.src = 'about:blank';
          }
        } catch (_) {}
      };
      window.__tufResume = () => {
        try {
          if (!isYouTube && frame.src !== originalSrc) {
            frame.src = originalSrc;
          }
        } catch (_) {}
      };
    </script>
  </body>
</html>
''');
    return page;
  }

  static Future<void> _cleanOldFramePages(Directory folder) async {
    final cutoff = DateTime.now().subtract(const Duration(hours: 24));
    try {
      await for (final entity in folder.list()) {
        if (entity is! File || !p.basename(entity.path).startsWith('player-')) continue;
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          try {
            await entity.delete();
          } on FileSystemException {
            // Still in use by another instance.
          }
        }
      }
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }

  // ───────────────────────── Drawing ─────────────────────────

  /// The web view, drawn with exactly as many pixels as it covers on screen.
  ///
  /// The plugin draws the page at its layout size times the monitor's scale and cuts off fractions. It knows nothing
  /// of the UI zoom, so the picture would be resized afterwards, which breaks up text and thin lines. Instead it is
  /// laid out in screen pixels at scale 1, and the page itself is zoomed to keep its controls the same size.
  Widget _page(double pixelRatio) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return const SizedBox.shrink();
      final width = (constraints.maxWidth * pixelRatio).ceilToDouble();
      final height = (constraints.maxHeight * pixelRatio).ceilToDouble();
      if (pixelRatio != _zoom) {
        _zoom = pixelRatio;
        unawaited(_controller.setZoomFactor(pixelRatio).catchError((Object _) {}));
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
              child: KeyedSubtree(key: _pageKey, child: Webview(_controller, scaleFactor: 1)),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _fullScreen,
    overlayChildBuilder: (context) => Positioned.fill(
      child: Focus(
        focusNode: _fullScreenFocus,
        onKeyEvent: _onKey,
        child: ColoredBox(
          color: Colors.black,
          // The page around it may be scaled (a profile's bio), the overlay is not.
          child: _page(MediaQuery.devicePixelRatioOf(Overlay.of(context).context)),
        ),
      ),
    ),
    child: Focus(
      autofocus: widget.takesKeys,
      canRequestFocus: widget.takesKeys,
      skipTraversal: !widget.takesKeys,
      onFocusChange: (focused) {
        if (!focused) _keysDown.clear();
      },
      onKeyEvent: widget.takesKeys ? _onKey : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_ready && !_isFullScreen) _page(MediaQuery.devicePixelRatioOf(context)),
          IgnorePointer(
            child: FadeSwitcher(
              child: _loaded
                  ? const SizedBox.expand(key: ValueKey('loaded'))
                  : const Center(key: ValueKey('loading'), child: LoadingIndicator.contained()),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Every web view that still exists, including those whose page is gone but that aren't closed yet.
///
/// They have to be closed before the window: the plugin would otherwise do it after Flutter's engine is gone, and crash
/// because it still needs the engine for that.
abstract final class _OpenWebViews {
  /// With the closing of those that are being closed.
  static final _views = <WebviewController, Future<void>?>{};

  static AppLifecycleListener? _exit;

  static Future<void> create(WebviewController view) async {
    _exit ??= AppLifecycleListener(onExitRequested: _closeAll);
    _views[view] = null;
    try {
      await view.initialize();
    } on Object {
      _views.remove(view);
      rethrow;
    }
  }

  /// Does nothing for a web view that was never created. One that is just being created is closed right after that.
  static Future<void> close(WebviewController view) async {
    if (!_views.containsKey(view)) return;
    // Throws if creating it failed, and then there is nothing to close.
    await (_views[view] ??= view.dispose().catchError((Object _) {}));
    _views.remove(view);
  }

  static Future<AppExitResponse> _closeAll() async {
    // A web view that doesn't answer must not keep the app open.
    await Future.wait([for (final view in _views.keys.toList()) close(view)])
        .timeout(const Duration(seconds: 3), onTimeout: () => const []);
    return AppExitResponse.exit;
  }
}
