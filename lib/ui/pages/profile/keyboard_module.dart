import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../app/controllers.dart';
import '../../../core/l10n.dart';
import '../../../core/models/keyboard_setup.dart';
import '../../theme.dart';
import '../../widgets/connected_buttons.dart';
import '../../widgets/labels.dart';
import '../../widgets/motion.dart';
import '../../widgets/select_menu.dart';
import 'profile_section.dart';

/// The keyboards a player plays with: keys used, switches and how they are set.
class KeyboardModule extends StatefulWidget {
  const KeyboardModule({super.key, required this.playerId});

  final int playerId;

  @override
  State<KeyboardModule> createState() => _KeyboardModuleState();
}

class _KeyboardModuleState extends State<KeyboardModule> {
  KeyboardSetup? _setup;
  bool _failed = false;
  bool _started = false;

  KeyboardRig? _rig;
  KeyLayout? _layout;
  KeyboardViewMode _mode = KeyboardViewMode.keys;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    try {
      final setup = await AppScope.of(context).api.getKeyboardSetup(widget.playerId);
      if (!mounted) return;
      setState(() {
        _setup = setup;
        if (setup.rigs.firstOrNull case final first?) _select(first);
      });
    } on Object {
      // Unexpected errors too, so the module never stays loading forever.
      if (mounted) setState(() => _failed = true);
    }
  }

  void _select(KeyboardRig rig) {
    _rig = rig;
    // The website opens the last one too.
    _layout = rig.layouts.lastOrNull;
    _mode = KeyboardViewMode.keys;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rigs = _setup?.rigs ?? const <KeyboardRig>[];
    final rig = _rig;
    return Reveal(
      // Nothing to show: the section goes away, like other empty ones.
      visible: !(_setup?.isEmpty ?? false),
      child: ProfileSection(
        title: l10n.keyboardSetup,
        trailing: [
          if (rig != null && rigs.length > 1)
            SelectMenu<KeyboardRig>(
              width: 240,
              choices: _named(rigs),
              selected: rig,
              onChanged: (value) => setState(() => _select(value)),
            ),
        ],
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: rig != null
                ? _RigView(
                    rig: rig,
                    layout: _layout,
                    mode: _mode,
                    onLayout: (layout) => setState(() {
                      _layout = layout;
                      if (!KeyboardViewMode.of(layout).contains(_mode)) _mode = KeyboardViewMode.keys;
                    }),
                    onMode: (mode) => setState(() => _mode = mode),
                  )
                : SizedBox(
                    height: _failed ? 120 : 280,
                    child: Center(
                      child: _failed
                          ? Text(
                              l10n.couldntLoadKeyboardSetup,
                              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            )
                          : const LoadingIndicator(),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// Names to choose a keyboard by, numbered where several are called the same.
  static List<(KeyboardRig, String)> _named(List<KeyboardRig> rigs) {
    final seen = <String, int>{};
    return [
      for (final rig in rigs)
        if (_nameOf(rig) case final name)
          (
            rig,
            switch (seen.update(name, (count) => count + 1, ifAbsent: () => 1)) {
              1 => name,
              final number => '$name ($number)',
            },
          ),
    ];
  }

  static String _nameOf(KeyboardRig rig) => rig.name ?? (rig.title.isEmpty ? l10n.unnamedKeyboard : rig.title);
}

/// What the keyboard picture shows.
enum KeyboardViewMode {
  keys,
  switches,
  actuation,
  rapidTrigger;

  String get label => switch (this) {
    keys => l10n.keyboardKeys,
    switches => l10n.keyboardSwitches,
    actuation => l10n.actuationPoint,
    rapidTrigger => l10n.rapidTrigger,
  };

  /// Those there is something to see in.
  static List<KeyboardViewMode> of(KeyLayout? layout) => [
    keys,
    if (layout != null) ...[
      if (layout.switches.isNotEmpty) switches,
      if (layout.actuation.isNotEmpty) actuation,
      if (layout.rapidTrigger.isNotEmpty) rapidTrigger,
    ],
  ];
}

/// Name and dates of the keyboard and the layout, the picture, and the switches used.
class _RigView extends StatelessWidget {
  const _RigView({
    required this.rig,
    required this.layout,
    required this.mode,
    required this.onLayout,
    required this.onMode,
  });

  final KeyboardRig rig;
  final KeyLayout? layout;
  final KeyboardViewMode mode;
  final ValueChanged<KeyLayout> onLayout;
  final ValueChanged<KeyboardViewMode> onMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final small = theme.textTheme.bodySmall?.copyWith(color: muted);
    final layout = this.layout;
    final modes = KeyboardViewMode.of(layout);
    final used = _period(rig.since, rig.until);
    final layoutUsed = _period(layout?.since, layout?.until);
    final facts = layout == null ? const <Widget>[] : _facts(layout, theme.colorScheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    rig.title.isEmpty ? l10n.unnamedKeyboard : rig.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMediumEmphasized,
                  ),
                  Text([?rig.formFactor, ?used].join(' · '), style: small),
                ],
              ),
            ),
            if (layout != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: rig.layouts.length > 1 ? 4 : 2,
                children: [
                  if (rig.layouts.length > 1)
                    SelectMenu<KeyLayout>(
                      width: 160,
                      choices: [for (final layout in rig.layouts) (layout, layout.name)],
                      selected: layout,
                      onChanged: onLayout,
                    )
                  else
                    Text(layout.name, style: theme.textTheme.titleMediumEmphasized),
                  if (layoutUsed != null) Text(layoutUsed, style: small),
                ],
              ),
          ],
        ),
        if (modes.length > 1) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ConnectedButtons<KeyboardViewMode>(
              choices: [for (final mode in modes) ConnectedChoice(mode, label: mode.label)],
              selected: mode,
              onChanged: onMode,
            ),
          ),
        ],
        const SizedBox(height: 16),
        FadeSwitcher(
          child: KeyboardPicture(key: ValueKey((rig.id, layout?.id, mode)), keys: rig.keys, layout: layout, mode: mode),
        ),
        if (facts.isNotEmpty) ...[const SizedBox(height: 16), Wrap(spacing: 8, runSpacing: 8, children: facts)],
        if (rig.note case final note?) ...[
          const SizedBox(height: 12),
          SelectableText(note, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
        ],
      ],
    );
  }

  static List<Widget> _facts(KeyLayout layout, ColorScheme colors) => [
    if (layout.switches.isEmpty)
      if (_sensingLabel(layout.sensing) case final sensing?) _Fact(label: l10n.keyboardSwitch, value: sensing),
    for (final used in layout.usedSwitches)
      if ([?_sensingLabel(used.sensing), ?_stemLabel(used.stem)].join(' · ') case final kind)
        _Fact(
          leading: SwitchTop(used),
          label: used.name == null || kind.isEmpty ? l10n.keyboardSwitch : kind,
          value: used.name ?? (kind.isEmpty ? '–' : kind),
        ),
    if (layout.actuation.isNotEmpty) _Fact(label: l10n.actuationPoint, value: _range(layout.actuation.values)),
    if (layout.rapidTrigger.isNotEmpty) _Fact(label: l10n.rapidTrigger, value: _triggers(layout.rapidTrigger.values)),
    if (layout.ghostKeys.where((key) => !layout.keys.contains(key)).length case final count when count > 0)
      _Fact(
        leading: SizedBox.square(
          dimension: 20,
          child: DecoratedBox(
            decoration: BoxDecoration(color: _ghostColor(colors), borderRadius: Corners.extraSmall),
          ),
        ),
        label: l10n.ghostKeys,
        value: '$count',
      ),
  ];

  static String _triggers(Iterable<RapidTrigger> triggers) {
    final press = _range([for (final trigger in triggers) ?trigger.press]);
    if (triggers.every((trigger) => !trigger.isSplit)) return press;
    return l10n.rapidTriggerSplit(press, _range([for (final trigger in triggers) ?trigger.release]));
  }

  static String _range(Iterable<double> values) {
    if (values.isEmpty) return '–';
    final (low, high) = (formatDepth(values.reduce(min)), formatDepth(values.reduce(max)));
    return low == high ? '$low mm' : '$low–$high mm';
  }

  static String? _period(String? since, String? until) {
    final from = DateTime.tryParse(since ?? '');
    final to = DateTime.tryParse(until ?? '');
    if (from == null) return null;
    return to == null ? l10n.usedSince(formatLongDate(from)) : '${formatLongDate(from)} – ${formatLongDate(to)}';
  }

  static String? _sensingLabel(KeySensing? sensing) => switch (sensing) {
    KeySensing.mechanical => l10n.sensingMechanical,
    KeySensing.optical => l10n.sensingOptical,
    KeySensing.hall => l10n.sensingHall,
    KeySensing.membrane => l10n.sensingMembrane,
    KeySensing.other || null => null,
  };

  /// Null for a stem that only repeats how the switch works.
  static String? _stemLabel(SwitchStem? stem) => switch (stem) {
    SwitchStem.linear => l10n.stemLinear,
    SwitchStem.tactile => l10n.stemTactile,
    SwitchStem.clicky => l10n.stemClicky,
    SwitchStem.magnetic => l10n.stemMagnetic,
    SwitchStem.optical || null => null,
  };
}

