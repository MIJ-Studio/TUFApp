import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../theme.dart';
import 'motion.dart';

/// What a page offers in its bottom right corner.
typedef CornerAction = ({IconData icon, String label, VoidCallback onPressed});

/// The page's own action in the bottom right corner, which the button back to the top grows out of.
///
/// The new part opens on the left, so the action never moves away from under the mouse.
class CornerButton extends StatelessWidget {
  const CornerButton({super.key, required this.action, required this.showToTop, required this.onToTop});

  final CornerAction action;
  final bool showToTop;
  final VoidCallback onToTop;

  // Same size, shape, colors and shadow as the plain button back to the top (a small FloatingActionButton).
  static const height = 40.0;

  /// Room to leave under a page's content so the button doesn't cover its end.
  static const clearance = height + 48;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: 6,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: Corners.medium),
      child: SizedBox(
        height: height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          // Both parts light up over their full height.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TweenAnimationBuilder(
              tween: Tween<double>(end: showToTop ? 1 : 0),
              duration: Motion.slowSpring.duration,
              curve: Motion.slowSpring,
              builder: (context, open, _) => open <= 0 ? const SizedBox.shrink() : _toTop(colors, open),
            ),
            InkWell(
              onTap: action.onPressed,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(action.icon, size: 20, color: colors.primary),
                    Text(action.label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: colors.primary)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// [open] goes from 0 (closed) to 1 and a little past it: the arrow rises into place while its part gets wider.
  Widget _toTop(ColorScheme colors, double open) => IgnorePointer(
    ignoring: !showToTop,
    // Home does the same from the keyboard, and focus must not stay on a button that disappears.
    child: ExcludeFocus(
      child: ClipRect(
        child: Align(
          alignment: Alignment.centerRight,
          widthFactor: open,
          child: Tooltip(
            message: l10n.backToTop,
            child: InkWell(
              onTap: onToTop,
              child: Container(
                width: height,
                height: height,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: colors.outlineVariant)),
                ),
                child: Opacity(
                  opacity: min(open, 1),
                  child: Transform.translate(
                    offset: Offset(0, 16 * (1 - open)),
                    child: Icon(Icons.arrow_upward, color: colors.primary),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
