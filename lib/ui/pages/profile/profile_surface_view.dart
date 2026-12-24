import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/image_cache_store.dart';
import '../../../core/models/profile_surface.dart';
import '../../widgets/motion.dart';
import '../../widgets/raster_snapshot.dart';

/// Draws a supporter's own card background, filling the space it is given.
/// It fades in once every picture has arrived, so half a composition never shows.
class ProfileSurfaceView extends StatefulWidget {
  const ProfileSurfaceView({super.key, required this.surface});

  final ProfileSurface surface;

  @override
  State<ProfileSurfaceView> createState() => _ProfileSurfaceViewState();
}

class _ProfileSurfaceViewState extends State<ProfileSurfaceView> {
  final _streams = <String, (ImageStream, ImageStreamListener)>{};

  /// Loaded pictures by address; null for ones that failed, which are left out.
  final _pictures = <String, ImageInfo?>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProfileSurfaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.surface, widget.surface)) return;
    _clear();
    _load();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _load() {
    final urls = {
      for (final layer in widget.surface.layers)
        if (layer is SurfaceImage) layer.url,
    };
    for (final url in urls) {
      final listener = ImageStreamListener(
        (info, _) => setState(() {
          _pictures[url]?.dispose();
          _pictures[url] = info;
        }),
        onError: (_, _) => setState(() => _pictures[url] = null),
      );
      final stream = DiskCachedImage(url).resolve(ImageConfiguration.empty);
      _streams[url] = (stream, listener);
    }
    // Pictures already in memory report back right away, and setState isn't allowed yet here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final url in urls) {
        final (stream, listener) = _streams[url]!;
        stream.addListener(listener);
      }
    });
  }

  void _clear() {
    for (final (stream, listener) in _streams.values) {
      stream.removeListener(listener);
    }
    for (final info in _pictures.values) {
      info?.dispose();
    }
    _streams.clear();
    _pictures.clear();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: _pictures.length == _streams.length ? 1 : 0,
      duration: Motion.medium,
      curve: Motion.curve,
      // Blend layers are expensive to redraw on every scroll frame.
      child: RasterSnapshot(
        child: CustomPaint(
          size: Size.infinite,
          painter: _SurfacePainter(widget.surface, {
            for (final MapEntry(key: url, value: info) in _pictures.entries) url: ?info?.image,
          }),
        ),
      ),
    ),
  );
}

class _SurfacePainter extends CustomPainter {
  const _SurfacePainter(this.surface, this.pictures);

