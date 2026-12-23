import 'package:material_ui/material_ui.dart';

import 'hover_tip.dart';
import '../theme.dart';

// The app's small labels, so the same kind of information looks the same everywhere:
//
// - InfoChip: a small fact next to other content: a category or status (WF, key count, game version,
//   verification, score contribution, "update available", a count, a judgement strip) or a number with its
//   icon (time, tiles, BPM, clears, likes), like the website. One size and shape everywhere.
// - LabeledValue: a value under its label, in the columns of a list row (leaderboard, creators).
// - ValueBox: the one emphasized value of a row or a record (the value a list is sorted by, a rank, a record).

/// Small label for a category, status or number. Always [height] tall with the Material 3 small shape.
///
/// Neutral by default; with [color] the text takes that color on a faint tint of it, for labels that carry
/// meaning (allowed/declined, what a pass adds to the ranked score, an available update).
class InfoChip extends StatelessWidget {
  const InfoChip({super.key, this.label, this.child, this.color, this.tip, this.icon, this.trailingIcon});

  static const height = 20.0;
  static const _radius = Corners.small;
  static const _padding = EdgeInsets.symmetric(horizontal: 8);

  final String? label;

  /// Content instead of [label] (several colored numbers, an icon and text, ...).
  final Widget? child;

  final Color? color;

  /// Shown on hover and keyboard focus.
  final String? tip;

  /// Small icon before the content (what a number counts: time, tiles, clears, ...).
  final IconData? icon;

  /// Small icon after the content (an info mark when there is more on hover).
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = color;
    final foreground = tint ?? theme.colorScheme.onSurfaceVariant;

    // No `alignment` here: a Container with one fills all the width it may take (a whole Wrap line).
    final chip = Container(
      height: height,
      padding: _padding,
      decoration: BoxDecoration(
        color: tint?.withValues(alpha: 0.15) ?? theme.colorScheme.surfaceContainerHighest,
        borderRadius: _radius,
      ),
      child: DefaultTextStyle.merge(
        style: (tint == null ? theme.textTheme.labelMedium : theme.textTheme.labelMediumEmphasized)?.copyWith(
          color: foreground,
        ),
        maxLines: 1,
        softWrap: false,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 4,
          children: [
            if (icon case final icon?) Icon(icon, size: 14, color: foreground),
            child ?? Text(label ?? ''),
            if (trailingIcon case final icon?) Icon(icon, size: 14, color: foreground),
          ],
        ),
      ),
    );
    final message = tip;
    return message == null ? chip : HoverTip(message: message, child: chip);
  }
}

/// Height of one line of text in [style], a font size and height of the app's text theme.
double lineHeightOf(BuildContext context, TextStyle style) =>
    // Text lines are whole pixels.
    (MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!).roundToDouble();

/// One line of text exactly [lineHeightOf] tall. Mixing scripts, whose glyphs come from different fonts, can make a
/// line a pixel taller, which rows with a known height have no room for.
class FixedLine extends StatelessWidget {
  const FixedLine({super.key, required this.style, required this.child});

  final TextStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(height: lineHeightOf(context, style), child: child);
}

/// A line of text as tall as its style says, also when it mixes scripts (see [FixedLine]). Unlike there the letters of
/// every such line stand at the same height, for lines that are compared: next to each other, or on pages one switches
/// between.
class EvenText extends StatelessWidget {
  const EvenText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: style,
    strutStyle: switch (style) {
      final style? => StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      null => null,
    },
  );
}

/// A value under its label, in a column of a list row. The value the list is sorted by is [emphasized].
class LabeledValue extends StatelessWidget {
  const LabeledValue({super.key, required this.label, this.value = '', this.icon, this.emphasized = false});

  final String label;
  final String value;

  /// Shown before the value (a difficulty icon), no taller than the text.
  final Widget? icon;
  final bool emphasized;

  static const _boxPadding = 6.0;

  /// Height of an emphasized value, the tallest thing in the rows that use it.
  static double heightOf(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return lineHeightOf(context, theme.labelSmall!) + lineHeightOf(context, theme.titleSmall!) + _boxPadding * 2;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = Text(
      value,
      maxLines: 1,
      softWrap: false,
      style: emphasized
          ? theme.textTheme.titleSmall?.copyWith(color: colors.onSecondaryContainer)
          : theme.textTheme.bodyMedium,
    );
    final line = FixedLine(
      style: theme.textTheme.titleSmall!,
      child: icon == null ? text : Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [icon!, text]),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FixedLine(
          style: theme.textTheme.labelSmall!,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: emphasized ? colors.onSecondaryContainer.withValues(alpha: 0.8) : colors.onSurfaceVariant,
            ),
          ),
        ),
        line,
      ],
    );
    return emphasized ? ValueBox(child: content) : Padding(padding: const EdgeInsets.only(left: 12), child: content);
  }
}

/// The emphasized value of a row or a record: the value a list is sorted by, a rank, a record holder.
class ValueBox extends StatelessWidget {
  const ValueBox({super.key, required this.child, this.constraints});

  final Widget child;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: LabeledValue._boxPadding),
    constraints: constraints,
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: Corners.small),
    child: child,
  );
}
