import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import 'corner_button.dart';
import 'motion.dart';

/// Scroll controller that glides smoothly on mouse wheel input instead of jumping.
///
/// Scrollable forwards wheel events through [ScrollPosition.pointerScroll], so only that is replaced.
/// Dragging and the scrollbar keep the default behavior. Keyboard shortcuts glide with [glideBy] and [glideTo].
class SmoothScrollController extends ScrollController {
  SmoothScrollController({super.debugLabel});

  /// Glides by [delta] pixels the same way a wheel tick does.
  void glideBy(double delta) {
    if (!hasClients) return;
    final position = this.position as _SmoothScrollPosition;
    position.glideTo(position.target + delta);
  }

  /// Glides to [offset] the same way a wheel tick does.
  void glideTo(double offset) {
    if (hasClients) (position as _SmoothScrollPosition).glideTo(offset);
  }

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _SmoothScrollPosition(
        physics: physics,
        context: context,
        initialPixels: initialScrollOffset,
        keepScrollOffset: keepScrollOffset,
        oldPosition: oldPosition,
        debugLabel: debugLabel,
      );
}

class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  /// Where the current glide ends, or the current offset when not gliding.
  double get target => switch (activity) {
    final _WheelScrollActivity wheel => wheel.target,
    _ => pixels,
  };

  @override
  void pointerScroll(double delta) {
    // Ctrl+wheel zooms the UI instead (see AppShortcuts).
    if (HardwareKeyboard.instance.isControlPressed) return;
    if (delta == 0.0) {
      super.pointerScroll(delta);
      return;
    }
    glideTo(target + delta);
  }

  void glideTo(double offset) {
    final to = offset.clamp(minScrollExtent, maxScrollExtent);
    if (to == target) return;
    updateUserScrollDirection(to > target ? ScrollDirection.reverse : ScrollDirection.forward);

    // While gliding, only move the target so the velocity carries on.
    if (activity case final _WheelScrollActivity wheel) {
      wheel.target = to;
      return;
    }
    beginActivity(_WheelScrollActivity(this, context.vsync, to));
  }

  /// Moves by [delta] within the ends of the list.
  void moveBy(double delta) {
    final to = (pixels + delta).clamp(minScrollExtent, maxScrollExtent);
    if (to == pixels) return;
    updateUserScrollDirection(delta > 0 ? ScrollDirection.reverse : ScrollDirection.forward);
    setPixels(to);
  }
}

/// Like browsers: a wheel tick sets a target, and every frame covers a fixed fraction of the remaining distance.
/// Repeated ticks just push the target further, so scrolling continues without stopping and restarting.
class _WheelScrollActivity extends ScrollActivity {
  _WheelScrollActivity(
    ScrollPositionWithSingleContext super.delegate,
    TickerProvider vsync,
    this.target, {
    this.shouldIgnorePointer = true,
    this.onEnd,
  }) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  /// The remaining distance shrinks by about 1/e every this many seconds; 0.07 arrives in roughly 0.2 s.
  static const _timeConstant = 0.07;

  double target;

  @override
  final bool shouldIgnorePointer;

  /// Called when this ends for any reason.
  final VoidCallback? onEnd;

  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _velocity = 0;

  @override
  ScrollPositionWithSingleContext get delegate => super.delegate as ScrollPositionWithSingleContext;

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (dt <= 0) return;

    final position = delegate.pixels;
    final remaining = target - position;
    if (remaining.abs() < 0.5) {
      delegate.setPixels(target);
      delegate.goIdle();
      return;
    }

    final step = remaining * (1 - exp(-dt / _timeConstant));
    _velocity = step / dt;
    // Stop at the edge.
    if (delegate.setPixels(position + step) != 0) delegate.goIdle();
  }

  @override
  bool get isScrolling => true;

  @override
  double get velocity => _velocity;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
    onEnd?.call();
  }
}

/// Makes the wheel glide in Flutter's own menus, whose scroll view can't be given a [SmoothScrollController].
/// Goes inside the scroll view, around what the pointer is over. The theme puts it in every menu item.
class SmoothWheel extends StatelessWidget {
  const SmoothWheel({super.key, required this.child});

  final Widget child;

  /// The running glides. Each item of a menu has its own [SmoothWheel], and they continue each other's glide.
  static final _glides = Expando<_WheelScrollActivity>();

