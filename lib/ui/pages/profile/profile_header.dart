import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../core/image_cache_store.dart';
import '../../../core/l10n.dart';
import '../../../core/models/facet.dart';
import '../../../core/models/pass.dart';
import '../../../core/models/profile_surface.dart';
import '../../../core/profile_stats.dart';
import '../../widgets/common.dart';
import '../../widgets/hover_tip.dart';
import '../../widgets/labels.dart';
import '../../widgets/motion.dart';
import '../../widgets/slide_overflow.dart';
import '../../widgets/smooth_scroll.dart';
import '../../widgets/stellar_icon.dart';
import 'profile_section.dart';
import 'profile_surface_view.dart';
import '../../widgets/profile_avatar.dart';
import '../../theme.dart';

/// Top card of player and creator pages, a larger version of the person card on the passes page:
/// avatar, name and account, icon slots (top difficulties / curation types), rank, three stats and "All stats",
/// which unfolds the rest below. Supporters can put their own artwork behind all of it.
class ProfileHeader extends StatefulWidget {
  const ProfileHeader({
    super.key,
    required this.name,
    required this.avatar,
    this.aliases = const [],
    this.bannerUrl,
    this.surface,
    this.stellarIcon,
    this.handle,
    this.country,
    this.rank,
    this.highestRank,
    this.profileId,
    this.followerCount,
    this.badge,
    this.iconSlots = const [],
    this.iconPanelTitle,
    this.iconPanel,
    this.stats = const [],
    this.statGroups = const [],
    this.onOpenPass,
    this.actions = const [],
  });

  final String name;
  final AvatarUrls avatar;

  /// Former names, shown when hovering the name.
  final List<String> aliases;

  /// Profile banner, blurred behind the card if present (like video thumbnails on level cards).
  final String? bannerUrl;

  /// The supporter's own background. The banner is then shown sharp along the top, like on the website.
  final ProfileSurface? surface;

  /// TUFStellar icon next to the name (1–3), or null.
  final int? stellarIcon;
  final String? handle;
  final String? country;

  /// Player rank. null hides the rank chip (creators).
  final int? rank;
  final ({int rank, DateTime date})? highestRank;
  final int? profileId;
  final int? followerCount;

  /// Badge next to the name (creator verification status).
  final Widget? badge;
  final List<IconSlot> iconSlots;

  /// Title of the dialog opened from the end of the icon row (all difficulties / all curation types).
  final String? iconPanelTitle;
  final WidgetBuilder? iconPanel;

  /// Key stats shown at the bottom of the card.
  final List<StatRow> stats;

  /// Everything "All stats" unfolds.
  final List<StatGroup> statGroups;
  final void Function(int passId)? onOpenPass;

  /// Buttons at the top right (other profile, view packs, ...).
  final List<ProfileAction> actions;

  @override
  State<ProfileHeader> createState() => _ProfileHeaderState();
}

