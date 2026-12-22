import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/level.dart';
import '../../core/models/level_detail.dart';
import '../../core/models/pack.dart';
import '../../core/models/profile.dart';
import '../pages/profile/profile_navigation.dart';
import '../theme.dart';
import 'common.dart';
import 'labels.dart';
import 'level_card.dart';
import 'smooth_scroll.dart';

/// A button that opens a panel under it. The panel scrolls when its [children] get too tall.
class PopupAnchor extends StatelessWidget {
  const PopupAnchor({super.key, required this.children, required this.builder});

  final List<Widget> children;

  /// Builds the button. toggle opens the panel, or closes it if it is open.
  final Widget Function(BuildContext context, bool open, VoidCallback toggle) builder;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 4),
    style: const MenuStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: Corners.medium)),
    ),
    menuChildren: [_PopupPanel(children: children)],
    builder: (context, menu, _) => builder(context, menu.isOpen, () => menu.isOpen ? menu.close() : menu.open()),
  );
}

class _PopupPanel extends StatefulWidget {
  const _PopupPanel({required this.children});

  final List<Widget> children;

  @override
  State<_PopupPanel> createState() => _PopupPanelState();
}

class _PopupPanelState extends State<_PopupPanel> {
  static const _maxHeight = 480.0;

  /// Menus keep this far from the top and bottom of the window, together.
  static const _windowMargin = 16.0;

  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: min(_maxHeight, MediaQuery.sizeOf(context).height - _windowMargin)),
    child: SmoothScrollbar(
      controller: _scroll,
      builder: (context, behavior) => ScrollConfiguration(
        behavior: behavior,
        // Not a ListView: menus measure their content, which lazy lists don't support.
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: widget.children),
        ),
      ),
    ),
  );
}

/// Title and content of a [PopupAnchor]'s panel. All panels are equally wide.
class PopupContent extends StatelessWidget {
  const PopupContent({super.key, this.title, this.child});

  final String? title;
  final Widget? child;

  static const width = 372.0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: SizedBox(
      width: width - 32,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (title case final title?) Text(title, style: Theme.of(context).textTheme.titleSmall),
          ?child,
        ],
      ),
    ),
  );
}

/// Tags with their names, under the website's groups (Play Style, Gimmick, ...).
class LevelTagList extends StatelessWidget {
  const LevelTagList({super.key, required this.tags});

  final List<LevelTag> tags;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalog = AppScope.of(context).levels.tagCatalog;
    // Tags the app doesn't know go under "Other" with the ungrouped ones.
    final groups = FacetCatalog([
      for (final tag in tags) catalog?.byId(tag.id) ?? FacetItem(id: tag.id, name: tag.name),
    ]).groups;
    final byId = {for (final tag in tags) tag.id: tag};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final group in groups)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              if (groups.length > 1 || group.name != null)
                Text(
                  group.title,
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final item in group.items) _TagChip(tag: byId[item.id]!)],
              ),
            ],
          ),
      ],
    );
  }
}

/// A tag's icon and name, with how sure the voters are for community tags.
class _TagChip extends StatelessWidget {
  const _TagChip({required this.tag});

  final LevelTag tag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final score = tag.isCommunity ? tag.score : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: Corners.small),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          LevelTagBadge(tag: tag, size: 20, tip: false),
          Flexible(child: Text(tag.name, style: theme.textTheme.labelLarge)),
          if (score != null)
            Text(
              '${(score.clamp(0, 1) * 100).round()}%',
              style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// Weeks on the website's weekly list.
class WeekList extends StatelessWidget {
  const WeekList({super.key, required this.weeks});

  final List<WeeklyAppearance> weeks;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 8,
    children: [
      for (final week in weeks)
        Row(
          children: [
            // The server sends the day as midnight UTC, so it is not turned into local time.
            Expanded(child: Text(formatLongDate(week.start), style: Theme.of(context).textTheme.bodyMedium)),
            InfoChip(label: week.primary ? l10n.weeklyPrimary : l10n.weeklySecondary),
          ],
        ),
    ],
  );
}

/// A pack with the level. Opens it on the packs page.
class PackMenuItem extends StatelessWidget {
  const PackMenuItem({super.key, required this.pack});

  final LevelPack pack;

  @override
  Widget build(BuildContext context) {
    // The menu, and this item with it, is gone by the time the pack opens.
    final navigator = Navigator.of(context);
    return _MenuItem(
      icon: PackIcon(url: pack.iconUrl, size: 36),
      title: pack.name,
      subtitle: [?pack.owner?.name, l10n.levelCount(pack.levelCount)].join(' · '),
      onPressed: () => ProfileNavigation.openPack(navigator.context, pack.id),
    );
  }
}

/// A tournament with the level. Opens its pack, or the website's page if it has none.
class TournamentMenuItem extends StatelessWidget {
  const TournamentMenuItem({super.key, required this.placement});

  final TournamentPlacement placement;

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);
    final app = AppScope.of(context);
    return _MenuItem(
      icon: placement.iconUrl == null
          ? Icon(Icons.emoji_events_outlined, color: Theme.of(context).colorScheme.primary)
          : NetworkIcon(placement.iconUrl, size: 36),
      title: placement.tournamentName,
      subtitle: [
        placement.tierLabel,
        ?placement.sortYear?.toString() ?? placement.seriesName,
      ].where((part) => part.isNotEmpty).join(' · '),
      onPressed: switch ((placement.packRef, placement.tournamentId)) {
        (final pack?, _) => () => ProfileNavigation.openPack(navigator.context, pack),
        (_, final id?) => () => app.openLink('https://tuforums.com/tournaments/$id'),
        _ => null,
      },
    );
  }
}

/// Icon, name and one line of details.
class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.title, required this.subtitle, required this.onPressed});

  final Widget icon;
  final String title;
  final String subtitle;
  final VoidCallback? onPressed;

  static const _iconWidth = 36.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MenuItemButton(
      style: const ButtonStyle(
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
        minimumSize: WidgetStatePropertyAll(Size(PopupContent.width, 56)),
      ),
      onPressed: onPressed,
      child: SizedBox(
        width: PopupContent.width - 32,
        child: Row(
          spacing: 12,
          children: [
            SizedBox.square(
              dimension: _iconWidth,
              child: Center(child: icon),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
