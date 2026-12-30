import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/image_cache_store.dart';
import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/models/level_detail.dart';
import '../../core/models/pass.dart';
import '../../core/tuf_api_client.dart';
import '../widgets/common.dart';
import '../widgets/corner_button.dart';
import '../widgets/embedded_video.dart';
import '../widgets/side_by_side.dart';
import '../widgets/labels.dart';
import '../widgets/level_banner.dart';
import '../widgets/level_info_dialog.dart';
import 'browse_page.dart';
import 'pass_viewer_page.dart';
import 'profile/profile_navigation.dart';
import 'web_adofai_page.dart';
import '../widgets/motion.dart';
import '../widgets/name_link.dart';
import '../widgets/pass_row.dart';
import '../widgets/slide_overflow.dart';
import '../widgets/smooth_scroll.dart';
import '../app_shortcuts.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/page_layout.dart';
import '../theme.dart';

/// Level details: banner, pass summary, video and leaderboard.
/// Opens on top when a level card is tapped in a list or pack.
class LevelViewerPage extends StatefulWidget {
  const LevelViewerPage({super.key, required this.level});

  final Level level;

  static Future<void> open(BuildContext context, Level level) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => LevelViewerPage(level: level)));

  @override
  State<LevelViewerPage> createState() => _LevelViewerPageState();
}

class _LevelViewerPageState extends State<LevelViewerPage> {
  final _scroll = SmoothScrollController();
  final _passSearch = TextEditingController();
  final _showSongInBar = ValueNotifier<bool>(false);

  late Level _level = widget.level;
  LevelDetail? _detail;
  LevelAppearances? _appearances;
  LevelPassSummary? _summary;
  bool _loading = true;
  String? _error;

  LevelPassSort _passSort = LevelPassSort.score;
  bool _passDescending = true;
  bool _hideReclears = true;
  String _passQuery = '';

  bool _started = false;

  /// Incremented on reload and sort/filter changes so updated leaderboard rows replay the entrance animation.
  int _listVersion = 0;

  /// Rows before this index were already shown for [_listVersion].
  int _shownCount = 0;
  bool _shownUpdateScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final show = _scroll.offset > 140;
    if (_showSongInBar.value != show) _showSongInBar.value = show;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope can't be read in initState. Load only once.
    if (_started) return;
    _started = true;
    _load();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _passSearch.dispose();
    _showSongInBar.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final api = AppScope.of(context).api;
    // Levels from packs carry partial info, so fetch the level again. On failure, keep showing the list info.
    unawaited(_refreshLevel(api));

