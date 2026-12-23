import 'package:material_ui/material_ui.dart';

/// A button showing the current order, with a menu to choose another.
class SortButton<T> extends StatelessWidget {
  const SortButton({super.key, required this.labels, required this.selected, required this.onChanged});

  /// Every choice in menu order.
  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final MapEntry(key: sort, value: label) in labels.entries)
        MenuItemButton(
          leadingIcon: Icon(sort == selected ? Icons.check : null),
          onPressed: () => onChanged(sort),
          child: Text(label),
        ),
    ],
    builder: (context, controller, _) => OutlinedButton.icon(
      onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      icon: const Icon(Icons.sort),
      label: Text(labels[selected]!),
    ),
  );
}
