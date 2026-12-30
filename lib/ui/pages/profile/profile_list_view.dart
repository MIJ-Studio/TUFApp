import 'package:material_ui/material_ui.dart';

import '../../../app/controllers.dart';
import '../../../app/paged_list.dart';
import '../../../core/l10n.dart';
import '../../../core/models/profile.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/page_layout.dart';
import 'profile_lists.dart';
import '../browse_page.dart';

/// Title and toolbar above a long list, shaped like the levels page toolbar (search, sort, order).
class _ListToolbar extends StatelessWidget {
  const _ListToolbar({
    required this.title,
    required this.subtitle,
    required this.loading,
    required this.hint,
    required this.query,
    required this.onQuery,
    required this.sort,
    required this.ascending,
    required this.onToggleOrder,
    required this.onRefresh,
    this.extra = const [],
  });

  final String title;
  final String? subtitle;
  final bool loading;
  final String hint;
  final String query;
  final ValueChanged<String> onQuery;
  final Widget sort;
  final bool ascending;
  final VoidCallback onToggleOrder;
  final VoidCallback onRefresh;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        title: title,
        subtitle: subtitle,
        loading: loading,
        trailing: [IconButton(tooltip: l10n.refresh, onPressed: onRefresh, icon: const Icon(Icons.refresh))],
      ),
      Row(
        children: [
          Expanded(
            child: BrowseSearchBar(initialText: query, hint: hint, onChanged: onQuery),
          ),
          const SizedBox(width: 12),
          sort,
          const SizedBox(width: 8),
          OrderButton(descending: !ascending, onPressed: onToggleOrder),
          for (final widget in extra) ...[const SizedBox(width: 8), widget],
        ],
      ),
      const SizedBox(height: 12),
    ],
  );
}

/// Title and toolbar of a player's pass list.
class PlayerPassListHeader extends StatelessWidget {
  const PlayerPassListHeader({super.key, required this.list});

  final PlayerPassList list;

  @override
  Widget build(BuildContext context) => _ListToolbar(
    title: l10n.scores,
    subtitle: list.awaitsFirstItems ? null : l10n.playerPassCount(list.total),
    loading: list.loading && list.items.isNotEmpty,
    hint: l10n.searchBySongOrArtist,
    query: list.query,
    onQuery: list.setQuery,
    sort: SortMenu<PlayerPassSort>(
      values: PlayerPassSort.values,
      labelOf: (sort) => sort.label,
      selected: list.sort,
      onChanged: list.setSort,
    ),
    ascending: !list.descending,
    onToggleOrder: list.toggleOrder,
    onRefresh: list.reload,
    extra: [FilterChip(label: Text(l10n.hideReclears), selected: list.hideReclears, onSelected: list.setHideReclears)],
  );
}

/// Title and toolbar of a creator's level list.
class CreatorLevelListHeader extends StatelessWidget {
  const CreatorLevelListHeader({super.key, required this.list});

  final CreatorLevelList list;

  @override
  Widget build(BuildContext context) => _ListToolbar(
    title: l10n.levelsSection,
    subtitle: list.awaitsFirstItems ? null : l10n.creatorLevelCount(list.total),
    loading: list.loading && list.items.isNotEmpty,
    hint: l10n.searchThisCreatorsLevels,
    query: list.query,
    onQuery: list.setQuery,
    sort: SortMenu<SortOption>(
      values: sortOptions,
      labelOf: (option) => option.label,
      selected: list.sort,
      onChanged: list.setSort,
    ),
    ascending: list.ascending,
    onToggleOrder: list.toggleOrder,
    onRefresh: list.reload,
  );
}

/// Bottom of a long list: loading, error or empty.
class ProfileListFooter extends StatelessWidget {
  const ProfileListFooter({super.key, required this.list, required this.emptyTitle});

  final PagedList<Object> list;
  final String emptyTitle;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (list.error case final message? when list.items.isEmpty) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 24),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadTheList,
          message: message,
          action: FilledButton(onPressed: list.reload, child: Text(l10n.retry)),
        ),
      );
    } else if (list.loadMoreError case final message?) {
      content = LoadMoreError(key: const ValueKey('more-error'), message: message, onRetry: list.retryLoadMore);
    } else if (list.loadingMore || list.awaitsFirstItems) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(24),
        child: Center(child: LoadingIndicator()),
      );
    } else if (!list.loading && list.items.isEmpty) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 24),
        child: EmptyState(icon: const Icon(Icons.search_off), title: emptyTitle),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }
    return FadeSwitcher(alignment: Alignment.topCenter, child: content);
  }
}