/// 2 → "2.0", 0.15 → "0.15"
String formatDepth(double mm) {
  final text = mm.toStringAsFixed(2);
  return text.endsWith('0') ? text.substring(0, text.length - 1) : text;
}

/// Keys pressed only to keep the rhythm, in the picture and next to their number.
Color _ghostColor(ColorScheme colors) => colors.outline;

/// A value under its label, optionally next to a picture.
class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, this.leading});

  final String label;
  final String value;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ProfileTile(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          ?leading,
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EvenText(label, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                EvenText(value, style: theme.textTheme.titleSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A switch seen from above, in its own colors.
class SwitchTop extends StatelessWidget {
  const SwitchTop(this.look, {super.key});

  final KeySwitch look;

  static const size = 32.0;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size.square(size), painter: _SwitchPainter(look));

  /// Draws [look] into [box]: the case, the housing on top of it, and the cross that holds the key cap.
  static void paint(Canvas canvas, Rect box, KeySwitch look) {
    final unit = box.width;
    Paint fill(String color, [double opacity = 1]) =>
        Paint()..color = (parseHexColor(color) ?? Colors.grey).withValues(alpha: opacity);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(0.75, unit * 0.03)
      ..color = Colors.white.withValues(alpha: 0.25);

    final base = RRect.fromRectAndRadius(box, Radius.circular(unit * 0.16));
    final housing = RRect.fromRectAndRadius(box.deflate(unit * 0.1), Radius.circular(unit * 0.12));
    canvas
      ..drawRRect(base, fill(look.baseColor))
      ..drawRRect(base, edge)
      ..drawRRect(housing, fill(look.topColor, look.topOpacity))
      ..drawRRect(housing, edge);
    final arm = Radius.circular(unit * 0.04);
    canvas.drawPath(
      Path.combine(
        PathOperation.union,
        Path()..addRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: box.center, width: unit * 0.46, height: unit * 0.17), arm),
        ),
        Path()..addRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: box.center, width: unit * 0.17, height: unit * 0.46), arm),
        ),
      ),
      fill(look.stemColor),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  const _SwitchPainter(this.look);

  final KeySwitch look;

  @override
  void paint(Canvas canvas, Size size) => SwitchTop.paint(canvas, Offset.zero & size, look);

  @override
  bool shouldRepaint(_SwitchPainter oldDelegate) => oldDelegate.look != look;
}

