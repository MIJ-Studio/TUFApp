import 'package:material_ui/material_ui.dart';

import 'menu.dart';

/// A button showing the current order, with a menu to choose another.
class SortButton<T> extends StatelessWidget {
  const SortButton({super.key, required this.labels, required this.selected, required this.onChanged});

  /// Every choice in menu order.
  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupAnchor(
    matchWidth: true,
    children: [
      for (final MapEntry(key: sort, value: label) in labels.entries)
        MenuRow(label: label, selected: sort == selected, onSelected: () => onChanged(sort)),
    ],
    builder: (context, open, toggle) =>
        OutlinedButton.icon(onPressed: toggle, icon: const Icon(Icons.sort), label: Text(labels[selected]!)),
  );
}
