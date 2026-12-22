import 'package:flutter/material.dart';

import '../../core/l10n.dart';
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

  static const height = 48.0;

  /// Room to leave under a page's content so the button doesn't cover its end.
  static const clearance = height + 40;

  // The website's Web ADOFAI button.
  static const _gradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF5339B2), Color(0xFF2F0565)],
  );
  static const _foreground = Colors.white;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      shadows: [BoxShadow(color: Color(0x73000000), blurRadius: 20, offset: Offset(0, 6))],
    ),
    child: Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.antiAlias,
      shape: const StadiumBorder(side: BorderSide(color: Color(0x2EFFFFFF))),
      child: Ink(
        decoration: const BoxDecoration(gradient: _gradient),
        height: height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TweenAnimationBuilder(
              tween: Tween<double>(end: showToTop ? 1 : 0),
              duration: Motion.slow,
              curve: Motion.curve,
              builder: (context, open, _) => open == 0 ? const SizedBox.shrink() : _toTop(open),
            ),
            InkWell(
              onTap: action.onPressed,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 20),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(action.icon, size: 20, color: _foreground),
                    Text(
                      action.label,
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(color: _foreground, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// [open] goes from 0 (closed) to 1: the arrow rises into place while its part gets wider.
  Widget _toTop(double open) => IgnorePointer(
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
                width: height + 4,
                height: height,
                padding: const EdgeInsets.only(left: 4),
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: Color(0x3DFFFFFF))),
                ),
                child: Opacity(
                  opacity: open,
                  child: Transform.translate(
                    offset: Offset(0, 16 * (1 - open)),
                    child: const Icon(Icons.arrow_upward, size: 20, color: _foreground),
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
