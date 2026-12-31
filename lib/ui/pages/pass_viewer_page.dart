import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/image_cache_store.dart';
import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/models/pass.dart';
import '../../core/tuf_api_client.dart';
import '../../core/web_adofai.dart';
import '../widgets/common.dart';
import '../widgets/context_menu.dart';
import '../widgets/detail_notes.dart';
import '../widgets/embedded_page.dart';
import '../widgets/embedded_video.dart';
import '../widgets/side_by_side.dart';
import '../widgets/hover_tip.dart';
import '../widgets/labels.dart';
import '../widgets/level_card.dart';
import '../widgets/motion.dart';
import 'profile/profile_navigation.dart';
import '../widgets/pass_badges.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/video_backdrop.dart';
import '../widgets/smooth_scroll.dart';
import 'level_viewer_page.dart' show sideGap, videoKey;
import '../app_shortcuts.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/page_layout.dart';
import '../theme.dart';

/// Pass details: level, player, score and judgements, video.
/// Opens when a row of a level's leaderboard is tapped.
class PassViewerPage extends StatefulWidget {
  const PassViewerPage({super.key, required this.level, required this.pass, this.detail});

  final Level level;
  final LevelPass pass;

  /// Pass details the caller already fetched (ranked score contribution, rank); skips refetching if given.
  final PassDetail? detail;

  static Future<void> open(BuildContext context, {required Level level, required LevelPass pass, PassDetail? detail}) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => PassViewerPage(level: level, pass: pass, detail: detail),
        ),
      );

  @override
  State<PassViewerPage> createState() => _PassViewerPageState();
}

class _PassViewerPageState extends State<PassViewerPage> {
  final _scroll = SmoothScrollController();
  PlayerProfile? _player;
  late PassDetail? _detail = widget.detail;
  bool _started = false;

  /// Whether both requests finished (successfully or not), so the score line stops saying "Loading".
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Ranked score and rank are fetched separately. On failure the pass itself is still shown.
  Future<void> _load({bool refresh = false}) async {
    final api = AppScope.of(context).api;
    if (refresh) setState(() => _loaded = false);
    await Future.wait([if (refresh || _detail == null) _loadDetail(api), _loadPlayer(api)]);
    if (mounted) setState(() => _loaded = true);
  }

  /// What this pass adds to the ranked score, and the player's rank.
  Future<void> _loadDetail(TufApiClient api) async {
    try {
      final detail = await api.getPass(widget.pass.id);
      if (mounted) setState(() => _detail = detail);
    } on Object {
      // The pass is still shown without its score contribution.
    }
  }

  /// The player's top difficulty and pass count.
  Future<void> _loadPlayer(TufApiClient api) async {
    try {
      final player = await api.getPlayer(widget.pass.playerId);
      if (mounted) setState(() => _player = player);
    } on Object {
      // Name and country are already in the pass.
    }
  }