class _ProfileHeaderState extends State<ProfileHeader> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final surface = widget.surface;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: Corners.large),
      child: Stack(
        children: [
          if (surface != null) ...[
            Positioned.fill(child: ProfileSurfaceView(surface: surface)),
            // Keeps the text readable on bright artwork.
            const Positioned.fill(child: ColoredBox(color: Color(0x40000000))),
          ],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  if (widget.bannerUrl case final banner?)
                    surface == null ? _BlurredBanner(url: banner) : _BannerStrip(url: banner),
                  Padding(padding: const EdgeInsets.all(20), child: _summary(context)),
                ],
              ),
              if (widget.statGroups.isNotEmpty)
                Reveal(
                  visible: _open,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    child: _StatColumns(
                      groups: widget.statGroups,
                      onOpenPass: widget.onOpenPass,
                      onArtwork: surface != null,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final theme = Theme.of(context);
    final artwork = widget.surface != null;
    final muted = _mutedOn(theme, artwork: artwork);
    final rank = widget.rank;
    final panel = widget.iconPanel;
    final subtitle = [
      if (widget.handle case final h?) '@$h',
      if (widget.followerCount case final count?) l10n.followerCount(count),
      if (widget.profileId case final id?) 'ID $id',
    ].join('  ·  ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProfileAvatar(avatar: widget.avatar, size: 88),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: HoverTip(
                          message: widget.aliases.isEmpty ? '' : l10n.alsoKnownAs(widget.aliases.join(', ')),
                          child: SlideOverflow(
                            child: slidingText(
                              widget.name,
                              style: _shadowed(theme.textTheme.headlineSmallEmphasized, artwork: artwork),
                            ),
                          ),
                        ),
                      ),
                      if (widget.stellarIcon case final icon?) ...[
                        const SizedBox(width: 8),
                        StellarIcon(icon, size: 24),
                      ],
                      if (widget.country != null) ...[
                        const SizedBox(width: 8),
                        CountryFlag(country: widget.country, height: 18),
                      ],
                      if (widget.badge case final b?) ...[const SizedBox(width: 8), b],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: _shadowed(theme.textTheme.bodyMedium?.copyWith(color: muted), artwork: artwork),
                    ),
                  ],
                  if (widget.iconSlots.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (final slot in widget.iconSlots) ...[IconSlotView(slot: slot), const SizedBox(width: 8)],
                        if (panel != null)
                          IconButton(
                            tooltip: widget.iconPanelTitle ?? l10n.showAll,
                            style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (context) =>
                                  _PanelDialog(title: widget.iconPanelTitle ?? '', child: panel(context)),
                            ),
                            icon: const Icon(Icons.grid_view_rounded),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (rank != null) _RankChip(rank: rank, highest: widget.highestRank),
                if (widget.actions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, action) in widget.actions.indexed) ...[
                        if (index > 0) const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: action.tooltip,
                          onPressed: action.onPressed,
                          icon: Icon(action.icon),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ],
        ),
        if (widget.stats.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              for (final stat in widget.stats) ...[
                Expanded(
                  child: ProfileTile(
                    color: artwork ? _artworkTile : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(stat.label, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                        const SizedBox(height: 2),
                        Text(stat.value, style: theme.textTheme.titleMedium),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (widget.statGroups.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => setState(() => _open = !_open),
                  icon: AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: Motion.spring.duration,
                    curve: Motion.spring,
                    child: const Icon(Icons.expand_more),
                  ),
                  label: Text(l10n.allStats),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Boxes on artwork: darker instead of the usual gray, so any color underneath still shows.
const _artworkTile = Color(0x73000000);

/// Text straight on artwork gets a shadow, like on the website, so it reads on any color.
TextStyle? _shadowed(TextStyle? style, {required bool artwork}) =>
    artwork ? style?.copyWith(shadows: const [Shadow(color: Color(0xCC000000), blurRadius: 4)]) : style;

/// Dim text, a bit brighter on artwork.
Color _mutedOn(ThemeData theme, {required bool artwork}) =>
    artwork ? theme.colorScheme.onSurface.withValues(alpha: 0.85) : theme.colorScheme.onSurfaceVariant;

/// The banner blurred and dim behind the top of the card, like video thumbnails on level cards.
class _BlurredBanner extends StatelessWidget {
  const _BlurredBanner({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: Opacity(
      opacity: 0.25,
      child: Image(
        image: DiskCachedImage(url, maxWidth: 192, blurSigma: 1.5),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stack) => const SizedBox.shrink(),
      ),
    ),
  );
}

/// The banner along the top of a card with its own artwork, fading into it.
class _BannerStrip extends StatelessWidget {
  const _BannerStrip({required this.url});

  final String url;

  static const _height = 152.0;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: 0,
    height: _height,
    child: ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xA6000000), Color(0x80000000), Color(0x00000000)],
        stops: [0, 0.5, 1],
      ).createShader(bounds),
      child: Image(
        image: DiskCachedImage(url),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stack) => const SizedBox.shrink(),
      ),
    ),
  );
}

