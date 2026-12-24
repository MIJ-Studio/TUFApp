import 'dart:math';

import '../json.dart';

/// Background of a profile card: gradients and pictures stacked by a TUFStellar supporter.
/// Follows the website's profileHeaderSurfaceStyle.js (style version 3).
class ProfileSurface {
  const ProfileSurface(this.layers);

  /// null without a style, or when the supporter status ended (the website goes back to its plain card then).
  static ProfileSurface? fromJson(Map<String, dynamic> json, {required bool stellar}) {
    final style = _map(json['profileHeaderSurfaceStyle']);
    if (!stellar || style == null || asInt(style['version']) != 3) return null;
    final settings = _map(style['images']) ?? const {};
    final assets = _map(json['profileHeaderSurfaceImageAssets']) ?? const {};

    final layers = <SurfaceLayer>[];
    for (final entry in asObjectList(style['stack']).take(_maxLayers)) {
      final opacity = _tenth((asDoubleOrNull(entry['opacity']) ?? 1).clamp(0, 1));
      if (entry['visible'] == false || opacity == 0) continue;
      final id = asStringOrNull(entry['id']);
      final layer = switch (entry['kind']) {
        'gradient' => SurfaceGradient._fromJson(entry, opacity),
        'image' => SurfaceImage._fromJson(
          _map(settings[id]),
          asStringOrNull(_map(assets[id])?['url'])?.trim(),
          opacity,
        ),
        _ => null,
      };
      if (layer != null) layers.add(layer);
    }
    return layers.isEmpty ? null : ProfileSurface(layers);
  }

  static const _maxLayers = 15;

  /// Bottom layer first.
  final List<SurfaceLayer> layers;
}

sealed class SurfaceLayer {
  const SurfaceLayer({required this.opacity, this.blend});

  final double opacity;

  /// CSS mix-blend-mode name, null for normal.
  final String? blend;
}

enum SurfaceGradientShape { linear, radial, conic }

class SurfaceGradient extends SurfaceLayer {
  const SurfaceGradient({
    required this.shape,
    required this.stops,
    this.repeating = false,
    this.angle = 0,
    this.x = 0.5,
    this.y = 0.5,
    this.circle = false,
    this.size = 'farthest-corner',
    super.opacity = 1,
    super.blend,
  });

  static SurfaceGradient? _fromJson(Map<String, dynamic> json, double opacity) {
    final type = asStringOrNull(json['type']) ?? '';
    final shape = SurfaceGradientShape.values.where((shape) => type.endsWith(shape.name)).firstOrNull;
    final stops = [
      for (final stop in asObjectList(json['stops']))
        if ((parseCssColor(stop['color']), asDoubleOrNull(stop['offsetPercent'])) case (final color?, final offset?))
          (color: color, offset: offset.clamp(0, 100) / 100),
    ]..sort((a, b) => a.offset.compareTo(b.offset));
    if (shape == null || stops.length < 2) return null;

    final position = _map(json['position']);
    final size = asStringOrNull(json['size']);
    return SurfaceGradient(
      shape: shape,
      stops: stops,
      repeating: type.startsWith('repeating-'),
      angle: (asDoubleOrNull(json['angleDeg']) ?? 0) % 360,
      x: (asDoubleOrNull(position?['xPercent']) ?? 50) / 100,
      y: (asDoubleOrNull(position?['yPercent']) ?? 50) / 100,
      circle: json['shape'] == 'circle',
      size: const ['closest-side', 'closest-corner', 'farthest-side'].contains(size) ? size! : 'farthest-corner',
      opacity: opacity,
      blend: _blend(json),
    );
  }

  final SurfaceGradientShape shape;

  /// ARGB colors at 0–1 along the gradient, in order.
  final List<({int color, double offset})> stops;
  final bool repeating;

  /// CSS degrees: 0 points up, clockwise. Unused by radial gradients.
  final double angle;

  /// Center of radial and conic gradients as a fraction of the card (may lie outside).
  final double x;
  final double y;

  /// Radial only: circle or ellipse, and which side or corner it reaches.
  final bool circle;
  final String size;
}

class SurfaceImage extends SurfaceLayer {
  const SurfaceImage({
    required this.url,
    required this.width,
    this.height,
    this.x = const SurfacePosition(),
    this.y = const SurfacePosition(),
    this.repeat = 'no-repeat',
    this.inset = const (
      left: SurfaceLength.zero,
      top: SurfaceLength.zero,
      right: SurfaceLength.zero,
      bottom: SurfaceLength.zero,
    ),
    super.opacity = 1,
    super.blend,
  });

