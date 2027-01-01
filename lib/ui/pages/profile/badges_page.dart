import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/controllers.dart';
import '../../../core/l10n.dart';
import '../../../core/models/badges.dart';
import '../../../core/profile_stats.dart';
import '../../../core/tuf_api_client.dart';
import '../../app_shortcuts.dart';
import '../../widgets/common.dart';
import '../../widgets/connected_buttons.dart';
import '../../widgets/hover_tip.dart';
import '../../widgets/labels.dart';
import '../../widgets/motion.dart';
import '../../widgets/slide_overflow.dart';
import '../../widgets/smooth_scroll.dart';
import '../browse_page.dart';
import 'profile_navigation.dart';
import '../../widgets/page_layout.dart';
import '../../theme.dart';

/// Badges of a player or creator, like the website's badge page (/profile/{id}/badges): the equipped ones first,
/// then every group with each badge's tier and progress. Read only; equipping needs the website.
class BadgesPage extends StatefulWidget {
  const BadgesPage.player({super.key, required this.id, required this.name}) : creator = false;

  const BadgesPage.creator({super.key, required this.id, required this.name}) : creator = true;

  final int id;
  final String name;
  final bool creator;

  static Future<void> openPlayer(BuildContext context, {required int id, required String name}) => Navigator.of(context)
      .push(
        MaterialPageRoute(
          builder: (context) => BadgesPage.player(id: id, name: name),
        ),
      );

  static Future<void> openCreator(BuildContext context, {required int id, required String name}) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => BadgesPage.creator(id: id, name: name),
        ),
      );

  @override
  State<BadgesPage> createState() => _BadgesPageState();
}

enum _Status { all, earned, locked, equipped }

enum _Tone { all, purple, plain }

