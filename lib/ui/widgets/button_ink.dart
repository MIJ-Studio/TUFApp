import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// The hover, focus and press effects of a button, in the shape the button has at that moment.
///
/// Expressive buttons change their shape while pressed. Flutter draws the effects in the new shape at once while the
/// button takes a moment to get there, so a square showed around a round button, and a circle in a square one.
/// These fill the whole button, and are cut off at its outline of the moment.
class ButtonInk extends StatefulWidget {
  const ButtonInk._({required this.pressed, required this.opacity, required this.child});

  /// Replaces the effects of a button. A style that sets a foreground color with styleFrom brings Flutter's back,
  /// unless it also makes the overlay color transparent.
  static final style = ButtonStyle(
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
    backgroundBuilder: (context, states, child) => ButtonInk._(
      pressed: states.contains(WidgetState.pressed),
      opacity: _opacity(states),
      child: child ?? const SizedBox.shrink(),
    ),
  );

  final bool pressed;

  /// Of the layer over the whole button.
  final double opacity;
  final Widget child;

  /// From the Material 3 interaction state tokens.
  static double _opacity(Set<WidgetState> states) {
    if (states.contains(WidgetState.disabled)) return 0;
    if (states.contains(WidgetState.pressed) || states.contains(WidgetState.focused)) return 0.10;
    return states.contains(WidgetState.hovered) ? 0.08 : 0;
  }

  @override
  State<ButtonInk> createState() => _ButtonInkState();
}

class _ButtonInkState extends State<ButtonInk> {
  final _layer = GlobalKey();
  Offset? _pointer;
  InteractiveInkFeature? _ripple;

  @override
  void didUpdateWidget(ButtonInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pressed == oldWidget.pressed) return;
    if (widget.pressed) {
      _startRipple();
    } else {
      _ripple?.confirm();
      _ripple = null;
    }
  }

  void _startRipple() {
    final layer = _layer.currentContext!;
    final box = layer.findRenderObject()! as RenderBox;
    late final InteractiveInkFeature ripple;
    ripple = InkRipple.splashFactory.create(
      controller: Material.of(layer),
      referenceBox: box,
      // Pressed with the keyboard, it starts in the middle.
      position: _pointer ?? box.size.center(Offset.zero),
      color: IconTheme.of(context).color!.withValues(alpha: 0.10),
      textDirection: Directionality.of(context),
      containedInkWell: true,
      onRemoved: () {
        if (_ripple == ripple) _ripple = null;
      },
    );
    _ripple = ripple;
    _pointer = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) => _pointer = event.localPosition,
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        // Next to the content instead of around it, because a Material changes the text style.
        Positioned.fill(
          child: _ButtonClip(
            child: Material(
              type: MaterialType.transparency,
              child: AnimatedContainer(
                key: _layer,
                duration: Motion.fast,
                curve: Motion.standard,
                color: IconTheme.of(context).color!.withValues(alpha: widget.opacity),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    ),
  );
}

/// Cuts [child], which is as large as the button, off at the outline the button is drawn with in this frame.
///
/// Not every kind of button can be told to clip its content itself.
class _ButtonClip extends SingleChildRenderObjectWidget {
  const _ButtonClip({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderButtonClip();
}

class _RenderButtonClip extends RenderProxyBox {
  /// What a [Material] is drawn with. Its clipper changes while the shape does, which paints this again too.
  RenderPhysicalShape? _button;
  final _clip = LayerHandle<ClipPathLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    var ancestor = parent;
    while (ancestor != null && ancestor is! RenderPhysicalShape) {
      ancestor = ancestor.parent;
    }
    _button = ancestor as RenderPhysicalShape?;
  }

  @override
  void detach() {
    _button = null;
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final outline = _button?.clipper?.getClip(size);
    if (outline == null) {
      _clip.layer = null;
      super.paint(context, offset);
    } else {
      _clip.layer = context.pushClipPath(
        needsCompositing,
        offset,
        Offset.zero & size,
        outline,
        super.paint,
        oldLayer: _clip.layer,
      );
    }
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}

/// The app's ripple. It goes a little past the edges, because some parts get wider when they are chosen (the check of
/// a filter chip), and a ripple measured before that left their ends dark.
class WideRippleFactory extends InteractiveInkFeatureFactory {
  const WideRippleFactory();

  static const _extra = 32.0;

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) => InkRipple.splashFactory.create(
    controller: controller,
    referenceBox: referenceBox,
    position: position,
    color: color,
    textDirection: textDirection,
    containedInkWell: containedInkWell,
    rectCallback: rectCallback,
    borderRadius: borderRadius,
    customBorder: customBorder,
    radius:
        radius ??
        (containedInkWell
            ? (rectCallback?.call().size ?? referenceBox.size).bottomRight(Offset.zero).distance / 2 + _extra
            : null),
    onRemoved: onRemoved,
  );
}