  static SurfaceImage? _fromJson(Map<String, dynamic>? json, String? url, double opacity) {
    if (json == null || url == null || !url.startsWith('http')) return null;
    final size = _map(json['sizeDimensions']);
    final position = _map(json['position']);
    final pads = _map(json['layerPad']);
    SurfaceLength pad(String edge) =>
        SurfaceLength._fromJson(_map(pads?[edge]) ?? (edge == 'top' ? _map(json['padFromTop']) : null)) ??
        SurfaceLength.zero;
    const full = SurfaceLength(100, percent: true);
    return SurfaceImage(
      url: url,
      width: SurfaceLength._fromJson(_map(size?['width'])) ?? full,
      height: json['sizeDimensionsLinked'] == true ? null : SurfaceLength._fromJson(_map(size?['height'])) ?? full,
      x: SurfacePosition._fromJson(_map(position?['x'])),
      y: SurfacePosition._fromJson(_map(position?['y'])),
      repeat: asStringOrNull(json['repeat']) ?? 'no-repeat',
      inset: (left: pad('left'), top: pad('top'), right: pad('right'), bottom: pad('bottom')),
      opacity: opacity,
      blend: _blend(json),
    );
  }

  final String url;
  final SurfaceLength width;

  /// null keeps the picture's proportions.
  final SurfaceLength? height;
  final SurfacePosition x;
  final SurfacePosition y;

  /// CSS background-repeat.
  final String repeat;

  /// How far the layer is pulled in from each edge of the card (negative values reach outside).
  final ({SurfaceLength left, SurfaceLength top, SurfaceLength right, SurfaceLength bottom}) inset;
}

/// Pixels or a percentage.
class SurfaceLength {
  const SurfaceLength(this.value, {this.percent = false});

  static SurfaceLength? _fromJson(Map<String, dynamic>? json) {
    final value = asDoubleOrNull(json?['value']);
    if (value == null || !value.isFinite) return null;
    return SurfaceLength(value, percent: json!['unit'] != 'pixel' && json['unit'] != 'px');
  }

  static const zero = SurfaceLength(0);

  final double value;
  final bool percent;

  double of(double whole) => percent ? whole * value / 100 : value;
}

enum SurfaceSide { start, center, end }

/// Where a picture sits on one axis: at an edge or the center, moved by an offset.
class SurfacePosition {
  const SurfacePosition([this.side = SurfaceSide.center, this.offset = SurfaceLength.zero]);

  factory SurfacePosition._fromJson(Map<String, dynamic>? json) => SurfacePosition(switch (json?['side']) {
    'left' || 'top' => SurfaceSide.start,
    'right' || 'bottom' => SurfaceSide.end,
    _ => SurfaceSide.center,
  }, SurfaceLength._fromJson(json) ?? SurfaceLength.zero);

  final SurfaceSide side;
  final SurfaceLength offset;

  /// Start of a picture as long as [size] inside [box]. As in CSS, percentages are of the space left over.
  double of(double box, double size) {
    final free = box - size;
    return switch (side) {
      SurfaceSide.start => offset.of(free),
      SurfaceSide.center => free / 2 + offset.of(free),
      SurfaceSide.end => free - offset.of(free),
    };
  }
}

Map<String, dynamic>? _map(Object? value) => value is Map<String, dynamic> ? value : null;

String? _blend(Map<String, dynamic> json) {
  final name = asStringOrNull(json['blendMode']);
  return name == 'normal' ? null : name;
}

/// The website keeps opacities to one decimal.
double _tenth(num value) => (value * 10).round() / 10;

/// `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(a)` and `hsl(a)` as ARGB, or null. Same forms as the website accepts.
int? parseCssColor(Object? value) {
  final text = asStringOrNull(value)?.trim().toLowerCase();
  if (text == null) return null;

  if (RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$').hasMatch(text)) {
    var hex = text.substring(1);
    if (hex.length == 3) hex = [for (final digit in hex.split('')) digit * 2].join();
    final alpha = hex.length == 8 ? hex.substring(6) : 'ff';
    return int.parse('$alpha${hex.substring(0, 6)}', radix: 16);
  }

  final match = RegExp(r'^(rgb|hsl)a?\(\s*(\d{1,3})\s*,\s*(\d{1,3})%?\s*,\s*(\d{1,3})%?(?:\s*,\s*(0|1|0?\.\d+))?\s*\)$')
      .firstMatch(text);
  if (match == null) return null;
  final [a, b, c] = [for (var i = 2; i <= 4; i++) int.parse(match.group(i)!)];
  final alpha = _tenth(double.parse(match.group(5) ?? '1'));

  final List<double> channels;
  if (match.group(1) == 'rgb') {
    channels = [a / 255, b / 255, c / 255];
  } else {
    final saturation = b.clamp(0, 100) / 100, lightness = c.clamp(0, 100) / 100;
    final reach = saturation * min(lightness, 1 - lightness);
    double channel(int n) {
      final k = (n + a / 30) % 12;
      return lightness - reach * max(-1, min(min(k - 3, 9 - k), 1));
    }

    channels = [channel(0), channel(8), channel(4)];
  }
  return [alpha, ...channels].fold<int>(0, (argb, channel) => argb << 8 | (channel.clamp(0, 1) * 255).round());
}
