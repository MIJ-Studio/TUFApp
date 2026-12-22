import 'package:flutter/material.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/browse.dart';
import '../../core/models/pass.dart';
import '../../core/models/profile.dart';
import '../../core/models/search_models.dart';
import '../widgets/common.dart';
import '../widgets/filters.dart';
import '../widgets/hover_tip.dart';
import '../widgets/motion.dart';
import '../widgets/pass_row.dart';
import '../widgets/slide_overflow.dart';
import 'browse_page.dart';
import 'profile/profile_navigation.dart';
import '../widgets/profile_avatar.dart';
import '../theme.dart';

/// Passes page: every pass on TUF (the website's pass list).
class ClearsPage extends StatelessWidget {
  const ClearsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final clears = app.clears;
    return ListenableBuilder(
      listenable: Listenable.merge([clears, app.levels]),
      builder: (context, _) {
        final catalog = app.levels.catalog;
        return BrowsePage<PlayerPassEntry>(
          list: clears,
          title: l10n.passes,
          subtitle: l10n.browsePassesFromEvery,
          toolbar: _Toolbar(clears: clears),
          filter: catalog == null
              ? null
              : Reveal(
                  visible: clears.filterOpen,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: _ClearFilters(clears: clears, catalog: catalog),
                  ),
                ),
          countText: (total) => l10n.passCount(total),
          itemKey: (entry) => entry.pass.id,
          itemHeight: PassRow.height,
          itemBuilder: (context, entry, index) => ClearRow(entry: entry),
          emptyTitle: l10n.noPassesFound,
          endText: l10n.allPassesLoaded,
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.clears});

  final ClearsController clears;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: BrowseSearchBar(initialText: clears.query, hint: l10n.searchBySongOr, onChanged: clears.setQuery),
        ),
        const SizedBox(width: 12),
        SortMenu<ClearSort>(
          values: ClearSort.values,
          labelOf: (sort) => sort.label,
          selected: clears.sort,
          onChanged: clears.setSort,
        ),
        const SizedBox(width: 8),
        // Random sort has no direction.
        OrderButton(
          descending: clears.descending,
          onPressed: clears.sort == ClearSort.random ? null : clears.toggleOrder,
        ),
        const SizedBox(width: 8),
        FilterButton(open: clears.filterOpen, count: clears.activeFilterCount, onPressed: clears.toggleFilterOpen),
      ],
    );
  }
}

class _ClearFilters extends StatelessWidget {
  const _ClearFilters({required this.clears, required this.catalog});

  final ClearsController clears;
  final DifficultyCatalog catalog;

  @override
  Widget build(BuildContext context) => FilterCard(
    active: clears.activeFilterCount > 0,
    onReset: clears.resetFilters,
    children: [
      DifficultyFilterHeader(choice: clears, catalog: catalog),
      QDifficultySlider(choice: clears, catalog: catalog),
      if (catalog.special.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(l10n.includeSpecialDifficulties, style: Theme.of(context).textTheme.labelLarge),
            for (final difficulty in catalog.special)
              FilterChip(
                avatar: NetworkIcon(difficulty.icon, size: 18),
                label: Text(difficulty.name),
                selected: clears.selectedSpecials.contains(difficulty.name),
                onSelected: (_) => clears.toggleSpecial(difficulty.name),
              ),
          ],
        ),
      ],
      const Divider(height: 32),
      Wrap(
        spacing: 24,
        runSpacing: 16,
        children: [
          FilterOption(
            label: l10n.keyCountFilter,
            values: KeyCountFilter.values,
            labelOf: (value) => value.label,
            selected: clears.keyCount,
            onChanged: clears.setKeyCount,
          ),
          FilterOption(
            label: l10n.worldsFirst,
            values: WorldsFirstFilter.values,
            labelOf: (value) => value.label,
            selected: clears.worldsFirst,
            onChanged: clears.setWorldsFirst,
          ),
          FilterOption(
            label: l10n.gameVersion,
            values: GameVersionFilter.values,
            labelOf: (value) => value.label,
            selected: clears.version,
            onChanged: clears.setVersion,
          ),
        ],
      ),
    ],
  );
}

/// One pass row with song and player ([PassRow] layout).
/// Tapping the row opens the pass; tapping the player opens their page.
class ClearRow extends StatelessWidget {
  const ClearRow({super.key, required this.entry});

  final PlayerPassEntry entry;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final pass = entry.pass;
    final level = entry.level;
    final hidden = entry.levelHidden;
    final difficulty = app.levels.catalog?.byId(level.diffId) ?? level.difficulty;

    return PassRow(
      pass: pass,
      onTap: () => ProfileNavigation.openPass(context, pass.id),
      videoBackdrop: !hidden,
      leading: PassDifficultyIcon(icon: difficulty?.icon, hidden: hidden),
      // Same order as level cards: "#id - artist" on top, song in the middle.
      top: hidden ? null : ['#${level.id}', if (level.artist.isNotEmpty) level.artist].join(' - '),
      title: SlideOverflow(
        child: slidingText(hidden ? l10n.hiddenLevel : level.song, style: theme.textTheme.titleMedium),
      ),
      creatorsOf: hidden ? null : level,
      extra: _Player(pass: pass),
    );
  }
}

/// Avatar, name and country. Tapping opens the player page.
class _Player extends StatelessWidget {
  const _Player({required this.pass});

  final LevelPass pass;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 180,
      child: Align(
        alignment: Alignment.centerLeft,
        child: HoverTip(
          message: l10n.viewPlayerProfile,
          child: InkWell(
            borderRadius: Corners.small,
            onTap: () => ProfileNavigation.openPlayer(context, pass.playerId),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ProfileAvatar(avatar: pass.avatar, size: 36),
                  const SizedBox(width: 10),
                  // Nothing else goes under the name here, so the flag sits below it.
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SlideOverflow(child: slidingText(pass.playerName, style: theme.textTheme.titleSmall)),
                        if (pass.country != null) ...[
                          const SizedBox(height: 4),
                          CountryFlag(country: pass.country, height: 12),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
