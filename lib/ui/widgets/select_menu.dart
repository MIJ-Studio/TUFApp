import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'menu.dart';
import 'motion.dart';

/// A field showing the current choice, with a menu to pick another.
///
/// [DropdownMenu] is a text field to search in: it shows a text cursor, stays marked after choosing, and its menu
/// disappears without an animation.
class SelectMenu<T> extends StatelessWidget {
  const SelectMenu({
    super.key,
    required this.choices,
    required this.selected,
    required this.onChanged,
    required this.width,
    this.label,
  });

  /// Every choice with its text, in menu order.
  final List<(T, String)> choices;
  final T selected;
  final ValueChanged<T> onChanged;
  final double width;

  /// Written on the outline. Without it the field is filled instead of outlined, for places that say what is chosen
  /// next to it.
  final String? label;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: PopupAnchor(
      matchWidth: true,
      builder: (context, open, toggle) => _Field(
        label: label,
        text: choices.where((choice) => choice.$1 == selected).firstOrNull?.$2 ?? '',
        open: open,
        onTap: toggle,
      ),
      children: [
        for (final (value, text) in choices)
          MenuRow(label: text, selected: value == selected, onSelected: () => onChanged(value)),
      ],
    ),
  );
}

class _Field extends StatefulWidget {
  const _Field({required this.label, required this.text, required this.open, required this.onTap});

  final String? label;
  final String text;
  final bool open;
  final VoidCallback onTap;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final filled = widget.label == null;
    return Semantics(
      button: true,
      expanded: widget.open,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (hovered) => setState(() => _hovered = hovered),
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
        // Space sends ActivateIntent and Enter sends ButtonActivateIntent.
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(onInvoke: (_) => widget.onTap()),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            height: filled ? 40 : 48,
            child: InputDecorator(
              isFocused: widget.open || _focused,
              isHovering: _hovered,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                labelText: widget.label,
                filled: filled,
                fillColor: colors.surfaceContainerHighest,
                isDense: true,
                visualDensity: VisualDensity.standard,
                // Puts the text right above the texts of the open menu; the outline adds 4.
                contentPadding: EdgeInsets.fromLTRB(12, filled ? 8 : 12, 0, filled ? 8 : 12),
                border: filled
                    ? const OutlineInputBorder(borderRadius: Corners.medium, borderSide: BorderSide.none)
                    : const OutlineInputBorder(),
                suffixIconConstraints: const BoxConstraints.tightFor(width: 40),
                suffixIcon: AnimatedRotation(
                  turns: widget.open ? 0.5 : 0,
                  duration: Motion.spring.duration,
                  curve: Motion.spring,
                  child: const Icon(Icons.arrow_drop_down),
                ),
              ),
              child: Text(
                widget.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