    try {
      final passes = await api.getLevelPasses(_level.id);
      if (!mounted) return;
      setState(() {
        _summary = LevelPassSummary.of(passes);
        _loading = false;
        _listVersion++;
        _shownCount = 0;
      });
    } on Object catch (e) {
      // Unexpected errors too, so the leaderboard never stays loading forever.
      if (!mounted) return;
      setState(() {
        _error = TufApiException.messageOf(e);
        _loading = false;
      });
    }
  }

  Future<void> _refreshLevel(TufApiClient api) async {
    final appearances = api.getLevelAppearances(_level.id);
    try {
      final detail = await api.getLevelDetail(_level.id);
      if (!mounted) return;
      unawaited(AppScope.of(context).library.syncLevelMetadata(detail.level));
      setState(() {
        _level = detail.level;
        _detail = detail;
      });
    } on Object {
      // The banner already has what it needs.
    }
    // Shown after the details, so buttons are only ever added at the end of the banner's row.
    final found = await appearances;
    if (mounted) setState(() => _appearances = found);
  }

  void _updatePassOrder(VoidCallback update) => setState(() {
    update();
    _listVersion++;
    _shownCount = 0;
  });

  void _scheduleShownUpdate(int count) {
    if (_shownUpdateScheduled) return;
    _shownUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shownUpdateScheduled = false;
      if (mounted && !_loading) _shownCount = count;
    });
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final hasPasses = summary != null && summary.passes.isNotEmpty;
    final refreshing = _loading && hasPasses;
    final ranked = summary == null
        ? const <({int rank, LevelPass pass})>[]
        : summary.rankedLeaderboard(
            sort: _passSort,
            descending: _passDescending,
            hideReclears: _hideReclears,
            query: _passQuery,
          );
    if (!_loading && ranked.isNotEmpty && _shownCount < ranked.length) {
      _scheduleShownUpdate(ranked.length);
    }

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: _load, searchable: hasPasses),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: ValueListenableBuilder<bool>(
            valueListenable: _showSongInBar,
            builder: (context, showSong, _) => Row(
              children: [
                Text('#${_level.id}'),
                Expanded(
                  child: AnimatedOpacity(
                    opacity: showSong ? 1 : 0,
                    duration: Motion.fast,
                    curve: Motion.standard,
                    child: Text(
                      '  ·  ${_level.song}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            CopyLinkButton(text: 'https://tuforums.com/levels/${_level.id}'),
            IconButton(
              tooltip: l10n.openInBrowser,
              onPressed: () => AppScope.of(context).openLink('https://tuforums.com/levels/${_level.id}'),
              icon: const Icon(Icons.open_in_new),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SmoothScrollbar(
          controller: _scroll,
          toTopButton: true,
          // It shows the uploaded level, so there has to be one.
          cornerAction: _level.dlLink?.isNotEmpty ?? false
              ? (
                  icon: Icons.play_circle_outline,
                  label: l10n.openInWebAdofai,
                  onPressed: () => WebAdofaiPage.open(context, _level),
                )
              : null,
          builder: (context, behavior) => CustomScrollView(
            controller: _scroll,
            scrollBehavior: behavior,
            slivers: [
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: LevelBanner(level: _level, detail: _detail, appearances: _appearances),
                ),
              ),
              PageSection(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: _Overview(level: _level, summary: summary),
                ),
              ),
              PageSection(
                child: SectionHeader(
                  title: l10n.leaderboard,
                  subtitle: summary == null
                      ? null
                      : l10n.uniquePlayerCount(summary.uniquePlayers) +
                            (summary.totalClears != summary.uniquePlayers
                                ? l10n.totalClearsSuffix(summary.totalClears)
                                : ''),
                  loading: refreshing,
                  trailing: [
                    if (!hasPasses && !_loading && _error == null && summary != null)
                      IconButton(tooltip: l10n.refresh, onPressed: _load, icon: const Icon(Icons.refresh)),
                  ],
                ),
              ),
              if (hasPasses)
                PageSection(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: BrowseSearchBar(
                            controller: _passSearch,
                            hint: l10n.searchByPlayerName,
                            onChanged: (value) => setState(() => _passQuery = value),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SortMenu<LevelPassSort>(
                          values: LevelPassSort.values,
                          labelOf: (sort) => sort.label,
                          selected: _passSort,
                          onChanged: (value) => _updatePassOrder(() => _passSort = value),
                        ),
                        const SizedBox(width: 8),
                        OrderButton(
                          descending: _passDescending,
                          onPressed: () => _updatePassOrder(() => _passDescending = !_passDescending),
                        ),
                        if (summary.totalClears != summary.uniquePlayers) ...[
                          const SizedBox(width: 8),
                          FilterChip(
                            label: Text(l10n.hideReclears),
                            selected: _hideReclears,
                            onSelected: (value) => _updatePassOrder(() => _hideReclears = value),
                          ),
                        ],
                        const SizedBox(width: 8),
                        IconButton(tooltip: l10n.refresh, onPressed: _load, icon: const Icon(Icons.refresh)),
                      ],
                    ),
                  ),
                ),
              if (ranked.isNotEmpty)
                SliverAnimatedOpacity(
                  opacity: refreshing ? 0.45 : 1,
                  duration: Motion.medium,
                  curve: Motion.standard,
                  sliver: PageRows(
                    count: ranked.length,
                    extentOf: (_) => PassRow.height,
                    itemBuilder: (context, index) {
                      final isNew = !_loading && index >= _shownCount;
                      return Appear(
                        key: ValueKey((_listVersion, ranked[index].pass.id)),
                        animate: isNew,
                        delay: Appear.stagger(index - _shownCount),
                        child: _PassRow(level: _level, rank: ranked[index].rank, pass: ranked[index].pass),
                      );
                    },
                  ),
                ),
              PageSection(
                child: _Footer(
                  loading: _loading,
                  error: _error,
                  summary: summary,
                  filteredEmpty: hasPasses && ranked.isEmpty,
                  onRetry: _load,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.loading,
    required this.error,
    required this.summary,
    this.filteredEmpty = false,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final LevelPassSummary? summary;
  final bool filteredEmpty;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (error case final message?) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadPasses,
          message: message,
          action: FilledButton(onPressed: onRetry, child: Text(l10n.retry)),
        ),
      );
    } else if (loading && summary == null) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(32),
        child: Center(child: LoadingIndicator()),
      );
    } else if (filteredEmpty) {
      content = Padding(
        key: const ValueKey('filtered-empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.search_off), title: l10n.noPlayersFound),
      );
    } else if (summary?.passes.isEmpty ?? false) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.flag_outlined), title: l10n.noPassesYet),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: CornerButton.clearance),
      child: FadeSwitcher(alignment: Alignment.topCenter, child: content),
    );
  }
}