  final ProfileSurface surface;
  final Map<String, ui.Image> pictures;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas
      ..clipRect(bounds)
      // Layers blend with each other, not with the card below.
      ..saveLayer(bounds, Paint());
    for (final layer in surface.layers) {
      final paint = Paint()
        ..color = Color.fromRGBO(0, 0, 0, layer.opacity)
        ..blendMode = blendModeOf(layer.blend)
        ..filterQuality = FilterQuality.medium;
      switch (layer) {
        case SurfaceGradient():
          canvas.drawRect(bounds, paint..shader = _gradient(layer, size));
        case SurfaceImage():
          if (pictures[layer.url] case final picture?) _drawPicture(canvas, size, layer, picture, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SurfacePainter old) => old.surface != surface || !_samePictures(old.pictures);

  bool _samePictures(Map<String, ui.Image> other) =>
      other.length == pictures.length &&
      pictures.entries.every((entry) => other[entry.key]?.isCloneOf(entry.value) ?? false);
}

/// Flutter's counterpart of a CSS mix-blend-mode.
BlendMode blendModeOf(String? name) => switch (name) {
  'multiply' => BlendMode.multiply,
  'screen' => BlendMode.screen,
  'overlay' => BlendMode.overlay,
  'darken' => BlendMode.darken,
  'lighten' => BlendMode.lighten,
  'color-dodge' => BlendMode.colorDodge,
  'color-burn' => BlendMode.colorBurn,
  'hard-light' => BlendMode.hardLight,
  'soft-light' => BlendMode.softLight,
  'difference' => BlendMode.difference,
  'exclusion' => BlendMode.exclusion,
  'hue' => BlendMode.hue,
  'saturation' => BlendMode.saturation,
  'color' => BlendMode.color,
  'luminosity' => BlendMode.luminosity,
  _ => BlendMode.srcOver,
};

// ───────────────────────── Gradients ─────────────────────────

typedef _Stops = List<({Color color, double offset})>;

ui.Shader _gradient(SurfaceGradient gradient, Size size) {
  _Stops stops = [for (final stop in gradient.stops) (color: Color(stop.color), offset: stop.offset)];
  final first = stops.first.offset, period = stops.last.offset - first;
  final repeating = gradient.repeating && period > 0;
  // A repeating gradient without any length shows its last color.
  if (gradient.repeating && !repeating) {
    stops = [(color: stops.last.color, offset: 0), (color: stops.last.color, offset: 1)];
  }
  // One period, stretched to 0–1 and shifted so that it starts at 0.
  if (repeating) stops = _rotated(stops, first, period);
  stops = _smooth(stops);
  final colors = [for (final stop in stops) stop.color];
  final offsets = [for (final stop in stops) stop.offset];
  final mode = repeating ? TileMode.repeated : TileMode.clamp;
  final reach = repeating ? period : 1.0;

  final center = Offset(size.width * gradient.x, size.height * gradient.y);
  switch (gradient.shape) {
    case SurfaceGradientShape.linear:
      final angle = gradient.angle * pi / 180;
      final direction = Offset(sin(angle), -cos(angle));
      // The line is just long enough for the corners to get the first and last color.
      final line = direction * (size.width * direction.dx.abs() + size.height * direction.dy.abs());
      final from = size.center(Offset.zero) - line / 2;
      return ui.Gradient.linear(from, from + line * reach, colors, offsets, mode);
    case SurfaceGradientShape.radial:
      final (rx, ry) = radialGradientRadii(size, center, circle: gradient.circle, reach: gradient.size);
      final radius = max(rx, 0.01);
      final matrix = Matrix4.identity()
        ..translateByDouble(center.dx, center.dy, 0, 1)
        ..scaleByDouble(1, max(ry, 0.01) / radius, 1, 1);
      return ui.Gradient.radial(Offset.zero, radius * reach, colors, offsets, mode, matrix.storage);
    case SurfaceGradientShape.conic:
      final matrix = Matrix4.identity()
        ..translateByDouble(center.dx, center.dy, 0, 1)
        // CSS starts at the top, Flutter at the right.
        ..rotateZ((gradient.angle - 90) * pi / 180);
      return ui.Gradient.sweep(Offset.zero, colors, offsets, mode, 0, 2 * pi * reach, matrix.storage);
  }
}

/// Radii of a CSS radial gradient that reaches the given side or corner.
@visibleForTesting
(double, double) radialGradientRadii(Size size, Offset center, {required bool circle, required String reach}) {
  final horizontal = [center.dx.abs(), (size.width - center.dx).abs()];
  final vertical = [center.dy.abs(), (size.height - center.dy).abs()];
  final pick = reach.startsWith('closest') ? min<double> : max<double>;
  final dx = pick(horizontal[0], horizontal[1]), dy = pick(vertical[0], vertical[1]);
  if (reach.endsWith('side')) return circle ? (pick(dx, dy), pick(dx, dy)) : (dx, dy);
  // An ellipse through the corner keeps the proportions it would have at the side.
  final corner = Offset(dx, dy).distance;
  return circle ? (corner, corner) : (dx * sqrt2, dy * sqrt2);
}

/// One period of a repeating gradient as stops from 0 to 1. The pattern starts at [first], so it is moved around.
_Stops _rotated(_Stops stops, double first, double period) {
  final shift = first / period % 1;
  if (shift == 0) return [for (final stop in stops) (color: stop.color, offset: (stop.offset - first) / period)];
  final moved = [for (final stop in stops) (color: stop.color, offset: (stop.offset - first) / period + shift)];
  final next = moved.indexWhere((stop) => stop.offset >= 1);
  final before = moved[next - 1], after = moved[next];
  final seam = _mix(before.color, after.color, (1 - before.offset) / (after.offset - before.offset));
  return [
    (color: seam, offset: 0),
    for (final stop in moved.skip(next)) (color: stop.color, offset: stop.offset - 1),
    ...moved.take(next),
    (color: seam, offset: 1),
  ];
}

/// CSS mixes colors with their opacity applied, so fading to a transparent color doesn't turn gray on the way.
/// Extra stops in between get the same result here.
_Stops _smooth(_Stops stops) => [
  stops.first,
  for (var i = 1; i < stops.length; i++) ...[
    if (stops[i - 1].color.a != stops[i].color.a && stops[i - 1].offset < stops[i].offset)
      for (var step = 1; step < 8; step++)
        (
          color: _mix(stops[i - 1].color, stops[i].color, step / 8),
          offset: ui.lerpDouble(stops[i - 1].offset, stops[i].offset, step / 8)!,
        ),
    stops[i],
  ],
];

Color _mix(Color a, Color b, double t) {
  final alpha = ui.lerpDouble(a.a, b.a, t)!;
  if (alpha == 0) return const Color(0x00000000);
  double channel(double from, double to) => ui.lerpDouble(from * a.a, to * b.a, t)! / alpha;
  return Color.from(alpha: alpha, red: channel(a.r, b.r), green: channel(a.g, b.g), blue: channel(a.b, b.b));
}

// ───────────────────────── Pictures ─────────────────────────

/// Where the first copy of a picture goes, following CSS background-size and background-position.
/// null if nothing would be visible.
@visibleForTesting
({Rect box, Rect tile})? surfacePictureRects(SurfaceImage layer, Size card, Size natural) {
  final inset = layer.inset;
  final box = Rect.fromLTRB(
    inset.left.of(card.width),
    inset.top.of(card.height),
    card.width - inset.right.of(card.width),
    card.height - inset.bottom.of(card.height),
  );
  if (box.width <= 0 || box.height <= 0 || natural.isEmpty) return null;

  var width = layer.width.of(box.width);
  var height = layer.height?.of(box.height) ?? width * natural.height / natural.width;
  // Negative sizes are invalid in CSS, which leaves the picture at its own size.
  if (width < 0 || height < 0) (width, height) = (natural.width, natural.height);
  // "round" stretches the picture so that a whole number of copies fits. Browsers still place it by its old size.
  final (placedWidth, placedHeight) = (width, height);
  final (repeatX, repeatY) = surfaceRepeats(layer.repeat);
  if (repeatX == 'round' && width > 0) {
    final fitted = box.width / max(1, (box.width / width).round());
    if (layer.height == null) height *= fitted / width;
    width = fitted;
  }
  if (repeatY == 'round' && layer.height != null && height > 0) {
    height = box.height / max(1, (box.height / height).round());
  }
  if (width < 0.5 || height < 0.5) return null;

  // Browsers reject "calc(…) bottom 5%" (a moved center next to a moved edge) and use the top left corner instead.
  bool movedCenter(SurfacePosition p) => p.side == SurfaceSide.center && p.offset.value != 0;
  bool movedEdge(SurfacePosition p) => p.side != SurfaceSide.center && p.offset.value != 0;
  final rejected = movedCenter(layer.x) && movedEdge(layer.y) || movedEdge(layer.x) && movedCenter(layer.y);
  final position = rejected
      ? Offset.zero
      : Offset(layer.x.of(box.width, placedWidth), layer.y.of(box.height, placedHeight));
  return (box: box, tile: (box.topLeft + position) & Size(width, height));
}

/// Horizontal and vertical part of a CSS background-repeat.
@visibleForTesting
(String, String) surfaceRepeats(String repeat) => switch (repeat) {
  'repeat-x' => ('repeat', 'no-repeat'),
  'repeat-y' => ('no-repeat', 'repeat'),
  'repeat' || 'space' || 'round' => (repeat, repeat),
  _ => ('no-repeat', 'no-repeat'),
};

void _drawPicture(Canvas canvas, Size card, SurfaceImage layer, ui.Image picture, Paint paint) {
  final natural = Size(picture.width.toDouble(), picture.height.toDouble());
  final rects = surfacePictureRects(layer, card, natural);
  if (rects == null) return;
  final (:box, :tile) = rects;
  final (repeatX, repeatY) = surfaceRepeats(layer.repeat);

  canvas
    ..save()
    ..clipRect(box);
  if (repeatX == 'no-repeat' && repeatY == 'no-repeat') {
    canvas.drawImageRect(picture, Offset.zero & natural, tile, paint);
  } else {
    // "space" keeps whole copies only and spreads them out, with one copy staying where it is.
    (double start, double step, int? count) spread(String repeat, double start, double size, double from, double room) {
      final count = repeat == 'space' ? (room / size).floor() : 0;
      return count > 1 ? (from, (room - size) / (count - 1), count) : (start, size, repeat == 'space' ? 1 : null);
    }

    final (startX, stepX, countX) = spread(repeatX, tile.left, tile.width, box.left, box.width);
    final (startY, stepY, countY) = spread(repeatY, tile.top, tile.height, box.top, box.height);
    if (countX != null && countY != null && countX * countY <= 2000) {
      for (var row = 0; row < countY; row++) {
        for (var column = 0; column < countX; column++) {
          final at = Offset(startX + stepX * column, startY + stepY * row);
          canvas.drawImageRect(picture, Offset.zero & natural, at & tile.size, paint);
        }
      }
    } else {
      final matrix = Matrix4.identity()
        ..translateByDouble(tile.left, tile.top, 0, 1)
        ..scaleByDouble(tile.width / natural.width, tile.height / natural.height, 1, 1);
      final area = Rect.fromLTRB(
        repeatX == 'no-repeat' ? tile.left : box.left,
        repeatY == 'no-repeat' ? tile.top : box.top,
        repeatX == 'no-repeat' ? tile.right : box.right,
        repeatY == 'no-repeat' ? tile.bottom : box.bottom,
      );
      canvas.drawRect(
        area,
        paint
          ..shader = ui.ImageShader(
            picture,
            repeatX == 'no-repeat' ? TileMode.clamp : TileMode.repeated,
            repeatY == 'no-repeat' ? TileMode.clamp : TileMode.repeated,
            matrix.storage,
            filterQuality: FilterQuality.medium,
          ),
      );
    }
  }
  canvas.restore();
}