/// The whole keyboard from above. It shrinks to the available width.
class KeyboardPicture extends StatelessWidget {
  const KeyboardPicture({super.key, required this.keys, required this.layout, required this.mode});

  final List<KeyboardKey> keys;
  final KeyLayout? layout;
  final KeyboardViewMode mode;

  /// Size of a letter key where there is room for it.
  static const _maxUnit = 44.0;
  static const _margin = 8.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final columns = keys.map((key) => key.x + key.width).reduce(max);
    final rows = keys.map((key) => key.y + key.height).reduce(max);
    return LayoutBuilder(
      builder: (context, constraints) {
        final unit = min(_maxUnit, (constraints.maxWidth - _margin * 2) / columns);
        return Center(
          child: Semantics(
            image: true,
            label: layout == null ? null : l10n.playedKeys(layout!.keys.map(_nameOf).join(', ')),
            child: Container(
              padding: const EdgeInsets.all(_margin),
              decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerLowest, borderRadius: Corners.medium),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(columns * unit, rows * unit),
                  painter: _KeyboardPainter(keys: keys, layout: layout, mode: mode, unit: unit, theme: theme),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// "KeyQ" → "Q", "ShiftLeft" → "Shift Left"
  static String _nameOf(String code) => code
      .replaceFirst(RegExp('^(Key|Digit)'), '')
      .replaceAllMapped(RegExp('(?<=[a-z])[A-Z0-9]'), (match) => ' ${match[0]}');
}

class _KeyboardPainter extends CustomPainter {
  _KeyboardPainter({
    required this.keys,
    required this.layout,
    required this.mode,
    required this.unit,
    required this.theme,
  }) : _commonActuation = _mostCommon(layout?.actuation.values),
       _commonTrigger = _mostCommon(layout?.rapidTrigger.values);

  final List<KeyboardKey> keys;
  final KeyLayout? layout;
  final KeyboardViewMode mode;
  final double unit;
  final ThemeData theme;

  // Keys set differently from most others are colored.
  final double? _commonActuation;
  final RapidTrigger? _commonTrigger;

  /// Long names, shortened to be readable on a small key.
  static const _short = {
    'Print Screen': 'PrtSc',
    'Scroll Lock': 'ScrLk',
    'Num Lock': 'NumLk',
    'Caps Lock CapsLock': 'Caps Lock',
    'Insert': 'Ins',
    'Delete': 'Del',
    'Page Up': 'PgUp',
    'Page Down': 'PgDn',
    'Escape': 'Esc',
  };

  static T? _mostCommon<T>(Iterable<T>? values) {
    final counts = <T, int>{};
    T? best;
    for (final value in values ?? <T>[]) {
      final count = counts.update(value, (count) => count + 1, ifAbsent: () => 1);
      if (best == null || count > counts[best]!) best = value;
    }
    return best;
  }

  ColorScheme get _colors => theme.colorScheme;
  Color get _plain => _colors.surfaceContainerHighest;

  /// For the names of keys that have nothing else to show.
  Color get _dim => _colors.onSurfaceVariant.withValues(alpha: 0.5);

  @override
  void paint(Canvas canvas, Size size) {
    for (final key in keys) {
      _paintKey(canvas, key);
    }
  }

  void _paintKey(Canvas canvas, KeyboardKey key) {
    final layout = this.layout;
    final box = Rect.fromLTWH(key.x * unit, key.y * unit, key.width * unit, key.height * unit).deflate(unit * 0.04);
    final shape = RRect.fromRectAndRadius(box, Radius.circular(unit * 0.16));
    final missing = !key.bindable || (layout?.emptySockets.contains(key.code) ?? false);
    final played = !missing && (layout?.keys.contains(key.code) ?? false);
    final ghost = !missing && !played && (layout?.ghostKeys.contains(key.code) ?? false);

    if (missing) {
      canvas.drawRRect(shape, Paint()..color = _plain.withValues(alpha: 0.35));
      _text(canvas, box, key.label, _dim);
      return;
    }

    if (mode == KeyboardViewMode.keys) {
      final (fill, ink) = played
          ? (_colors.primary, _colors.onPrimary)
          : ghost
          ? (_ghostColor(_colors), _colors.surface)
          : (_plain, _colors.onSurfaceVariant);
      canvas.drawRRect(shape, Paint()..color = fill);
      // Dark letters on a light key look thinner.
      _text(canvas, box, key.label, ink, weight: played ? FontWeight.w700 : null);
      return;
    }

    canvas.drawRRect(shape, Paint()..color = _plain);
    switch (mode) {
      case KeyboardViewMode.keys:
        break;
      case KeyboardViewMode.switches:
        if (layout?.switches[key.code] case final look?) {
          SwitchTop.paint(canvas, Rect.fromCircle(center: box.center, radius: box.shortestSide * 0.36), look);
        } else {
          _text(canvas, box, key.label, _dim);
        }
      case KeyboardViewMode.actuation:
        if (layout?.actuation[key.code] case final depth?) {
          if (depth != _commonActuation) canvas.drawRRect(shape, Paint()..color = _tint(depth));
          _text(canvas, box, formatDepth(depth), _colors.onSurface, scale: 0.32);
        } else {
          _text(canvas, box, key.label, _dim);
        }
      case KeyboardViewMode.rapidTrigger:
        if (layout?.rapidTrigger[key.code] case final trigger?) {
          _paintTrigger(canvas, shape, trigger);
        } else {
          _text(canvas, box, key.label, _dim);
        }
    }
    if (played) {
      final width = max(1.5, unit * 0.05);
      canvas.drawRRect(
        shape.deflate(width / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = _colors.primary,
      );
    }
  }

  void _paintTrigger(Canvas canvas, RRect shape, RapidTrigger trigger) {
    final box = shape.outerRect;
    final colored = trigger != _commonTrigger;
    if (!trigger.isSplit) {
      if (colored) canvas.drawRRect(shape, Paint()..color = _tint(trigger.press!));
      _text(canvas, box, formatDepth(trigger.press!), _colors.onSurface, scale: 0.32);
      return;
    }
    final half = box.height / 2;
    final inner = box.deflate(unit * 0.06);
    for (final (depth, area, spot, up) in [
      (trigger.release, box.topLeft & Size(box.width, half), inner.topLeft & Size(inner.width, inner.height / 2), true),
      (
        trigger.press,
        box.centerLeft & Size(box.width, half),
        inner.centerLeft & Size(inner.width, inner.height / 2),
        false,
      ),
    ]) {
      if (depth == null) continue;
      if (colored) {
        canvas
          ..save()
          ..clipRect(area)
          ..drawRRect(shape, Paint()..color = _tint(depth))
          ..restore();
      }
      // An arrow says which way the key moves. On a wide key it stays next to the number.
      final arrow = unit * 0.14;
      final line = Rect.fromCenter(center: spot.center, width: min(spot.width, unit * 0.8), height: spot.height);
      _arrow(canvas, Offset(line.left + arrow, line.center.dy), arrow, up: up);
      _text(
        canvas,
        Rect.fromLTRB(line.left + arrow * 1.5, line.top, line.right, line.bottom),
        formatDepth(depth),
        _colors.onSurface,
        scale: 0.28,
      );
    }
  }

  void _arrow(Canvas canvas, Offset center, double size, {required bool up}) {
    final tip = up ? -size / 2 : size / 2;
    canvas.drawPath(
      Path()
        ..moveTo(center.dx - size / 2, center.dy - tip)
        ..lineTo(center.dx + size / 2, center.dy - tip)
        ..lineTo(center.dx, center.dy + tip)
        ..close(),
      Paint()..color = _colors.onSurfaceVariant,
    );
  }

  /// The shallower, the stronger.
  Color _tint(double depth) {
    final t = ((depth - 0.1) / 3.9).clamp(0.0, 1.0);
    return _colors.primaryContainer.withValues(alpha: 0.95 - 0.7 * t);
  }

  /// Centers [label] in [box], smaller if it wouldn't fit. Two symbols of a key stand above each other.
  void _text(Canvas canvas, Rect box, String label, Color color, {double? scale, FontWeight? weight}) {
    final flat = label.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (flat.isEmpty) return;
    final short = _short[flat];
    final text = short ?? label.trim();
    final stacked = text.contains('\n');
    TextPainter layOut(double size) => TextPainter(
      text: TextSpan(
        text: text,
        style: theme.textTheme.labelMedium!.copyWith(
          color: color,
          fontSize: size,
          fontWeight: weight,
          height: 1.15,
          letterSpacing: 0,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();

    final size =
        unit *
        (scale ??
            (stacked
                ? 0.26
                : text.length > 2
                ? 0.27
                : 0.34));
    var painter = layOut(size);
    final room = box.width - unit * 0.12;
    if (painter.width > room) {
      final smaller = size * room / painter.width;
      painter.dispose();
      painter = layOut(smaller);
    }
    painter
      ..paint(canvas, box.center - Offset(painter.width / 2, painter.height / 2))
      ..dispose();
  }

  @override
  bool shouldRepaint(_KeyboardPainter oldDelegate) =>
      oldDelegate.keys != keys ||
      oldDelegate.layout != layout ||
      oldDelegate.mode != mode ||
      oldDelegate.unit != unit ||
      oldDelegate.theme != theme;
}
