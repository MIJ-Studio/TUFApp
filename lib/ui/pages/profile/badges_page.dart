import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/controllers.dart';
import '../../../core/l10n.dart';
import '../../../core/models/badges.dart';
import '../../../core/profile_stats.dart';
import '../../../core/tuf_api_client.dart';
import '../../app_shortcuts.dart';
import '../../widgets/common.dart';
import '../../widgets/hover_tip.dart';
import '../../widgets/smooth_scroll.dart';
import '../pass_viewer_page.dart';

/// Badges of a player or creator, grouped like the website's badge page (/profile/{id}/badges): the equipped ones
/// first, then every group with each badge's tier and progress. Read only; equipping needs the website.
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
  static const _maxWidth = pageMaxWidth;

  final _scroll = SmoothScrollController();
  final _search = TextEditingController();
  BadgeCollection? _badges;
  String? _error;
  bool _started = false;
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
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = AppScope.of(context).api;
    setState(() => _error = null);
    try {
      final badges = widget.creator ? await api.getCreatorBadges(widget.id) : await api.getPlayerBadges(widget.id);
      if (mounted) setState(() => _badges = badges);
    } on TufApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  bool _visible(ProfileBadge badge, BadgeCollection collection) {
    final needle = _search.text.trim().toLowerCase();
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

  Widget _section(Widget child, {double top = 16}) => SliverToBoxAdapter(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: SizedBox(
          width: double.infinity,
          child: Padding(padding: EdgeInsets.fromLTRB(24, top, 24, 0), child: child),
        ),
      ),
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
                ? const CircularProgressIndicator()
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
          _section(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Text(l10n.equippedBadges, style: theme.textTheme.titleMedium),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [for (final badge in equipped) BadgeCard(badge: badge, slotted: true)],
                ),
              ],
            ),
          ),
        if (collection.badges.isNotEmpty) _section(_filters(collection, visible.length)),
        if (collection.badges.isEmpty) _section(Text(l10n.noBadges), top: 24),
        if (collection.badges.isNotEmpty && visible.isEmpty) _section(Text(l10n.noBadgesMatch), top: 24),
        for (final group in _groups(visible))
          _section(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Text(group.name ?? l10n.badgesUngrouped, style: theme.textTheme.titleMedium),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final badge in group.badges)
                      BadgeCard(badge: badge, slotted: collection.equippedIds.contains(badge.id)),
                  ],
                ),
              ],
            ),
            top: 24,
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
        body: SmoothScrollbar(
          controller: _scroll,
          builder: (context, behavior) =>
              CustomScrollView(controller: _scroll, scrollBehavior: behavior, slivers: slivers),
        ),
      ),
    );
  }

  Widget _filters(BadgeCollection collection, int shown) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        SizedBox(
          width: 320,
          child: TextField(
            controller: _search,
            focusNode: PageCommandScope.searchFocusOf(context),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: l10n.badgeName,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        DropdownMenu<_Status>(
          key: ValueKey(('status', appLanguage)),
          initialSelection: _status,
          label: Text(l10n.badgeStatus),
          width: 160,
          onSelected: (value) => setState(() => _status = value ?? _Status.all),
          dropdownMenuEntries: [
            DropdownMenuEntry(value: _Status.all, label: l10n.badgeStatusAll),
            DropdownMenuEntry(value: _Status.earned, label: l10n.badgeStatusEarned),
            DropdownMenuEntry(value: _Status.locked, label: l10n.badgeStatusLocked),
            DropdownMenuEntry(value: _Status.equipped, label: l10n.badgeStatusEquipped),
          ],
        ),
        DropdownMenu<_Tone>(
          key: ValueKey(('tone', appLanguage)),
          initialSelection: _tone,
          label: Text(l10n.badgeTone),
          width: 160,
          onSelected: (value) => setState(() => _tone = value ?? _Tone.all),
          dropdownMenuEntries: [
            DropdownMenuEntry(value: _Tone.all, label: l10n.badgeToneAll),
            DropdownMenuEntry(value: _Tone.purple, label: l10n.badgeTonePurple),
            DropdownMenuEntry(value: _Tone.plain, label: l10n.badgeTonePlain),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            l10n.badgesShowing(shown, collection.badges.length),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// One badge card, drawn like the website's (badgeSectionPage.css): purple badges get a violet edge, legendary
/// ones a gold edge, and badges not earned yet are dimmed.
class BadgeCard extends StatelessWidget {
  const BadgeCard({super.key, required this.badge, this.slotted = false});

  final ProfileBadge badge;

  /// One of the owner's equipped badges: a bright edge.
  final bool slotted;

  static const width = 280.0;
  static const _purple = Color(0xFFA78BFA);
  static const _lightPurple = Color(0xFFC4B5FD);
  static const _gold = Color(0xFFF5C16C);
  static const _mint = Color(0xFF9EE7C8);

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

  /// "254 / 270", "1,262 days", "Chart 1234", or empty when there is no number to show.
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
    final legendary = badge.isLegendary;
    final border = switch ((slotted, badge.purple, legendary)) {
      (true, _, _) => Colors.white.withValues(alpha: 0.85),
      (_, true, true) => _lightPurple.withValues(alpha: 0.85),
      (_, true, false) => _purple.withValues(alpha: 0.7),
      (_, false, true) => _gold.withValues(alpha: 0.7),
      _ => Colors.white.withValues(alpha: 0.08),
    };
    final plate = switch ((badge.purple, legendary)) {
      (true, _) => _purple.withValues(alpha: 0.22),
      (false, true) => _gold.withValues(alpha: 0.16),
      _ => Colors.white.withValues(alpha: badge.earned ? 0.12 : 0.06),
    };
    final fill = badge.purple
        ? _lightPurple
        : legendary
        ? _gold
        : Colors.white.withValues(alpha: 0.82);
    final credit = creditText(badge);
    final fraction = barFraction(badge);
    final showBar = badge.bar != null && badge.stat != 'tier' && (fraction > 0 || credit.isNotEmpty);
    final maxed = atMaxTier(badge);
    final muted = theme.textTheme.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.62), height: 1.35);

    return Container(
      width: width,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
        color: badge.earned ? null : Colors.white.withValues(alpha: 0.05),
        gradient: badge.earned
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white.withValues(alpha: 0.09), Colors.white.withValues(alpha: 0.04)],
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Opacity(
                opacity: badge.earned ? 1 : 0.55,
                child: Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: plate, borderRadius: BorderRadius.circular(12)),
                  child: _BadgeMark(icon: badge.icon),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(badge.name, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                        if (badge.earned && badge.tier > 0)
                          _Pill(
                            text: maxed ? l10n.badgeMaxTier : l10n.badgeTier(badge.tier),
                            color: maxed ? _mint : Colors.white.withValues(alpha: 0.78),
                            background: maxed ? _mint.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.08),
                          ),
                        if (badge.tierLabel case final label?)
                          _Pill(text: label, color: _gold, background: _gold.withValues(alpha: 0.14)),
                      ],
                    ),
                    if (badge.description case final description?)
                      HoverTip(
                        message: description,
                        child: Text(description, maxLines: 3, overflow: TextOverflow.ellipsis, style: muted),
                      ),
                  ],
                ),
              ),
              if (badge.manual)
                HoverTip(
                  message: l10n.badgeReviewHint,
                  child: Icon(Icons.videocam_outlined, size: 16, color: Colors.white.withValues(alpha: 0.72)),
                ),
            ],
          ),
          if (showBar || credit.isNotEmpty)
            Row(
              spacing: 8,
              children: [
                if (showBar)
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 6,
                        color: fill,
                        backgroundColor: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                  ),
                if (credit.isNotEmpty) Text(credit, style: muted),
              ],
            ),
          for (final confirm in badge.confirms) _ConfirmRow(confirm: confirm),
        ],
      ),
    );
  }
}

/// The badge's picture: an image, its emoji, or a medal when it has neither.
class _BadgeMark extends StatelessWidget {
  const _BadgeMark({required this.icon});

  final String? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (icon != null && RegExp(r'^https?://').hasMatch(icon)) return NetworkIcon(icon, size: 28);
    return Text(icon ?? '🏅', style: const TextStyle(fontSize: 22, height: 1));
  }
}

/// Small rounded label (tier, rarity), in capitals like the website.
class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.background});

  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(99)),
    child: Text(text.toUpperCase(), style: TextStyle(fontSize: 10, height: 1.2, letterSpacing: 0.4, color: color)),
  );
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
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => PassViewerPage.open(context, level: level, pass: confirm.pass),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            spacing: 8,
            children: [
              NetworkIcon(difficulty?.icon, size: 24),
              Expanded(
                child: Text(
                  [level.song, if (level.artist.isNotEmpty) level.artist].join(' - '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Text(formatAccuracyRatio(confirm.pass.accuracy), style: theme.textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}
