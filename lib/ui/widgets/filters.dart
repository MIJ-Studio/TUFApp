import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/search_models.dart';
import 'common.dart';
import 'difficulty_slider.dart';
import 'motion.dart';
import 'smooth_scroll.dart';

/// The card a list page's filter button opens: the difficulty section (if the page has one) on top,
/// the other filters side by side below it, and the reset button at the end.
class FilterCard extends StatelessWidget {
  const FilterCard({super.key, this.difficulty, required this.options, required this.active, required this.onReset});

  final Widget? difficulty;

  /// [FilterOption]s and [FilterPicker]s.
  final List<Widget> options;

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
          if (difficulty case final section?) ...[section, const Divider(height: 32)],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 16,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 24,
                  runSpacing: 16,
                  // Pickers have no label above them, so they line up with the choices next to them.
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: options,
                ),
              ),
              TextButton.icon(
                onPressed: active ? onReset : null,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.resetFilters),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// One filter with a few exclusive values, shown as a labeled segmented button.
class FilterOption<T> extends StatelessWidget {
  const FilterOption({
    super.key,
    required this.label,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final List<T> values;
  final String Function(T value) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      SegmentedButton<T>(
        showSelectedIcon: false,
        segments: [for (final value in values) ButtonSegment(value: value, label: Text(labelOf(value)))],
        selected: {selected},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    ],
  );
}

/// Difficulty filter of the level and pass lists: the P1–U20 slider, the Q slider once Q is included,
/// and a picker for the other special difficulties.
class DifficultyFilterSection extends StatelessWidget {
  const DifficultyFilterSection({super.key, required this.choice, required this.catalog});

  final DifficultyChoice choice;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) {
    final groups = catalog.specialGroups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: _Heading(title: l10n.difficulty, description: l10n.dragTheSliderTo),
            ),
            if (groups.isNotEmpty)
              FilterPicker<String>(
                label: l10n.specialDifficulties,
                description: l10n.selectedDifficultiesAreShown,
                groups: [
                  for (final group in groups)
                    (
                      title: groups.length > 1 ? group.title : null,
                      items: [for (final d in group.items) (value: d.name, name: d.name, icon: d.icon)],
                    ),
                ],
                selected: choice.selectedSpecials,
                onToggle: choice.toggleSpecial,
                onClear: choice.toggleAllSpecials,
                onSelectAll: choice.toggleAllSpecials,
                alignEnd: true,
              ),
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
        if (catalog.q.isNotEmpty)
          Reveal(
            visible: choice.includeQ,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DifficultySlider(
                difficulties: catalog.q,
                lower: choice.qLower ?? 0,
                upper: choice.qUpper ?? catalog.q.length - 1,
                onChanged: choice.setQRange,
              ),
            ),
          ),
      ],
    );
  }
}

typedef PickerItem<T> = ({T value, String name, String? icon});
typedef PickerGroup<T> = ({String? title, List<PickerItem<T>> items});

/// Button that opens a panel to pick any number of items, and shows how many are picked.
class FilterPicker<T> extends StatelessWidget {
  const FilterPicker({
    super.key,
    required this.label,
    required this.description,
    required this.groups,
    required this.selected,
    required this.onToggle,
    required this.onClear,
    this.onSelectAll,
    this.matchAll = false,
    this.onMatchAllChanged,
    this.alignEnd = false,
  });

  /// Picker for tags or curation types. Disabled while [catalog] couldn't be loaded.
  static FilterPicker<int> facet({
    required String label,
    required String description,
    required FacetCatalog? catalog,
    required Set<int> selected,
    required ValueChanged<int> onToggle,
    required VoidCallback onClear,
    required bool matchAll,
    required ValueChanged<bool> onMatchAllChanged,
  }) => FilterPicker<int>(
    label: label,
    description: description,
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

  final String label;
  final String description;
  final List<PickerGroup<T>> groups;
  final Set<T> selected;
  final ValueChanged<T> onToggle;
  final VoidCallback onClear;

  /// Offered while nothing is picked. For short lists.
  final VoidCallback? onSelectAll;

  /// Whether results must have all picked items rather than any. Can't be chosen without [onMatchAllChanged].
  final bool matchAll;
  final ValueChanged<bool>? onMatchAllChanged;

  /// Lines the panel up with the button's right edge instead of the left one. For buttons on the right.
  final bool alignEnd;

  static const _width = 168.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _width,
    child: MenuAnchor(
      alignmentOffset: Offset(alignEnd ? _width - _PickerPanelState._outerWidth : 0, 4),
      menuChildren: [_PickerPanel(picker: this)],
      builder: (context, controller, _) => OutlinedButton(
        onPressed: groups.isEmpty ? null : () => controller.isOpen ? controller.close() : controller.open(),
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
              turns: controller.isOpen ? 0.5 : 0,
              duration: Motion.medium,
              curve: Motion.curve,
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
  static const _padding = 16.0;
  static const _outerWidth = _width + _padding * 2;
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
      padding: const EdgeInsets.fromLTRB(_padding, 12, _padding, 8),
      child: SizedBox(
        width: _width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _Heading(title: picker.label, description: picker.description),
                ),
                TextButton(
                  onPressed: selectAll ?? (picker.selected.isEmpty ? null : picker.onClear),
                  child: Text(selectAll != null ? l10n.selectAll : l10n.clearSelection),
                ),
              ],
            ),
            if (picker.onMatchAllChanged case final onChanged?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: false, label: Text(l10n.matchAny)),
                    ButtonSegment(value: true, label: Text(l10n.matchAll)),
                  ],
                  selected: {picker.matchAll},
                  onSelectionChanged: (value) => onChanged(value.first),
                ),
              ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: min(_maxListHeight, MediaQuery.sizeOf(context).height * 0.34)),
              child: SmoothScrollbar(
                controller: _scroll,
                builder: (context, behavior) => ScrollConfiguration(
                  behavior: behavior,
                  // Not a ListView: menus measure their content, which lazy lists don't support.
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

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        Text(description, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