  static void _onSignal(BuildContext context, PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    final position = context.findAncestorStateOfType<ScrollableState>()?.position;
    // A _SmoothScrollPosition glides by itself.
    if (position is! ScrollPositionWithSingleContext || position is _SmoothScrollPosition) return;
    if (position.axis != Axis.vertical || position.maxScrollExtent <= position.minScrollExtent) return;
    // The scroll view would jump, but the first to register gets the event, and that is the innermost.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) => _glide(position, event.scrollDelta.dy));
  }

  static void _glide(ScrollPositionWithSingleContext position, double delta) {
    // Ctrl+wheel zooms the UI instead (see AppShortcuts).
    if (HardwareKeyboard.instance.isControlPressed) return;
    final running = _glides[position];
    final from = running?.target ?? position.pixels;
    final to = (from + delta).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (to == from) return;
    if (running != null) {
      running.target = to;
      return;
    }
    final glide = _WheelScrollActivity(
      position,
      position.context.vsync,
      to,
      // The next tick has to reach this widget, which is inside the scroll view.
      shouldIgnorePointer: false,
      onEnd: () => _glides[position] = null,
    );
    position.beginActivity(glide);
    _glides[position] = glide;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerSignal: (event) => _onSignal(context, event),
    child: child,
  );
}

/// Scrolls at [speed] (pixels per second) until another activity takes over.
class _AutoScrollActivity extends ScrollActivity {
  _AutoScrollActivity(_SmoothScrollPosition super.delegate, TickerProvider vsync, {required this.onEnd}) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  /// Called when this ends for any reason: stopped, a wheel tick or jump took over, or the list is gone.
  final VoidCallback onEnd;

  double speed = 0;
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (speed != 0) (delegate as _SmoothScrollPosition).moveBy(speed * dt);
  }

  @override
  bool get shouldIgnorePointer => true;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => speed;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
    onEnd();
  }
}

/// Browser-style scrolling with the wheel button: the farther the pointer is from where it was pressed, the faster
/// the list moves. A click keeps scrolling until the next click or key; holding the button scrolls until it is let go.
class _AutoScroll {
  _AutoScroll._(_SmoothScrollPosition position, this._overlay, PointerDownEvent down)
    : _pointer = down.pointer,
      _origin = down.position {
    _activity = _AutoScrollActivity(position, position.context.vsync, onEnd: _cleanUp);
    position.beginActivity(_activity);
    _marker = OverlayEntry(builder: _buildMarker);
    _overlay.insert(_marker);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _lifecycle = AppLifecycleListener(onInactive: stop);
  }

  static _AutoScroll? _current;

