import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import 'motion.dart';

/// Selection bar rising from the bottom, drawn over the list so entries don't move.
class FloatingSelectionBar extends StatelessWidget {
  const FloatingSelectionBar({super.key, required this.visible, required this.child});

  /// Room to leave below a list so the bar doesn't cover the last row.
  static const space = 88.0;

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, 0.5),
      duration: Motion.spring.duration,
      curve: Motion.spring,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.fast,
        curve: Motion.standard,
        // Keep taps on the bar's empty space from reaching the "click empty space to deselect" handler behind it.
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: child),
      ),
    ),
  );
}

/// What is selected and what can be done with it.
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.label, required this.actions, required this.onDeselect});

  final String label;
  final List<Widget> actions;
  final VoidCallback onDeselect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 8,
      shadowColor: Colors.black,
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline, color: theme.colorScheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSecondaryContainer),
              ),
            ),
            for (final action in actions) ...[action, const SizedBox(width: 4)],
            TextButton(onPressed: onDeselect, child: Text(l10n.deselect)),
          ],
        ),
      ),
    );
  }
}