/// Gap between the left column and the video on the right, shared by the detail pages.
const sideGap = 16.0;

/// Key of the video box (found by size tests).
const videoKey = ValueKey('video');

/// Pass summary on the left, video on the right.
class _Overview extends StatelessWidget {
  const _Overview({required this.level, required this.summary});

  final Level level;
  final LevelPassSummary? summary;

  @override
  Widget build(BuildContext context) {
    final video = level.videoLink;
    if (video == null) return _Records(level: level, summary: summary);

    // The video fills the right column and the summary on the left stretches to its height.
    return SideBySide(
      gap: sideGap,
      left: _Records(level: level, summary: summary),
      right: (context, videoHeight) => SizedBox(
        key: videoKey,
        height: videoHeight,
        child: _VideoPreview(videoLink: video, title: level.song),
      ),
    );
  }
}

class _Records extends StatelessWidget {
  const _Records({required this.level, required this.summary});

  final Level level;
  final LevelPassSummary? summary;

  @override
  Widget build(BuildContext context) {
    final summary = this.summary;
    final best = summary?.bestScore;
    final speed = summary?.bestSpeed;
    final accuracy = summary?.bestAccuracy;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          // Spread the rows to fill the column (matching the video's height).
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          // Next to a small video the rows are the taller side, and still need a gap.
          spacing: 4,
          children: [
            _RecordRow(
              label: l10n.firstClear,
              by: summary?.firstClear,
              value: formatDate(summary?.firstClear?.clearedAt),
              last: true,
            ),
            _RecordRow(
              label: l10n.highestScore,
              by: best,
              value: best == null ? null : formatScore(best.score),
              last: true,
            ),
            _RecordRow(
              label: l10n.highestSpeed,
              by: speed,
              value: speed == null ? null : '${formatSpeed(speed.speed)}x',
              last: true,
            ),
            _RecordRow(
              label: l10n.highestAccuracy,
              by: accuracy,
              value: accuracy == null ? null : formatAccuracy(accuracy.accuracy),
              last: true,
            ),
            _RecordRow(
              label: l10n.totalClears,
              value: summary == null
                  ? null
                  : '${formatNumber(summary.totalClears)}'
                        '${summary.totalClears != summary.uniquePlayers ? ' (${formatNumber(summary.uniquePlayers)})' : ''}',
              last: true,
            ),
            if (summary?.fewestKeys case final pass?)
              _RecordRow(label: l10n.fewestKeys, by: pass, value: pass.keyCountLabel, last: true),
            // Like the website, the rest of the info opens in a dialog.
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: () => LevelInfoDialog.show(context, level),
                icon: const Icon(Icons.info_outline),
                label: Text(l10n.fullInfo),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One "Highest score  [Jipper | 67016.00]" row, left empty while unknown.
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.label, this.by, this.value, this.last = false});

  final String label;

