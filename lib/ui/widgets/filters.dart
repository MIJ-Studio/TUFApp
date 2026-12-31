import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/search_models.dart';
import 'common.dart';
import 'connected_buttons.dart';
import 'difficulty_slider.dart';
import 'labels.dart';
import 'menu.dart';
import 'motion.dart';
import 'slide_overflow.dart';
import 'smooth_scroll.dart';
import '../theme.dart';

/// The card a list page's filter button opens, with the reset button at the bottom.
class FilterCard extends StatelessWidget {
  const FilterCard({super.key, required this.children, required this.active, required this.onReset});

  final List<Widget> children;

  /// Whether any filter is in use. Without one there is nothing to reset.
  final bool active;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...children,
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: active ? onReset : null,
              icon: const Icon(Icons.refresh),
              label: Text(l10n.resetFilters),
            ),
          ),
        ],
      ),
    ),
  );
}

/// One filter with a few exclusive values, shown as a labeled group of buttons.
class FilterOption<T> extends StatelessWidget {
  const FilterOption({
    super.key,
    required this.label,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });

  final String label;
  final List<T> values;
  final String Function(T value) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Fills the available width.
  final bool expand;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: expand ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
    spacing: 8,
    children: [
      EvenText(label, style: Theme.of(context).textTheme.labelLarge),
      ConnectedButtons<T>(
        expand: expand,
        choices: [for (final value in values) ConnectedChoice(value, label: labelOf(value))],
        selected: selected,
        onChanged: onChanged,
      ),
    ],
  );
}

/// Top of a difficulty filter: the P1–U20 slider and the switch that includes Q difficulties.
class DifficultyFilterHeader extends StatelessWidget {
  const DifficultyFilterHeader({super.key, required this.choice, required this.catalog});

  final DifficultyChoice choice;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: FilterHeading(l10n.difficulty)),
          if (catalog.q.isNotEmpty)
            FilterChip(
              avatar: NetworkIcon(catalog.qIcon, size: 18),
              label: Text(l10n.includeQDifficulties),
              selected: choice.includeQ,
              onSelected: choice.setIncludeQ,
            ),
        ],
      ),
      const SizedBox(height: 12),
      DifficultySlider(
        difficulties: catalog.pgu,
        lower: choice.pguLower ?? 0,
        upper: choice.pguUpper ?? catalog.pgu.length - 1,
        onChanged: choice.setPguRange,
      ),
    ],
  );
}

/// Slider for the Q range, which opens once Q is included.
class QDifficultySlider extends StatelessWidget {
  const QDifficultySlider({super.key, required this.choice, required this.catalog});

  final DifficultyChoice choice;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) => Reveal(
    visible: choice.includeQ && catalog.q.isNotEmpty,
    child: DifficultySlider(
      difficulties: catalog.q,
      lower: choice.qLower ?? 0,
      upper: choice.qUpper ?? catalog.q.length - 1,
      onChanged: choice.setQRange,
    ),
  );
}

typedef PickerItem<T> = ({T value, String name, String? icon});
typedef PickerGroup<T> = ({String? title, List<PickerItem<T>> items});

/// Button that opens a panel to pick any number of items, and shows how many are picked.
class FilterPicker<T> extends StatelessWidget {
  const FilterPicker({
    super.key,
    required this.label,
    required this.groups,
    required this.selected,
    required this.onToggle,
    required this.onClear,
    this.onSelectAll,
    this.matchAll = false,
    this.onMatchAllChanged,
  });

  /// Picker for tags or curation types. Disabled while [catalog] couldn't be loaded.
  static FilterPicker<int> facet({
    required String label,
    required FacetCatalog? catalog,
    required Set<int> selected,
    required ValueChanged<int> onToggle,
    required VoidCallback onClear,
    required bool matchAll,
    required ValueChanged<bool> onMatchAllChanged,
  }) => FilterPicker<int>(
    label: label,
    groups: [
      for (final group in catalog?.groups ?? const <FacetGroup>[])
        (
          title: group.title,
          items: [for (final item in group.items) (value: item.id, name: item.name, icon: item.icon)],
        ),
    ],
    selected: selected,
    onToggle: onToggle,
    onClear: onClear,
    matchAll: matchAll,
    onMatchAllChanged: onMatchAllChanged,
  );

  /// Picker for the special difficulties of a list.
  static FilterPicker<String> specials({required DifficultyChoice choice, required DifficultyCatalog catalog}) =>
      FilterPicker<String>(
        label: l10n.specialDifficulties,
        groups: [
          for (final group in catalog.specialGroups)
            (title: group.title, items: [for (final d in group.items) (value: d.name, name: d.name, icon: d.icon)]),
        ],
        selected: choice.selectedSpecials,
        onToggle: choice.toggleSpecial,
        onClear: choice.toggleAllSpecials,
        onSelectAll: choice.toggleAllSpecials,
      );

  final String label;
  final List<PickerGroup<T>> groups;
  final Set<T> selected;
  final ValueChanged<T> onToggle;
  final VoidCallback onClear;

  /// Offered while nothing is picked. For short lists.
  final VoidCallback? onSelectAll;

  /// Whether results must have all picked items rather than any. Can't be chosen without [onMatchAllChanged].
  final bool matchAll;
  final ValueChanged<bool>? onMatchAllChanged;