class _BadgesPageState extends State<BadgesPage> {
  final _scroll = SmoothScrollController();
  BadgeCollection? _badges;
  String? _error;
  bool _started = false;
  bool _loading = false;
  String _query = '';
  _Status _status = _Status.all;
  _Tone _tone = _Tone.all;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope can't be read in initState. Load only once.
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = AppScope.of(context).api;
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final badges = widget.creator ? await api.getCreatorBadges(widget.id) : await api.getPlayerBadges(widget.id);
      if (mounted) setState(() => _badges = badges);
    } on TufApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _visible(ProfileBadge badge, BadgeCollection collection) {
    final needle = _query.trim().toLowerCase();
    if (needle.isNotEmpty && !'${badge.name} ${badge.description ?? ''}'.toLowerCase().contains(needle)) {
      return false;
    }
    return switch (_status) {
          _Status.all => true,
          _Status.earned => badge.earned,
          _Status.locked => !badge.earned,
          _Status.equipped => collection.equippedIds.contains(badge.id),
        } &&
        switch (_tone) {
          _Tone.all => true,
          _Tone.purple => badge.purple,
          _Tone.plain => !badge.purple,
        };
  }

  /// Groups in the server's order (then by name), badges in their order within; ungrouped ones last.
  static List<({String? name, List<ProfileBadge> badges})> _groups(List<ProfileBadge> badges) {
    int byPlacement(ProfileBadge a, ProfileBadge b) {
      final byOrder = a.sortOrder.compareTo(b.sortOrder);
      return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
    }

    final named = <int, List<ProfileBadge>>{};
    final ungrouped = <ProfileBadge>[];
    for (final badge in badges) {
      final group = badge.groupId;
      group == null ? ungrouped.add(badge) : (named[group] ??= []).add(badge);
    }
    final groups = named.values.toList()
      ..sort((a, b) {
        final byOrder = a.first.groupSortOrder.compareTo(b.first.groupSortOrder);
        return byOrder != 0 ? byOrder : (a.first.groupName ?? '').compareTo(b.first.groupName ?? '');
      });
    return [
      for (final group in groups) (name: group.first.groupName, badges: group..sort(byPlacement)),
      if (ungrouped.isNotEmpty) (name: null, badges: ungrouped..sort(byPlacement)),
    ];
  }

  Widget _section(Widget child, {double top = 16}) => PageSection(
    child: Padding(
      padding: EdgeInsets.only(top: top),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final collection = _badges;
    final error = _error;

    final List<Widget> slivers;
    if (collection == null) {
      slivers = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: error == null
                ? const LoadingIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 12,
                    children: [
                      Text(l10n.couldNotLoadBadges),
                      Text(error, style: theme.textTheme.bodySmall),
                      FilledButton.tonal(onPressed: _load, child: Text(l10n.retry)),
                    ],
                  ),
          ),
        ),
      ];
    } else {
      final byId = {for (final badge in collection.badges) badge.id: badge};
      final equipped = [for (final id in collection.equippedIds) ?byId[id]];
      final visible = [
        for (final badge in collection.badges)
          if (_visible(badge, collection)) badge,
      ];
      slivers = [
        if (equipped.isNotEmpty)
          _section(_Group(title: l10n.equippedBadges, badges: equipped, equippedIds: collection.equippedIds)),
        if (collection.badges.isNotEmpty) _section(_filters(collection, visible.length)),
        if (collection.badges.isEmpty) _section(Text(l10n.noBadges), top: 24),
        if (collection.badges.isNotEmpty && visible.isEmpty) _section(Text(l10n.noBadgesMatch), top: 24),
        for (final group in _groups(visible))
          _section(
            _Group(
              title: group.name ?? l10n.badgesUngrouped,
              badges: group.badges,
              equippedIds: collection.equippedIds,
              showEarned: true,
            ),
            top: 32,
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ];
    }

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: _load),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(l10n.badgesOf(widget.name)),
          actions: [
            IconButton(tooltip: l10n.refresh, onPressed: _load, icon: const Icon(Icons.refresh)),
            const SizedBox(width: 8),
          ],
        ),
        body: AnimatedOpacity(
          opacity: _loading && collection != null ? 0.45 : 1,
          duration: Motion.medium,
          curve: Motion.standard,
          child: SmoothScrollbar(
            controller: _scroll,
            toTopButton: true,
            builder: (context, behavior) =>
                CustomScrollView(controller: _scroll, scrollBehavior: behavior, slivers: slivers),
          ),
        ),
      ),
    );
  }

  /// Search box and filters in one line like the other list pages; a small window moves the filters below.
  Widget _filters(BadgeCollection collection, int shown) {
    final search = BrowseSearchBar(
      initialText: _query,
      hint: l10n.badgeName,
      note: l10n.badgesShowing(shown, collection.badges.length),
      onChanged: (text) => setState(() => _query = text),
    );
    final status = ConnectedButtons<_Status>(
      choices: [
        ConnectedChoice(_Status.all, label: l10n.badgeStatusAll),
        ConnectedChoice(_Status.earned, label: l10n.badgeStatusEarned),
        ConnectedChoice(_Status.locked, label: l10n.badgeStatusLocked),
        ConnectedChoice(_Status.equipped, label: l10n.badgeStatusEquipped),
      ],
      selected: _status,
      onChanged: (value) => setState(() => _status = value),
    );
    final tone = ConnectedButtons<_Tone>(
      choices: [
        ConnectedChoice(_Tone.all, label: l10n.badgeToneAll),
        ConnectedChoice(_Tone.purple, label: l10n.badgeTonePurple),
        ConnectedChoice(_Tone.plain, label: l10n.badgeTonePlain),
      ],
      selected: _tone,
      onChanged: (value) => setState(() => _tone = value),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= _oneLineWidth
          ? Row(
              spacing: 12,
              children: [
                Expanded(child: search),
                status,
                tone,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                search,
                Wrap(spacing: 12, runSpacing: 12, children: [status, tone]),
              ],
            ),
    );
  }

  /// From here on the search box keeps enough room next to the filters.
  static const _oneLineWidth = 900.0;
}

/// A titled group of badges in a grid that fills the width (see [_TallestFirstGrid]).
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.badges, required this.equippedIds, this.showEarned = false});

  final String title;
  final List<ProfileBadge> badges;
  final List<int> equippedIds;

  /// Shows how many of the group are earned next to the title.
  final bool showEarned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final earned = badges.where((badge) => badge.earned).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Row(
          spacing: 12,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (showEarned) InfoChip(icon: Icons.check, label: l10n.badgesEarned(earned, badges.length)),
          ],
        ),
        _TallestFirstGrid(
          children: [for (final badge in badges) BadgeCard(badge: badge, equipped: equippedIds.contains(badge.id))],
        ),
      ],
    );
  }
}