  /// The pass that holds the record. The name opens its player.
  final LevelPass? by;
  final String? value;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Empty text counts as missing (formatDate gives '' without a date), so no empty box is drawn.
    final by = this.by;
    final who = by == null || by.playerName.isEmpty ? null : by.playerName;
    final value = this.value?.isEmpty ?? true ? null : this.value;
    final style = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSecondaryContainer);

    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 12),
      child: Row(
        children: [
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FadeSwitcher(
                alignment: Alignment.centerRight,
                child: who == null && value == null
                    ? const SizedBox(key: ValueKey('empty'), height: 32)
                    : ValueBox(
                        key: ValueKey('$who|$value'),
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Long names scroll on their own; the record (date, score, ...) always stays visible.
                            if (who != null)
                              Flexible(
                                child: SlideOverflow(
                                  child: NameLink(
                                    who,
                                    style: style,
                                    onTap: () => ProfileNavigation.openPlayer(context, by!.playerId),
                                  ),
                                ),
                              ),
                            if (who != null && value != null) Text('  |  ', style: style),
                            if (value != null) Text(value, maxLines: 1, softWrap: false, style: style),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Video preview. Like the website, the player is embedded right away.
/// If it can't be embedded (no WebView2, or not YouTube/Bilibili/Douyin), a thumbnail opens the video in the browser.
class _VideoPreview extends StatefulWidget {
  const _VideoPreview({required this.videoLink, required this.title});

  final String videoLink;
  final String title;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  bool _failed = false;

  @override
  void didUpdateWidget(_VideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoLink != widget.videoLink) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    final embed = !_failed && EmbeddedVideo.canPlay(widget.videoLink);

    // Sized by the parent's 16:9 box.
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
            : _Thumbnail(videoLink: widget.videoLink, title: widget.title),
      ),
    );
  }
}

/// Thumbnail shown when the player can't be embedded. Tapping opens the browser.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.videoLink, required this.title});

  final String videoLink;
  final String title;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);

    return HoverCard(
      padding: EdgeInsets.zero,
      onTap: () => app.openLink(videoLink),
      child: FutureBuilder<String?>(
        future: app.thumbnails.resolve(videoLink),
        initialData: app.thumbnails.peek(videoLink),
        builder: (context, snapshot) => Stack(
          fit: StackFit.expand,
          children: [
            if (snapshot.data case final url?)
              Image(image: DiskCachedImage(url, maxWidth: 640), fit: BoxFit.cover, gaplessPlayback: true),
            // Darken the bottom so the icon stays visible over the thumbnail.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: 0.1), Colors.black.withValues(alpha: 0.6)],
                ),
              ),
            ),
            Center(child: Icon(Icons.play_circle_fill, size: 56, color: Colors.white.withValues(alpha: 0.9))),
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: SlideOverflow(
                child: slidingText(title, style: theme.textTheme.labelLarge?.copyWith(color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One leaderboard row with rank, avatar, name and judgements like the website ([PassRow] layout).
class _PassRow extends StatelessWidget {
  const _PassRow({required this.level, required this.rank, required this.pass});

  final Level level;
  final int rank;
  final LevelPass pass;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final feeling = pass.feelingRating;
    void openPlayer() => ProfileNavigation.openPlayer(context, pass.playerId);

    return PassRow(
      pass: pass,
      onTap: () => PassViewerPage.open(context, level: level, pass: pass),
      // The avatar and name open the player page (the rest of the row opens the pass).
      leading: InkWell(
        borderRadius: Corners.small,
        onTap: openPlayer,
        child: Center(child: ProfileAvatar(avatar: pass.avatar, size: 48)),
      ),
      top: feeling == null || feeling.isEmpty ? null : l10n.feeling(feeling),
      title: InkWell(
        borderRadius: Corners.small,
        onTap: openPlayer,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SlideOverflow(child: slidingText(pass.playerName, style: theme.textTheme.titleMedium)),
            ),
            if (pass.country != null) ...[const SizedBox(width: 8), CountryFlag(country: pass.country, height: 14)],
          ],
        ),
      ),
      level: level,
      showJudgements: true,
      rank: rank,
    );
  }
}
