import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/models/level_detail.dart';
import '../theme.dart';
import 'common.dart';
import 'detail_notes.dart';
import 'hover_tip.dart';
import 'labels.dart';
import 'level_card.dart';
import 'level_popups.dart';
import 'menu.dart';
import 'motion.dart';
import 'name_link.dart';
import 'slide_overflow.dart';
import 'video_backdrop.dart';

/// Header of the level details page: what the level is, what was written about it, and a row of things to do with it.
///
/// Unlike [LevelCard] it has no fixed height, so nothing has to scroll or shrink to fit. New features go in
/// [_Actions] as another button, with a [PopupAnchor] if they show more.
class LevelBanner extends StatelessWidget {
  const LevelBanner({super.key, required this.level, this.detail, this.appearances});

  final Level level;

  /// The descriptions and histories, once loaded.
  final LevelDetail? detail;

  /// Packs and tournaments with this level, once loaded.
  final LevelAppearances? appearances;

  static const _padding = 20.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final notes = [
      if (detail?.curationDescription case final text?)
        (icon: Icons.auto_awesome_outlined, title: l10n.curationDescription, text: text),
      if (detail?.creatorDescription case final text?)
        (icon: Icons.handyman_outlined, title: l10n.creatorDescription, text: text),
    ];

    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: Corners.large,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (level.videoLink case final link?) Positioned.fill(child: VideoBackdrop(videoLink: link, hovered: false)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedSize(
                duration: Motion.medium,
                curve: Motion.curve,
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.all(_padding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      _Info(level: level, detail: detail),
                      if (notes.isNotEmpty) Appear(child: NotePanel(notes: notes)),
                    ],
                  ),
                ),
              ),
              _Actions(level: level, detail: detail, appearances: appearances),
            ],
          ),
        ],
      ),
    );
  }
}

/// The level card's columns with more room: difficulty, names with tags and numbers, creators, and the curations
/// where the card has its buttons.
class _Info extends StatelessWidget {
  const _Info({required this.level, required this.detail});

  final Level level;
  final LevelDetail? detail;

  static const _gap = 16.0;

  /// Puts the creators right under where the card shows them.
  static const _rightWidth = 540.0;

  /// Keeps about half the banner for the names in narrow windows.
  static const _rightShare = 0.49;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final curations = AppScope.of(context).levels.curationCatalog?.resolve(level.curationTypeIds) ?? const [];
    final creator = level.creatorDisplay ?? l10n.noCreatorInfo;