/// One button at the top right of the header.
class ProfileAction {
  const ProfileAction({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
}

/// "#1" rank chip (same look as on the passes page). Medal colors for 1–3; hovering shows the highest rank.
class _RankChip extends StatelessWidget {
  const _RankChip({required this.rank, this.highest});

  final int rank;
  final ({int rank, DateTime date})? highest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final best = highest;
    final tip = best == null
        ? l10n.rankedScoreRank
        : rank > 0 && rank <= best.rank
        ? l10n.atHighestRankRight
        : l10n.highestRank(best.rank, formatDate(best.date));
    return HoverTip(
      message: tip,
      child: ValueBox(
        child: Text(
          rank > 0 ? '#${formatNumber(rank)}' : l10n.unranked,
          style: theme.textTheme.titleLarge?.copyWith(
            color: SignalColors.medal(rank) ?? theme.colorScheme.onSecondaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// One slot icon with its count (small number at the bottom right).
class IconSlotView extends StatelessWidget {
  const IconSlotView({super.key, required this.slot, this.size = 40});

  final IconSlot slot;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = slot.iconUrl;
    return HoverTip(
      message: slot.tooltip ?? '',
      child: SizedBox(
        width: size + 4,
        height: size + 4,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox.square(
              dimension: size,
              child: icon != null
                  ? NetworkIcon(icon, size: size)
                  : Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        slot.letter,
                        style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: Corners.small),
                child: Text(
                  '${slot.badge}',
                  style: theme.textTheme.labelSmallEmphasized?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dialog opened from the icon row button.
class _PanelDialog extends StatelessWidget {
  const _PanelDialog({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: _DialogScroll(child: child),
    actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.close))],
  );
}

/// Every stat group next to each other, in as many columns as fit. Groups stay whole and in order,
/// spread so that the columns end up about equally long.
class _StatColumns extends StatelessWidget {
  const _StatColumns({required this.groups, required this.onArtwork, this.onOpenPass});

  final List<StatGroup> groups;
  final bool onArtwork;
  final void Function(int passId)? onOpenPass;

  static const _gap = 16.0;
  static const _minWidth = 280.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = ((constraints.maxWidth + _gap) / (_minWidth + _gap)).floor().clamp(1, 3);
        final columns = splitEvenly([for (final group in groups) group.rows.length + 2], count);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: _gap,
          children: [
            for (final (:start, :end) in columns)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: _gap,
                  children: [
                    for (final group in groups.sublist(start, end))
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          Text(group.label, style: _shadowed(theme.textTheme.titleSmall, artwork: onArtwork)),
                          ProfileTile(
                            color: onArtwork ? _artworkTile : null,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Column(
                              children: [
                                for (final row in group.rows)
                                  _StatLine(row: row, onOpenPass: onOpenPass, onArtwork: onArtwork),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Cuts a list into at most [count] runs, keeping the longest run as short as possible.
@visibleForTesting
List<({int start, int end})> splitEvenly(List<int> lengths, int count) {
  List<({int start, int end})> split(int limit) {
    final runs = <({int start, int end})>[];
    var start = 0, sum = 0;
    for (final (index, length) in lengths.indexed) {
      if (sum + length > limit && index > start) {
        runs.add((start: start, end: index));
        (start, sum) = (index, 0);
      }
      sum += length;
    }
    return [...runs, if (lengths.isNotEmpty) (start: start, end: lengths.length)];
  }

  var limit = lengths.fold(0, max);
  while (split(limit).length > count) {
    limit++;
  }
  return split(limit);
}

class _DialogScroll extends StatefulWidget {
  const _DialogScroll({required this.child});

  final Widget child;

  @override
  State<_DialogScroll> createState() => _DialogScrollState();
}

class _DialogScrollState extends State<_DialogScroll> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SmoothScrollbar(
    controller: _scroll,
    builder: (context, behavior) => ScrollConfiguration(
      behavior: behavior,
      // Leave room on the right for the scrollbar.
      child: SingleChildScrollView(controller: _scroll, padding: const EdgeInsets.only(right: 16), child: widget.child),
    ),
  );
}

/// One "Total passes   326" line. Lines tied to a pass get a button to it.
class _StatLine extends StatelessWidget {
  const _StatLine({required this.row, required this.onArtwork, this.onOpenPass});

  final StatRow row;
  final bool onArtwork;
  final void Function(int passId)? onOpenPass;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final passId = row.passId;
    final open = onOpenPass;
    final value = Text(row.value, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              row.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: _mutedOn(theme, artwork: onArtwork)),
            ),
          ),
          const SizedBox(width: 12),
          if (row.tooltip case final tip?) HoverTip(message: tip, child: value) else value,
          if (passId != null && open != null)
            IconButton(
              tooltip: l10n.viewPass,
              // Keep the button small so lines with one are as tall as the others.
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 22),
              iconSize: 16,
              onPressed: () => open(passId),
              icon: const Icon(Icons.open_in_new),
            ),
        ],
      ),
    );
  }
}

/// Curation types by group with level counts (opened from the creator icon row button).
class CurationPanel extends StatelessWidget {
  const CurationPanel({super.key, required this.types, required this.counts});

  final List<FacetItem> types;
  final Map<int, int> counts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = <String, List<FacetItem>>{};
    for (final type in types) {
      if ((counts[type.id] ?? 0) <= 0) continue;
      groups.putIfAbsent(type.group ?? l10n.other, () => []).add(type);
    }
    return SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in groups.entries) ...[
            Text(entry.key, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final type in entry.value)
                  InfoChip(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [NetworkIcon(type.icon, size: 16), Text('${type.name}  ${counts[type.id]}')],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

/// Creator verification chip (allowed, conditional, pending, declined). Conditions show on hover.
class VerificationBadge extends StatelessWidget {
  const VerificationBadge({super.key, required this.label, required this.color, this.conditions});

  final String label;
  final Color color;
  final String? conditions;

  @override
  Widget build(BuildContext context) {
    final text = conditions;
    final hasConditions = text != null && text.isNotEmpty;
    return InfoChip(
      label: label,
      color: color,
      tip: hasConditions ? l10n.uploadConditions(text) : l10n.levelUploadPermission,
      trailingIcon: hasConditions ? Icons.info_outline : null,
    );
  }
}

/// Small progress indicator used like a button while loading.
class ProfileLoading extends StatelessWidget {
  const ProfileLoading({super.key, this.height = 120});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: const Center(child: LoadingIndicator()),
  );
}

/// Collapsible group row (tournament series or event): chevron, title, count.
class ProfileGroupRow extends StatelessWidget {
  const ProfileGroupRow({
    super.key,
    required this.title,
    required this.count,
    required this.open,
    required this.onTap,
    this.trailing,
    this.leading,
  });

  final String title;
  final int count;
  final bool open;
  final VoidCallback onTap;
  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HoverCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          AnimatedRotation(
            turns: open ? 0.25 : 0,
            duration: Motion.spring.duration,
            curve: Motion.spring,
            child: Icon(Icons.chevron_right, color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          if (leading case final l?) ...[l, const SizedBox(width: 8)],
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
          ),
          ?trailing,
          const SizedBox(width: 8),
          InfoChip(label: '$count'),
        ],
      ),
    );
  }
}
