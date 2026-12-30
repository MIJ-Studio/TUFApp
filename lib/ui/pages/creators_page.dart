import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/browse.dart';
import '../../core/models/facet.dart';
import '../../core/models/profile.dart';
import '../../core/profile_stats.dart';
import '../widgets/common.dart';
import '../widgets/connected_buttons.dart';
import '../widgets/filters.dart';
import '../widgets/labels.dart';
import '../widgets/motion.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/stellar_icon.dart';
import 'browse_page.dart';
import 'profile/creator_profile_page.dart';
import 'profile/profile_header.dart';
import 'profile/profile_navigation.dart';
import '../widgets/profile_avatar.dart';

/// Creators page: people who make levels (the website's /creators).
class CreatorsPage extends StatelessWidget {
  const CreatorsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final creators = app.creators;
    return ListenableBuilder(
      listenable: Listenable.merge([creators, app.levels]),
      builder: (context, _) => BrowsePage<CreatorListEntry>(
        list: creators,
        title: l10n.creators,
        toolbar: _Toolbar(creators: creators),
        filter: Reveal(
          visible: creators.filterOpen,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _CreatorFilters(creators: creators, curations: app.levels.curationCatalog),
          ),
        ),
        filterSummary: ActiveFilterStrip(
          chips: creators.filterOpen ? const [] : _creatorFilterChips(creators, app.levels.curationCatalog),
          onReset: creators.resetFilters,
        ),
        countText: (total) => l10n.creatorCount(total),
        itemKey: (creator) => creator.id,
        itemHeight: CreatorRow.heightOf(context),
        itemBuilder: (context, creator, index) => CreatorRow(creator: creator, sort: creators.sort),
        emptyTitle: l10n.noCreatorsFound,
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.creators});

  final CreatorsController creators;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: BrowseSearchBar(
            initialText: creators.query,
            hint: l10n.searchByCreatorName,
            onChanged: creators.setQuery,
          ),
        ),
        const SizedBox(width: 12),
        SortMenu<CreatorSort>(
          values: CreatorSort.values,
          labelOf: (sort) => sort.label,
          selected: creators.sort,
          onChanged: creators.setSort,
          width: 220,
        ),
        const SizedBox(width: 8),
        OrderButton(descending: creators.descending, onPressed: creators.toggleOrder),
        const SizedBox(width: 8),
        FilterButton(
          open: creators.filterOpen,
          count: creators.activeFilterCount,
          onPressed: creators.toggleFilterOpen,
        ),
      ],
    );
  }
}

List<ActiveFilterChip> _creatorFilterChips(CreatorsController creators, FacetCatalog? curations) => [
  if (creators.verification case final status?)
    (label: status.label, onRemove: () => creators.setVerification(null)),
  if (curations != null)
    for (final item in curations.resolve(creators.curationTypeIds))
      (label: item.name, onRemove: () => creators.toggleCuration(item.id)),
];

class _CreatorFilters extends StatelessWidget {
  const _CreatorFilters({required this.creators, required this.curations});

  final CreatorsController creators;
  final FacetCatalog? curations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = curations?.groups ?? const <FacetGroup>[];
    return FilterCard(
      active: creators.activeFilterCount > 0,
      onReset: creators.resetFilters,
      children: [
        FilterOption<CreatorVerification?>(
          label: l10n.verificationStatus,
          values: const [null, ...CreatorVerification.values],
          labelOf: (value) => value?.label ?? l10n.allStatuses,
          selected: creators.verification,
          onChanged: creators.setVerification,
        ),
        if (groups.isNotEmpty) ...[
          const Divider(height: 32),
          Row(
            children: [
              Expanded(child: FilterHeading(l10n.curationTypes)),
              ConnectedButtons<bool>(
                choices: [
                  ConnectedChoice(false, label: l10n.matchAny),
                  ConnectedChoice(true, label: l10n.matchAll),
                ],
                selected: creators.curationsMatchAll,
                onChanged: creators.setCurationsMatchAll,
              ),
            ],
          ),
          for (final group in groups) ...[
            const SizedBox(height: 12),
            Text(group.title, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final type in group.items)
                  FilterChip(
                    avatar: NetworkIcon(type.icon, size: 18),
                    label: Text(type.name),
                    selected: creators.curationTypeIds.contains(type.id),
                    onSelected: (_) => creators.toggleCuration(type.id),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

/// One creator row (the website's CreatorCard): avatar, name and verification, account, curation icons,
/// the sort value (emphasized) and clear/like counts. Tapping opens the creator page.
class CreatorRow extends StatelessWidget {
  const CreatorRow({super.key, required this.creator, required this.sort});

  final CreatorListEntry creator;
  final CreatorSort sort;

  /// Fixed width for the curation icons so the columns to the right line up regardless of how many there are.
  static const _slotSize = 28.0;
  static const _maxSlots = 5;
  static const _slotsWidth = _maxSlots * (_slotSize + 4) + (_maxSlots - 1) * 6;

  /// Below this inner card width the curation icons are hidden (keeping roughly 200px for the name).
  static const _slotsMinWidth = 960.0;

  /// When sorted by name the name is already visible, so the level count is emphasized (as on the website).
  static CreatorSort primaryFor(CreatorSort sort) => sort == CreatorSort.name ? CreatorSort.chartsTotal : sort;

  /// Values shown next to the emphasized one: clears and likes, minus the emphasized key (as on the website).
  static List<CreatorSort> secondaryFor(CreatorSort sort) =>
      [CreatorSort.totalChartClears, CreatorSort.totalChartLikes].where((key) => key != primaryFor(sort)).toList();

  static const _padding = 10.0;

  /// Height of a whole row.
  static double heightOf(BuildContext context) => LabeledValue.heightOf(context) + _padding * 2;

  Widget _value(CreatorSort key, {bool emphasized = false}) =>
      LabeledValue(label: key.label, value: formatNumber(creator.count(key)), emphasized: emphasized);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final slots = curationIconSlots(
      creator.curationTypeCounts,
      creator.displayCurationTypeIds,
      AppScope.of(context).levels.curationCatalog,
    ).take(_maxSlots).toList();
    final handle = creator.handle;

    return HoverCard(
      onTap: () => ProfileNavigation.openCreator(context, creator.id),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: _padding),
      // In narrow windows, drop the curation icons so the name column doesn't get too narrow.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showSlots = constraints.maxWidth >= _slotsMinWidth;
          return Row(
            children: [
              ProfileAvatar(avatar: creator.avatar, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: SlideOverflow(child: slidingText(creator.name, style: theme.textTheme.titleSmall)),
                        ),
                        if (creator.stellarIcon case final icon?) ...[
                          const SizedBox(width: 8),
                          StellarIcon(icon, size: 16),
                        ],
                        const SizedBox(width: 8),
                        VerificationBadge(
                          label: creator.verification.label,
                          color: CreatorProfilePage.verificationColor(creator.verification),
                        ),
                      ],
                    ),
                    Text(
                      [handle == null ? l10n.noLinkedAccount : '@$handle', 'ID ${creator.id}'].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              if (showSlots) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: _slotsWidth,
                  child: Row(
                    spacing: 6,
                    children: [for (final slot in slots) IconSlotView(slot: slot, size: _slotSize)],
                  ),
                ),
              ],
              const SizedBox(width: 12),
              SizedBox(width: 168, child: _value(primaryFor(sort), emphasized: true)),
              for (final key in secondaryFor(sort)) SizedBox(width: 132, child: _value(key)),
            ],
          );
        },
      ),
    );
  }
}