/// Equally wide cards in rows, each as tall as its content, the tallest first. A row then holds cards of about the
/// same height without stretching any of them. Cards of the same height keep their order.
class _TallestFirstGrid extends MultiChildRenderObjectWidget {
  const _TallestFirstGrid({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTallestFirstGrid();
}

class _GridParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderTallestFirstGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GridParentData> {
  static const _gap = 12.0;
  static const _minCardWidth = 300.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GridParentData) child.parentData = _GridParentData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final columns = max(1, ((width + _gap) / (_minCardWidth + _gap)).floor());
    final cardWidth = (width - _gap * (columns - 1)) / columns;

    final cards = getChildrenAsList();
    for (final card in cards) {
      card.layout(BoxConstraints.tightFor(width: cardWidth), parentUsesSize: true);
    }
    final order = [for (var i = 0; i < cards.length; i++) i]
      ..sort((a, b) {
        final byHeight = cards[b].size.height.compareTo(cards[a].size.height);
        return byHeight != 0 ? byHeight : a.compareTo(b);
      });

    var top = 0.0;
    for (var start = 0; start < order.length; start += columns) {
      if (start > 0) top += _gap;
      final row = [for (final index in order.skip(start).take(columns)) cards[index]];
      for (final (column, card) in row.indexed) {
        (card.parentData! as _GridParentData).offset = Offset(column * (cardWidth + _gap), top);
      }
      // The first card of a row is its tallest.
      top += row.first.size.height;
    }
    size = constraints.constrain(Size(width, top));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Colors of a badge's mark and progress: purple badges are the harder, showier kind and legendary ones are gold,
/// like on the website.
({Color container, Color onContainer, Color bar}) _toneOf(ProfileBadge badge, ColorScheme colors) {
  const purple = SignalColors.purple;
  const gold = SignalColors.gold;
  if (!badge.earned) {
    return (container: colors.surfaceContainerHighest, onContainer: colors.onSurfaceVariant, bar: colors.primary);
  }
  if (badge.purple) return (container: purple.withValues(alpha: 0.2), onContainer: purple, bar: purple);
  if (badge.isLegendary) return (container: gold.withValues(alpha: 0.16), onContainer: gold, bar: gold);
  return (container: colors.secondaryContainer, onContainer: colors.onSecondaryContainer, bar: colors.primary);
}

/// One badge: its mark, name, tier and description, then its progress and the clears that earned it.
class BadgeCard extends StatelessWidget {
  const BadgeCard({super.key, required this.badge, this.equipped = false});

  final ProfileBadge badge;

  /// One of the owner's equipped badges.
  final bool equipped;

  /// Bars whose next step is this far off are open-ended (no next goal to show).
  static const _openStep = 10000;

  static bool _openEnded(BadgeBar? bar) => bar != null && (bar.to - bar.from).abs() >= _openStep;

  /// At the last tier: the server's max tier, or a bar that has nowhere left to go.
  static bool atMaxTier(ProfileBadge badge) {
    if (badge.tier <= 0) return false;
    if (badge.maxTier case final max? when max >= 1) return badge.tier >= max;
    final bar = badge.bar;
    return bar != null && bar.from == bar.to && !_openEnded(bar);
  }

  /// How full the bar is, 0–1.
  static double barFraction(ProfileBadge badge) {
    final bar = badge.bar;
    if (bar == null) return 0;
    if (_openEnded(bar) || bar.from == bar.to) return badge.earned ? 1 : 0;
    return ((bar.value - bar.from) / (bar.to - bar.from)).clamp(0, 1);
  }

  /// "254 / 270", "1262.89 days", "Chart 1234", or empty when there is no number to show.
  static String creditText(ProfileBadge badge) {
    final credit = badge.credit;
    if (credit == null || badge.stat == 'tier' || badge.stat == 'bar') return '';
    final amount = formatAmount(credit);
    if (amount == '0') return '';
    if (badge.unit == 'id') return l10n.badgeChart(amount);
    final unit = _unitWord(badge.unit, credit);
    final next = badge.nextRequirement;
    final showNext = next != null && !_openEnded(badge.bar) && !atMaxTier(badge);
    final value = showNext ? '$amount / ${formatAmount(next)}' : amount;
    return unit.isEmpty ? value : '$value $unit';
  }

  /// Up to two decimals, without trailing zeros.
  static String formatAmount(double value) {
    final rounded = (value * 100).round() / 100;
    return rounded == rounded.roundToDouble() ? formatCount(rounded) : '$rounded';
  }

  static String _unitWord(String? unit, double credit) {
    final one = (credit.abs() - 1).abs() < 1e-9;
    return switch (unit) {
      'day' || 'days' => one ? l10n.badgeUnitDay : l10n.badgeUnitDays,
      'key' || 'keys' => one ? l10n.badgeUnitKey : l10n.badgeUnitKeys,
      'perfect' || 'perfects' => one ? l10n.badgeUnitPerfect : l10n.badgeUnitPerfects,
      null || 'id' => '',
      final other => other,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tone = _toneOf(badge, colors);
    final credit = creditText(badge);
    final fraction = barFraction(badge);
    final showBar = badge.bar != null && badge.stat != 'tier' && (fraction > 0 || credit.isNotEmpty);
    final maxed = atMaxTier(badge);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: Corners.medium,
        border: equipped ? Border.all(color: colors.primary, width: 1.5) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tone.container, borderRadius: Corners.medium),
                child: _BadgeMark(icon: badge.icon, color: tone.onContainer),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      badge.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: badge.earned ? colors.onSurface : colors.onSurfaceVariant,
                      ),
                    ),
                    if ((badge.earned && badge.tier > 0) || badge.tierLabel != null || equipped)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (badge.earned && badge.tier > 0)
                            InfoChip(label: maxed ? l10n.badgeMaxTier : l10n.badgeTier(badge.tier)),
                          if (badge.tierLabel case final label?) InfoChip(label: label, color: SignalColors.gold),
                          if (equipped) InfoChip(label: l10n.badgeStatusEquipped, color: colors.primary),
                        ],
                      ),
                    if (badge.description case final description?)
                      HoverTip.whenCut(
                        message: description,
                        child: Text(
                          description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
              if (badge.manual)
                HoverTip(
                  message: l10n.badgeReviewHint,
                  child: Icon(Icons.videocam_outlined, size: 18, color: colors.onSurfaceVariant),
                ),
            ],
          ),
          if (showBar || credit.isNotEmpty)
            Row(
              spacing: 8,
              children: [
                if (showBar)
                  Expanded(
                    child: LinearProgressIndicator(
                      value: fraction,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(2),
                      color: tone.bar,
                      backgroundColor: colors.surfaceContainerHighest,
                    ),
                  ),
                if (credit.isNotEmpty)
                  Text(credit, style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
              ],
            ),
          if (badge.confirms.isNotEmpty)
            Column(spacing: 4, children: [for (final confirm in badge.confirms) _ConfirmRow(confirm: confirm)]),
        ],
      ),
    );
  }
}

/// The badge's picture: an image or emoji when it has one, otherwise a medal in the badge's color.
class _BadgeMark extends StatelessWidget {
  const _BadgeMark({required this.icon, required this.color});

  final String? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (icon == null) return Icon(Icons.military_tech, size: 24, color: color);
    if (RegExp(r'^https?://').hasMatch(icon)) return NetworkIcon(icon, size: 28);
    return Text(icon, style: const TextStyle(fontSize: 22, height: 1));
  }
}

/// A clear that earned the badge; opens the pass.
class _ConfirmRow extends StatelessWidget {
  const _ConfirmRow({required this.confirm});

  final BadgeConfirm confirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final level = confirm.level;
    final difficulty = AppScope.of(context).levels.catalog?.byId(level.diffId);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: Corners.small,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => ProfileNavigation.openPass(context, confirm.pass.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            spacing: 8,
            children: [
              NetworkIcon(difficulty?.icon, size: 24),
              Expanded(
                child: SlideOverflow(
                  child: slidingText(
                    [level.song, if (level.artist.isNotEmpty) level.artist].join(' - '),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
              InfoChip(label: formatAccuracyRatio(confirm.pass.accuracy)),
            ],
          ),
        ),
      ),
    );
  }
}