  static const _width = 168.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _width,
    child: PopupAnchor.panel(
      panel: _PickerPanel(picker: this),
      builder: (context, open, toggle) => OutlinedButton(
        onPressed: groups.isEmpty ? null : toggle,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(40),
          padding: const EdgeInsets.only(left: 16, right: 8),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
            AnimatedSize(
              duration: Motion.medium,
              curve: Motion.curve,
              child: selected.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Badge(label: Text('${selected.length}')),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: Motion.spring.duration,
              curve: Motion.spring,
              child: const Icon(Icons.arrow_drop_down),
            ),
          ],
        ),
      ),
    ),
  );
}

/// What a [FilterPicker] opens. The heading stays in place while a long list scrolls.
class _PickerPanel<T> extends StatefulWidget {
  const _PickerPanel({required this.picker});

  final FilterPicker<T> picker;

  @override
  State<_PickerPanel<T>> createState() => _PickerPanelState<T>();
}

class _PickerPanelState<T> extends State<_PickerPanel<T>> {
  static const _width = 480.0;
  static const _maxListHeight = 360.0;

  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picker = widget.picker;
    final selectAll = picker.selected.isEmpty ? picker.onSelectAll : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: SizedBox(
        width: _width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: FilterHeading(picker.label)),
                TextButton(
                  onPressed: selectAll ?? (picker.selected.isEmpty ? null : picker.onClear),
                  child: Text(selectAll != null ? l10n.selectAll : l10n.clearSelection),
                ),
              ],
            ),
            if (picker.onMatchAllChanged case final onChanged?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ConnectedButtons<bool>(
                  choices: [
                    ConnectedChoice(false, label: l10n.matchAny),
                    ConnectedChoice(true, label: l10n.matchAll),
                  ],
                  selected: picker.matchAll,
                  onChanged: onChanged,
                ),
              ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: min(_maxListHeight, MediaQuery.sizeOf(context).height * 0.34)),
              child: SmoothScrollbar(
                controller: _scroll,
                builder: (context, behavior) => ScrollConfiguration(
                  behavior: behavior,
                  // Not a ListView: the panel is only as tall as its content.
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SizedBox(
                      width: _width,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [for (final group in picker.groups) _group(context, group)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _group(BuildContext context, PickerGroup<T> group) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      if (group.title case final title?) Text(title, style: Theme.of(context).textTheme.labelLarge),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final item in group.items)
            FilterChip(
              avatar: NetworkIcon(item.icon, size: 18),
              label: Text(item.name),
              selected: widget.picker.selected.contains(item.value),
              onSelected: (_) => widget.picker.onToggle(item.value),
            ),
        ],
      ),
    ],
  );
}

/// Title of a filter section with a line explaining it.
class FilterHeading extends StatelessWidget {
  const FilterHeading(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Text(title, style: Theme.of(context).textTheme.titleMedium);
}

/// One active filter pill shown inline on the result-count row when the filter card is collapsed.
typedef ActiveFilterChip = ({String label, VoidCallback onRemove});

/// Difficulty chips shared by the levels and clears pages.
List<ActiveFilterChip> difficultyFilterChips(DifficultyChoice choice, DifficultyCatalog catalog) {
  final pgu = catalog.pgu;
  final q = catalog.q;
  final pguLower = choice.pguLower;
  final pguUpper = choice.pguUpper;
  final qLower = choice.qLower;
  final qUpper = choice.qUpper;
  final qNarrowed = q.isNotEmpty && qLower != null && qUpper != null && (qLower != 0 || qUpper != q.length - 1);
  return [
    if (pgu.isNotEmpty && pguLower != null && pguUpper != null && (pguLower != 0 || pguUpper != pgu.length - 1))
      (
        label: pguLower == pguUpper
            ? pgu[pguLower].shortName
            : '${pgu[pguLower].shortName} – ${pgu[pguUpper].shortName}',
        onRemove: () => choice.setPguRange(0, pgu.length - 1),
      ),
    if (choice.includeQ)
      (
        label: qNarrowed
            ? (qLower == qUpper ? 'Q: ${q[qLower].shortName}' : 'Q: ${q[qLower].shortName} – ${q[qUpper].shortName}')
            : l10n.includeQDifficulties,
        onRemove: () => choice.setIncludeQ(false),
      ),
    for (final name in choice.selectedSpecials)
      (label: catalog.named(name)?.shortName ?? name, onRemove: () => choice.toggleSpecial(name)),
  ];
}

/// Compact single-line strip of active filter chips shown beside [ResultCount] while the filter card is collapsed.
class ActiveFilterStrip extends StatelessWidget {
  const ActiveFilterStrip({super.key, required this.chips, required this.onReset});

  final List<ActiveFilterChip> chips;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return FadeSwitcher(
      alignment: Alignment.centerLeft,
      duration: Motion.fast,
      child: chips.isEmpty
          ? const SizedBox.shrink(key: ValueKey('empty'))
          : SlideOverflow(
              key: const ValueKey('chips'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  for (final chip in chips)
                    _CompactFilterPill(label: chip.label, onTap: chip.onRemove),
                  Material(
                    color: Colors.transparent,
                    borderRadius: Corners.small,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onReset,
                      child: Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        alignment: Alignment.center,
                        child: Text(
                          l10n.resetFilters,
                          style: theme.textTheme.labelMedium?.copyWith(color: colors.primary),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _CompactFilterPill extends StatelessWidget {
  const _CompactFilterPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: Corners.small,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 26,
          padding: const EdgeInsets.fromLTRB(10, 0, 6, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Text(label, style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant)),
              Icon(Icons.close, size: 14, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