  @override
  Widget build(BuildContext context) {
    final pass = widget.pass;
    // Lists may leave out likes, comments and the replay, so they come from the fetched details when there.
    final full = _detail?.pass ?? pass;
    // Auto-submitted passes have a recording of the play instead of a video.
    final media = switch (pass.videoLink) {
      _ when full.isAutoSubmitted => _PassReplay(
        url: WebAdofai.replayUrl(runId: full.replayId, passId: pass.id, levelId: widget.level.id),
        loading: _detail == null && !_loaded,
        level: widget.level,
      ),
      final link? => _PassVideo(videoLink: link),
      null => null,
    };

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: () => _load(refresh: true), searchable: false),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(l10n.playersPass(pass.playerName)),
          actions: [
            IconButton(tooltip: l10n.refresh, onPressed: () => _load(refresh: true), icon: const Icon(Icons.refresh)),
            CopyLinkButton(text: 'https://tuforums.com/passes/${pass.id}'),
            IconButton(
              tooltip: l10n.openInBrowser,
              onPressed: () => AppScope.of(context).openLink('https://tuforums.com/passes/${pass.id}'),
              icon: const Icon(Icons.open_in_new),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: ContextMenuHost(
          child: SmoothScrollbar(
            controller: _scroll,
            toTopButton: true,
            builder: (context, behavior) => CustomScrollView(
            controller: _scroll,
            scrollBehavior: behavior,
            slivers: [
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  // Tapping opens the level details.
                  child: LevelCard(level: widget.level, compact: false),
                ),
              ),
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  // Pass on the left, player at the top right with the video below.
                  // The video fills the right column and the pass column on the left stretches to its height.
                  child: SideBySide(
                    gap: sideGap,
                    left: _PassDetails(pass: pass, likes: full.likes),
                    right: (context, videoHeight) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PlayerCard(pass: pass, player: _player, detail: _detail, loading: !_loaded),
                        if (media != null) ...[
                          const SizedBox(height: sideGap),
                          // If the left column is taller, the video takes the extra space.
                          Expanded(
                            child: SizedBox(key: videoKey, height: videoHeight, child: media),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // What the player wrote about the pass.
              for (final (icon, title, text) in [
                (Icons.speed, l10n.feelingExplanation, full.feelingExplanation),
                (Icons.notes, l10n.passComment, full.details),
              ])
                if (text != null)
                  PageSection(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: NoteCard(icon: icon, title: title, text: text),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 32)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The player behind the pass. Score and rank fill in as they arrive.
class _PlayerCard extends StatelessWidget {
  const _PlayerCard({required this.pass, required this.player, required this.detail, required this.loading});

  final LevelPass pass;
  final PlayerProfile? player;
  final PassDetail? detail;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final player = this.player;
    final score = detail?.score;

    // Tapping opens the player page.
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => ProfileNavigation.openPlayer(context, pass.playerId),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ProfileAvatar(
                avatar: AvatarUrls(
                  primary: player?.avatar ?? pass.playerAvatar,
                  fallback: player?.avatarFallback ?? pass.playerAvatarFallback,
                ),
                size: 56,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: SlideOverflow(
                            child: slidingText(pass.playerName, style: theme.textTheme.titleLargeEmphasized),
                          ),
                        ),
                        const SizedBox(width: 8),
                        CountryFlag(country: pass.country, height: 16),
                      ],
                    ),
                    const SizedBox(height: 4),
                    FadeSwitcher(
                      alignment: Alignment.centerLeft,
                      child: player == null && score == null
                          ? Text(
                              loading ? l10n.loadingScore : l10n.couldntLoadTheScore,
                              key: ValueKey(loading),
                              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                            )
                          : Row(
                              key: const ValueKey('score'),
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(
                                  formatScore(score?.current ?? player?.rankedScore ?? 0),
                                  style: theme.textTheme.titleMedium,
                                ),
                                // What this pass adds to the ranked score (same notation as the website).
                                if (score != null && score.countsForRanked && score.impact > 0) ...[
                                  const SizedBox(width: 8),
                                  ImpactChip(text: '+${formatScore(score.impact)}', positive: true),
                                ] else if (score != null && !score.countsForRanked && score.potentialImpact > 0) ...[
                                  const SizedBox(width: 8),
                                  ImpactChip(text: '+${formatScore(score.potentialImpact)}', positive: false),
                                ],
                                if (player?.topDifficulty case final top?) ...[
                                  const SizedBox(width: 12),
                                  HoverTip(
                                    message: l10n.topDifficultyCleared,
                                    child: Text(top, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                                  ),
                                ],
                                if (player != null) ...[
                                  const SizedBox(width: 12),
                                  HoverTip(
                                    message: l10n.worldsFirstClearCount(player.worldsFirstCount),
                                    child: Text(
                                      l10n.passCount(player.totalPasses),
                                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                    // Ranked score without this pass, unless it makes no difference.
                    if (score != null &&
                        score.previous > 0 &&
                        formatScore(score.previous) != formatScore(score.current))
                      HoverTip(
                        message: l10n.rankedScoreWithoutThis,
                        child: Text(
                          formatScore(score.previous),
                          style: theme.textTheme.bodySmall?.copyWith(color: muted),
                        ),
                      ),
                    if (pass.clearedAt case final date?) ...[
                      const SizedBox(height: 4),
                      Text(l10n.clearedOn(formatDate(date)), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              // Only one rank is shown: the overall rank, as on the website.
              FadeSwitcher(
                scale: true,
                child: (detail?.rank ?? 0) == 0
                    ? const SizedBox(key: ValueKey('none'))
                    : HoverTip(
                        key: const ValueKey('rank'),
                        message: l10n.overallRank,
                        child: ValueBox(
                          child: Text(
                            '#${formatNumber(detail!.rank)}',
                            style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                          ),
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

/// Score, accuracy, speed, difficulty and judgements.
class _PassDetails extends StatelessWidget {
  const _PassDetails({required this.pass, required this.likes});

  final LevelPass pass;

  /// null until the details arrive, if the list didn't include it.
  final int? likes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final flags = passFlags(pass);
    final divider = Divider(height: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5));
    final stats = [
      _StatRow(label: l10n.score, value: formatScore(pass.score)),
      _StatRow(
        label: l10n.accuracy,
        value: formatAccuracy(pass.accuracy),
        glow: pass.isPureXPerfect
            ? (JudgementColors.platinum, JudgementColors.platinumGlow)
            : pass.isPurePerfect
            ? (JudgementColors.purePerfect, JudgementColors.purePerfect)
            : null,
      ),
      _StatRow(label: l10n.speed, value: '${formatSpeed(pass.speed)}x'),
      // Rows without a rating are left out.
      if (pass.feelingRating case final feeling?) _StatRow(label: l10n.feelingRating, value: feeling),
      if (pass.expectedRating case final expected?) _StatRow(label: l10n.expectedRating, value: expected),
    ];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            // At the top right, like on the website.
            Container(
              height: 52,
              alignment: Alignment.centerRight,
              child: _Likes(count: likes),
            ),
            divider,
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  // Same height as the right column, so the spare space is split above and below.
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final (index, stat) in stats.indexed)
                      Padding(
                        padding: EdgeInsets.only(bottom: index == stats.length - 1 ? 0 : 12),
                        child: stat,
                      ),
                    if (flags.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      divider,
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final flag in flags) PassFlagChip(label: flag.label, tip: flag.tip, color: flag.color),
                        ],
                      ),
                    ],
                    if (pass.judgements case final judgements?) ...[
                      const SizedBox(height: 16),
                      _JudgementBox(
                        judgements: judgements,
                        xPerfect: pass.showsXPerfect,
                        combined: pass.showsCombinedPerfects,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Likes extends StatelessWidget {
  const _Likes({required this.count});

  /// null while it isn't known yet.
  final int? count;

  @override
  Widget build(BuildContext context) => HoverTip(
    message: l10n.likes,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Text(count == null ? '-' : formatNumber(count!), style: Theme.of(context).textTheme.titleMedium),
        const Icon(Icons.favorite_border, size: 22),
      ],
    ),
  );
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value, this.glow});

  final String label;
  final String value;

  /// Text color and glow color, to highlight special values like a pure perfect accuracy.
  final (Color, Color)? glow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const Spacer(),
        ValueBox(
          child: Text(
            value,
            style: (glow == null ? theme.textTheme.labelLarge : theme.textTheme.labelLargeEmphasized)?.copyWith(
              color: glow?.$1 ?? theme.colorScheme.onSecondaryContainer,
              shadows: [if (glow case (_, final light)) Shadow(color: light.withValues(alpha: 0.8), blurRadius: 10)],
            ),
          ),
        ),
      ],
    );
  }
}

/// Judgement counts. Like the website: early/perfect/late on top, the farther-off judgements below.
class _JudgementBox extends StatelessWidget {
  const _JudgementBox({required this.judgements, required this.xPerfect, this.combined = false});

  final PassJudgements judgements;

  /// X-Perfect passes add Perfect−/Perfect+ to the top row (same layout as the website).
  final bool xPerfect;

  /// Perfect− and Perfect+ recorded together: one Perfect cell before the center XPerfect.
  final bool combined;

  static const _maxCellWidth = 88.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    (Judgement, int) cell(Judgement judgement, int value) => (judgement, value);
    final near = [
      cell(Judgement.earlyPerfect, judgements.earlyPerfect),
      if (xPerfect && combined) cell(Judgement.perfectBand, judgements.perfectBand),
      if (xPerfect && !combined) cell(Judgement.perfectMinus, judgements.perfectMinus),
      cell(Judgement.perfect, judgements.perfect),
      if (xPerfect && !combined) cell(Judgement.perfectPlus, judgements.perfectPlus),
      cell(Judgement.latePerfect, judgements.latePerfect),
    ];
    final far = [
      cell(Judgement.tooEarly, judgements.earlyDouble),
      cell(Judgement.early, judgements.earlySingle),
      cell(Judgement.late, judgements.lateSingle),
      cell(Judgement.tooLate, judgements.lateDouble),
    ];
    final columns = max(near.length, far.length);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: Corners.medium,
      ),
      child: Column(
        children: [
          Text(l10n.judgements, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          // Cells of one width in both rows, or the length of each label would decide where its number stands.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _maxCellWidth * columns),
            child: Column(
              spacing: 8,
              children: [
                for (final row in [near, far])
                  Row(
                    children: [
                      if (row.length < columns) Spacer(flex: columns - row.length),
                      for (final (judgement, value) in row)
                        Expanded(
                          flex: 2,
                          child: _Judgement(
                            label: judgement.labelIn(xPerfect: xPerfect),
                            value: value,
                            color: JudgementColors.of(judgement, xPerfect: xPerfect),
                            big: judgement == Judgement.perfect,
                          ),
                        ),
                      if (row.length < columns) Spacer(flex: columns - row.length),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Judgement extends StatelessWidget {
  const _Judgement({required this.label, required this.value, required this.color, this.big = false});

  final String label;
  final int value;
  final Color color;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Long labels shrink in a narrow window rather than run into the next one.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        const SizedBox(height: 2),
        Text(
          formatNumber(value),
          style: (big ? theme.textTheme.titleMediumEmphasized : theme.textTheme.titleSmallEmphasized)?.copyWith(
            color: color,
          ),
        ),
      ],
    );
  }
}

/// Pass video, played in the app like on the level page.
class _PassVideo extends StatefulWidget {
  const _PassVideo({required this.videoLink});

  final String videoLink;

  @override
  State<_PassVideo> createState() => _PassVideoState();
}

class _PassVideoState extends State<_PassVideo> {
  bool _failed = false;

  @override
  void didUpdateWidget(_PassVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoLink != widget.videoLink) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final embed = !_failed && EmbeddedVideo.canPlay(widget.videoLink);

    // The player already shows the video title. Sized by the parent's box.
    return ClipRRect(
      borderRadius: Corners.medium,
      child: SizedBox.expand(
        child: embed
            ? ColoredBox(
                color: Colors.black,
                child: EmbeddedVideo(
                  videoLink: widget.videoLink,
                  onUnavailable: () {
                    if (mounted) setState(() => _failed = true);
                  },
                ),
              )
            : Container(
                color: theme.colorScheme.surfaceContainerHighest,
                child: Center(
                  child: TextButton.icon(
                    onPressed: () => app.openLink(widget.videoLink),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(l10n.watchVideoInBrowser),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Replay of an auto-submitted pass in Web ADOFAI's player: the level with the player's key presses and judgements.
/// Like the website, it only loads when asked, since it downloads the level.
class _PassReplay extends StatefulWidget {
  const _PassReplay({required this.url, required this.loading, required this.level});

  /// null while [loading], or if the pass has no recording.
  final String? url;
  final bool loading;

  /// Its thumbnail stands in for the replay's until it is opened.
  final Level level;

  @override
  State<_PassReplay> createState() => _PassReplayState();
}

class _PassReplayState extends State<_PassReplay> {
  bool _open = false;
  bool _failed = false;

  @override
  void didUpdateWidget(_PassReplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = widget.url;

    // Sized by the parent's box.
    return ClipRRect(
      borderRadius: Corners.medium,
      child: SizedBox.expand(
        child: _open && !_failed && url != null
            ? ColoredBox(
                color: Colors.black,
                child: EmbeddedPage(
                  url: url,
                  onUnavailable: () {
                    if (mounted) setState(() => _failed = true);
                  },
                ),
              )
            : ColoredBox(
                color: theme.colorScheme.surfaceContainerHighest,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ThumbnailBuilder(
                      videoLink: widget.level.videoLink,
                      levelId: widget.level.id,
                      builder: (context, url) => url == null
                          ? const SizedBox.shrink()
                          : Image(
                              image: DiskCachedImage(url, maxWidth: 640),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              // Darkened so the button and texts stay readable.
                              color: Colors.black.withValues(alpha: 0.5),
                              colorBlendMode: BlendMode.srcATop,
                              errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                            ),
                    ),
                    Center(
                      child: switch (url) {
                        null when widget.loading => const LoadingIndicator.contained(),
                        null => Text(
                          l10n.noReplay,
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                        final url when _failed => TextButton.icon(
                          onPressed: () => AppScope.of(context).openLink(url),
                          icon: const Icon(Icons.open_in_new),
                          label: Text(l10n.watchReplayInBrowser),
                        ),
                        _ => FilledButton.icon(
                          onPressed: () => setState(() => _open = true),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(l10n.playReplay),
                        ),
                      },
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
