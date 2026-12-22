import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// One choice of [ConnectedButtons]: a label, or an icon with a tooltip.
class ConnectedChoice<T> {
  const ConnectedChoice(this.value, {this.label, this.icon, this.tooltip}) : assert((label == null) != (icon == null));

  final T value;
  final String? label;
  final IconData? icon;
  final String? tooltip;
}

/// A Material 3 Expressive connected button group, which replaces the segmented button: one of a few choices is
/// selected, and its shape turns fully round while the others keep small corners towards their neighbors.
class ConnectedButtons<T> extends StatelessWidget {
  const ConnectedButtons({
    super.key,
    required this.choices,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });

  final List<ConnectedChoice<T>> choices;
  final T selected;

  /// Not called for the choice that is already selected.
  final ValueChanged<T> onChanged;

  /// Fills the available width with equally wide buttons.
  final bool expand;

  // The measurements of a small group in the Material 3 Expressive specification.
  static const _gap = 2.0;
  static const _round = Radius.circular(20);
  static const _inner = Radius.circular(8);
  static const _innerPressed = Radius.circular(4);

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
    spacing: _gap,
    children: [
      for (final (index, choice) in choices.indexed)
        Flexible(fit: expand ? FlexFit.tight : FlexFit.loose, child: _button(context, choice, index)),
    ],
  );

  Widget _button(BuildContext context, ConnectedChoice<T> choice, int index) {
    final isSelected = choice.value == selected;
    final colors = Theme.of(context).colorScheme;
    final style = toggleButtonStyle(colors, unselected: colors.surfaceContainerHighest).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
      // Equally wide buttons need the room for their labels more than for the padding.
      padding: expand ? const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)) : null,
      shape: WidgetStateProperty.resolveWith((states) {
        final inner = states.contains(WidgetState.pressed)
            ? _innerPressed
            : states.contains(WidgetState.selected)
            ? _round
            : _inner;
        return RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
            left: index == 0 ? _round : inner,
            right: index == choices.length - 1 ? _round : inner,
          ),
        );
      }),
    );
    final button = FilledButton.tonal(
      isSelected: isSelected,
      style: style,
      onPressed: () {
        if (!isSelected) onChanged(choice.value);
      },
      child: switch (choice.label) {
        // Shrinks a little in a small window instead of breaking into two lines.
        final label? => FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, softWrap: false)),
        null => Icon(choice.icon),
      },
    );
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        child: choice.tooltip == null ? button : Tooltip(message: choice.tooltip, child: button),
      ),
    );
  }
}
