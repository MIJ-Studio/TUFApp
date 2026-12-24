import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/browse.dart';
import '../../core/profile_stats.dart';
import '../widgets/common.dart';
import '../widgets/hover_tip.dart';
import '../widgets/labels.dart';
import '../widgets/motion.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/stellar_icon.dart';
import 'browse_page.dart';
import 'profile/profile_navigation.dart';
import '../widgets/profile_avatar.dart';
import '../theme.dart';

/// Leaderboard page: player rankings (the website's leaderboard).
class LeaderboardPage extends StatelessWidget {
  const LeaderboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final leaderboard = AppScope.of(context).leaderboard;
    return ListenableBuilder(
      listenable: leaderboard,
      builder: (context, _) => BrowsePage<LeaderboardPlayer>(
        list: leaderboard,
        title: l10n.leaderboard,
        toolbar: _Toolbar(leaderboard: leaderboard),
        countText: (total) => l10n.playerCount(total),
        itemKey: (player) => player.id,
        itemHeight: LeaderboardRow.heightOf(context),
        itemBuilder: (context, player, index) => LeaderboardRow(player: player, sort: leaderboard.sort),
        emptyTitle: l10n.noPlayersFound,
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.leaderboard});

  final LeaderboardController leaderboard;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: BrowseSearchBar(
          initialText: leaderboard.query,
          hint: l10n.searchByPlayerName,
          onChanged: leaderboard.setQuery,
        ),
      ),
      const SizedBox(width: 12),
      SortMenu<LeaderboardSort>(
        values: LeaderboardSort.values,
        labelOf: (sort) => sort.label,
        selected: leaderboard.sort,
        onChanged: leaderboard.setSort,
        width: 220,
      ),
      const SizedBox(width: 8),
      OrderButton(descending: leaderboard.descending, onPressed: leaderboard.toggleOrder),
      const SizedBox(width: 8),
      IconButton(tooltip: l10n.refresh, onPressed: leaderboard.reload, icon: const Icon(Icons.refresh)),
    ],
  );
}

/// One ranking row: rank, avatar, name and country, the sort value (emphasized),
/// two key values, top difficulty. Tapping opens the player page.
class LeaderboardRow extends StatelessWidget {
  const LeaderboardRow({super.key, required this.player, required this.sort});

  final LeaderboardPlayer player;
  final LeaderboardSort sort;

  /// Values shown next to the sort key: two of ranked score, average X-acc and total score, as on the website.
  static List<LeaderboardSort> secondaryFor(LeaderboardSort sort) {
    final rest = [
      LeaderboardSort.rankedScore,
      LeaderboardSort.totalScoreV2,
      LeaderboardSort.averageXacc,
    ].where((key) => key != sort).toList();
    if (rest.length > 2) rest.remove(LeaderboardSort.totalScoreV2);
    return rest;
  }

  static String formatValue(LeaderboardSort sort, double value) {
    if (sort == LeaderboardSort.averageXacc) return formatAccuracyRatio(value);
    if (sort.isCount) return formatNumber(value.round());
    return formatPoints(value);
  }

  static const _padding = 10.0;

  /// Height of a whole row.
  static double heightOf(BuildContext context) => LabeledValue.heightOf(context) + _padding * 2;

  Widget _value(LeaderboardSort key, {bool emphasized = false}) {
    final difficulty = player.difficulty(key);
    return LabeledValue(
      label: key.label,
      value: key.isDifficulty ? difficulty?.name ?? '-' : formatValue(key, player.value(key)),
      icon: key.isDifficulty && difficulty != null ? NetworkIcon(difficulty.icon, size: 20) : null,
      emphasized: emphasized,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final rank = player.rank;
    final top = player.topDifficulty;

    return HoverCard(
      onTap: () => ProfileNavigation.openPlayer(context, player.id),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: _padding),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              rank > 0 ? '#${formatNumber(rank)}' : '-',
              textAlign: TextAlign.center,
              style: switch (SignalColors.medal(rank)) {
                final medal? => theme.textTheme.titleMediumEmphasized?.copyWith(color: medal),
                null => theme.textTheme.titleMedium?.copyWith(color: muted),
              },
            ),
          ),
          const SizedBox(width: 8),
          ProfileAvatar(avatar: player.avatar, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: SlideOverflow(child: slidingText(player.name, style: theme.textTheme.titleSmall)),
                    ),
                    if (player.stellarIcon case final icon?) ...[const SizedBox(width: 8), StellarIcon(icon, size: 16)],
                    if (player.country != null) ...[
                      const SizedBox(width: 8),
                      CountryFlag(country: player.country, height: 12),
                    ],
                  ],
                ),
                Text('ID ${player.id}', style: theme.textTheme.labelSmall?.copyWith(color: muted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(width: 168, child: _value(sort, emphasized: true)),
          for (final key in secondaryFor(sort)) SizedBox(width: 132, child: _value(key)),
          SizedBox(
            width: 48,
            child: top == null
                ? null
                : HoverTip(
                    message: l10n.topDifficulty(top.name),
                    child: Align(alignment: Alignment.centerRight, child: NetworkIcon(top.icon, size: 32)),
                  ),
          ),
        ],
      ),
    );
  }
}