  /// Starts for the innermost list under the pointer that has something to scroll.
  static void start(BuildContext context, SmoothScrollController controller, PointerDownEvent down) {
    if (_current != null || down.buttons != kMiddleMouseButton || !controller.hasClients) return;
    final position = controller.position as _SmoothScrollPosition;
    if (position.axis != Axis.vertical || position.maxScrollExtent <= position.minScrollExtent) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay != null) _current = _AutoScroll._(position, overlay, down);
  }

  /// Pointer movement up to this far from the origin doesn't scroll.
  static const _deadZone = 12.0;
  static const _markerSize = 32.0;

  final OverlayState _overlay;

  /// The press that started this, and where it was.
  final int _pointer;
  final Offset _origin;

  late final _AutoScrollActivity _activity;
  late final OverlayEntry _marker;
  late final AppLifecycleListener _lifecycle;
  bool _held = true;
  bool _moved = false;

  /// Same feel as Chrome: slow close to the origin and much faster farther away.
  static double _speedAt(double distance) {
    if (distance.abs() <= _deadZone) return 0;
    return distance.sign * 0.012 * pow(distance.abs(), 2.2);
  }

  void _onPointer(PointerEvent event) {
    // The press that started this arrives here too, while the button is still held.
    if (event is PointerDownEvent && !_held) return stop();
    if (event is PointerCancelEvent) return stop();
    if (event is PointerUpEvent && event.pointer == _pointer) {
      _held = false;
      if (_moved) stop();
      return;
    }
    if (event is! PointerMoveEvent && event is! PointerHoverEvent) return;
    // In the app's own pixels, which the UI zoom makes larger or smaller than the window's.
    final box = _overlay.context.findRenderObject()! as RenderBox;
    final distance = box.globalToLocal(event.position).dy - box.globalToLocal(_origin).dy;
    _activity.speed = _speedAt(distance);
    if (_held && _activity.speed != 0) _moved = true;
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    stop();
    // Esc only ends the scrolling; it must not close a dialog as well.
    return event.logicalKey == LogicalKeyboardKey.escape ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Ends the activity, which then calls [_cleanUp].
  void stop() => _activity.delegate.goIdle();

  void _cleanUp() {
    _current = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _lifecycle.dispose();
    _marker
      ..remove()
      ..dispose();
  }

  /// The mark where the button was pressed. It covers the whole window, so the click that ends this presses nothing.
  Widget _buildMarker(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final origin = (_overlay.context.findRenderObject()! as RenderBox).globalToLocal(_origin);
    return MouseRegion(
      cursor: SystemMouseCursors.allScroll,
      child: Stack(
        children: [
          Positioned(
            left: origin.dx - _markerSize / 2,
            top: origin.dy - _markerSize / 2,
            child: Container(
              width: _markerSize,
              height: _markerSize,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                shape: BoxShape.circle,
                border: Border.all(color: colors.outline),
              ),
              child: Icon(Icons.unfold_more, size: 20, color: colors.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// Adds an always-visible scrollbar, smooth wheel scrolling and scrolling with the wheel button.
/// The default desktop scrollbar is turned off so they don't overlap.
class SmoothScrollbar extends StatefulWidget {
  const SmoothScrollbar({
    super.key,
    required this.controller,
    required this.builder,
    this.toTopButton = false,
    this.cornerAction,
  });

  final SmoothScrollController controller;

  /// Builds the scroll view with the [ScrollBehavior] to pass to it.
  final Widget Function(BuildContext context, ScrollBehavior behavior) builder;

  /// Whether a button back to the top appears after scrolling down more than one screen.
  final bool toTopButton;

  /// Always shown in the corner of that button, which then opens as a part of it.
  final CornerAction? cornerAction;

  @override
  State<SmoothScrollbar> createState() => _SmoothScrollbarState();
}

class _SmoothScrollbarState extends State<SmoothScrollbar> {
  /// Apart from the scroll view, so the button never rebuilds the list.
  final _farDown = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(SmoothScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_onScroll);
    widget.controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    _farDown.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (position.hasViewportDimension) _farDown.value = position.pixels > position.viewportDimension;
  }

  @override
  Widget build(BuildContext context) {
    final scrollbar = Listener(
      onPointerDown: (event) => _AutoScroll.start(context, widget.controller, event),
      child: Scrollbar(
        controller: widget.controller,
        thumbVisibility: true,
        interactive: true,
        child: widget.builder(context, ScrollConfiguration.of(context).copyWith(scrollbars: false)),
      ),
    );
    if (!widget.toTopButton) return scrollbar;
    void toTop() => widget.controller.glideTo(0);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        scrollbar,
        Positioned(
          right: 24,
          bottom: 24,
          child: ValueListenableBuilder(
            valueListenable: _farDown,
            builder: (context, show, _) => FadeSwitcher(
              scale: true,
              alignment: Alignment.bottomRight,
              child: switch (widget.cornerAction) {
                // The plain button has this much room around it for tapping.
                final action? => Padding(
                  padding: const EdgeInsets.all(4),
                  child: CornerButton(action: action, showToTop: show, onToTop: toTop),
                ),
                null => show ? _ToTopButton(onPressed: toTop) : const SizedBox.shrink(),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ToTopButton extends StatelessWidget {
  const _ToTopButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Home does the same from the keyboard, and focus must not stay on a button that disappears.
    return ExcludeFocus(
      child: FloatingActionButton.small(
        heroTag: null,
        // The same room around it as around a CornerButton.
        materialTapTargetSize: MaterialTapTargetSize.padded,
        tooltip: l10n.backToTop,
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.primary,
        onPressed: onPressed,
        child: const Icon(Icons.arrow_upward),
      ),
    );
  }
}

/// Scrolls [child] if it is higher than the room for it, for example in a dialog.
class SmoothScrollView extends StatefulWidget {
  const SmoothScrollView({super.key, required this.child});

  final Widget child;

  @override
  State<SmoothScrollView> createState() => _SmoothScrollViewState();
}

class _SmoothScrollViewState extends State<SmoothScrollView> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SmoothScrollbar(
    controller: _scroll,
    builder: (context, behavior) => ScrollConfiguration(
      behavior: behavior,
      child: SingleChildScrollView(controller: _scroll, child: widget.child),
    ),
  );
}