    return LayoutBuilder(
      builder: (context, constraints) {
        final rightWidth = min(_rightWidth, constraints.maxWidth * _rightShare);
        final roomy = rightWidth >= 400;
        return Row(
          spacing: _gap,
          children: [
            _Difficulty(level: level, detail: detail),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SlideOverflow(
                    child: slidingText(
                      ['#${level.id}', if (level.artist.isNotEmpty) level.artist].join(' - '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                    ),
                  ),
                  SlideOverflow(child: slidingText(level.song, style: theme.textTheme.titleLargeEmphasized)),
                  const SizedBox(height: 8),
                  _TagLine(level: level),
                ],
              ),
            ),
            SizedBox(
              width: rightWidth,
              child: Row(
                spacing: _gap,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(l10n.creator, style: theme.textTheme.labelSmall?.copyWith(color: muted)),
                        HoverTip(
                          message: creator,
                          child: SlideOverflow(
                            child: CreatorLinks(level: level, style: theme.textTheme.bodyLarge, fallback: creator),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (curations.isNotEmpty)
                    Row(
                      spacing: roomy ? 8 : 4,
                      children: [
                        for (final curation in curations)
                          HoverTip(
                            message: l10n.curation(curation.name),
                            child: NetworkIcon(curation.icon, size: roomy ? 44 : 32),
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

/// Difficulty icon with its base score below, and like the website the change history on its corner.
class _Difficulty extends StatelessWidget {
  const _Difficulty({required this.level, required this.detail});

  final Level level;
  final LevelDetail? detail;

  static const _size = 76.0;
  static const _iconSize = 68.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = this.detail;
    final override = level.baseScoreOverride;
    final score = override ?? level.difficulty?.baseScore ?? 0;
    final scoreText = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text('${formatNumber(score)} PP', style: theme.textTheme.labelMedium),
    );

    return SizedBox(
      width: _size,
      child: Column(
        spacing: 2,
        children: [
          SizedBox.square(
            dimension: _size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                DifficultyIcon(level: level, size: _iconSize),
                if (detail != null && detail.hasHistory)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Appear(child: _HistoryButton(detail: detail)),
                  ),
              ],
            ),
          ),
          if (score > 0)
            override == null ? scoreText : HoverTip(message: l10n.baseScoreOverridePP(override), child: scoreText),
        ],
      ),
    );
  }
}

/// Small round button that opens the difficulty and curation changes.
class _HistoryButton extends StatelessWidget {
  const _HistoryButton({required this.detail});

  final LevelDetail detail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupAnchor(
      children: [PopupContent(child: LevelHistory(detail: detail))],
      builder: (context, open, toggle) => HoverTip(
        message: l10n.changeHistory,
        child: Material(
          color: open ? colors.secondaryContainer : colors.surfaceContainerHighest,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Icon(
                Icons.history,
                size: 18,
                semanticLabel: l10n.changeHistory,
                color: open ? colors.onSecondaryContainer : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tags on the left and time, tiles and BPM on the right, like the card. In narrow windows the numbers get their own
/// line, so some tags stay visible.
class _TagLine extends StatelessWidget {
  const _TagLine({required this.level});

  final Level level;

  static const _oneLineWidth = 360.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final meta = LevelMeta(level: level, maxWidth: min(LevelMeta.defaultMaxWidth, constraints.maxWidth));
      final tags = level.tags.isEmpty ? null : _Tags(tags: level.tags);
      if (constraints.maxWidth >= _oneLineWidth) {
        return Row(
          spacing: 16,
          children: [
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: tags),
            ),
            meta,
          ],
        );
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [?tags, meta]);
    },
  );
}

/// The tag icons. Pressing them lists the tags with their names.
class _Tags extends StatelessWidget {
  const _Tags({required this.tags});

  final List<LevelTag> tags;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupAnchor(
      children: [
        PopupContent(
          title: l10n.levelTags,
          child: LevelTagList(tags: tags),
        ),
      ],
      builder: (context, open, toggle) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: Corners.small,
          onTap: toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Container(
                decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: Corners.small),
                child: AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: Motion.spring.duration,
                  curve: Motion.spring,
                  child: Icon(
                    Icons.arrow_drop_down,
                    size: 24,
                    semanticLabel: l10n.levelTags,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              Flexible(
                child: SlideOverflow(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [for (final tag in tags) LevelTagBadge(tag: tag, size: 24)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bottom row: links and more info on the left, the download on the right.
class _Actions extends StatelessWidget {
  const _Actions({required this.level, required this.detail, required this.appearances});

  final Level level;
  final LevelDetail? detail;
  final LevelAppearances? appearances;

  /// Below this width the buttons that open a list only show their icon.
  static const _labelWidth = 1000.0;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final colors = Theme.of(context).colorScheme;
    final weeks = detail?.weeks ?? const [];
    final packs = appearances?.packs ?? const [];
    final tournaments = appearances?.tournaments ?? const [];

    return Container(
      // Slightly darker than the picture, so the row reads as one bar.
      color: colors.surface.withValues(alpha: 0.4),
      padding: const EdgeInsets.fromLTRB(12, 8, LevelBanner._padding, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final labels = constraints.maxWidth >= _labelWidth;
          return Row(
            spacing: 16,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (level.videoLink case final video?)
                      TextButton.icon(
                        onPressed: () => app.openLink(video),
                        icon: const Icon(Icons.smart_display_outlined),
                        label: Text(l10n.watchVideo),
                      ),
                    if (level.workshopLink case final workshop?)
                      TextButton.icon(
                        onPressed: () => app.openLink(workshop),
                        icon: const Icon(Icons.sports_esports_outlined),
                        label: Text(l10n.steamWorkshop),
                      ),
                    // These come after the level, so they are last and don't move the others.
                    if (weeks.isNotEmpty)
                      _ListButton(
                        icon: Icons.calendar_month_outlined,
                        label: l10n.weeklyAppearances,
                        showLabel: labels,
                        children: [
                          PopupContent(
                            title: l10n.weeklyAppearances,
                            child: WeekList(weeks: weeks),
                          ),
                        ],
                      ),
                    if (packs.isNotEmpty)
                      _ListButton(
                        icon: Icons.inventory_2_outlined,
                        label: l10n.packAppearances,
                        showLabel: labels,
                        children: [
                          PopupContent(title: l10n.packAppearances),
                          for (final pack in packs) PackMenuItem(pack: pack),
                        ],
                      ),
                    if (tournaments.isNotEmpty)
                      _ListButton(
                        icon: Icons.emoji_events_outlined,
                        label: l10n.tournamentAppearances,
                        showLabel: labels,
                        children: [
                          PopupContent(title: l10n.tournamentAppearances),
                          for (final placement in tournaments) TournamentMenuItem(placement: placement),
                        ],
                      ),
                  ],
                ),
              ),
              if (level.likes > 0)
                InfoChip(icon: Icons.favorite_border, label: formatNumber(level.likes), tip: l10n.likes),
              LevelDownloadInfo(level: level),
              // The progress shown while downloading fills this width.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 148),
                child: LevelInstallButton(level: level),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A button of the bottom row that opens a list.
class _ListButton extends StatelessWidget {
  const _ListButton({required this.icon, required this.label, required this.showLabel, required this.children});

  final IconData icon;
  final String label;
  final bool showLabel;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Appear(
    child: PopupAnchor(
      children: children,
      builder: (context, open, toggle) => showLabel
          ? TextButton.icon(onPressed: toggle, icon: Icon(icon), label: Text(label))
          : IconButton(
              tooltip: label,
              onPressed: toggle,
              style: ButtonStyle(foregroundColor: WidgetStatePropertyAll(Theme.of(context).colorScheme.primary)),
              iconSize: 20,
              icon: Icon(icon),
            ),
    ),
  );
}
