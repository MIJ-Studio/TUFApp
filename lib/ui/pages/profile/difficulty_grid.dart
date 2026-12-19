import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/controllers.dart';
import '../../../core/difficulty_frame_art.dart';
import '../../../core/difficulty_frames.dart';
import '../../../core/image_cache_store.dart';
import '../../../core/l10n.dart';
import '../../../core/models/badges.dart';
import '../../../core/models/difficulty.dart';
import '../../../core/models/profile.dart';
import '../../../core/models/search_models.dart';
import '../../../core/profile_stats.dart';
import '../../../core/tuf_api_client.dart';
import '../../widgets/common.dart';
import '../../widgets/hover_tip.dart';

/// A player's badges for the clear grid, kept for a few minutes so reopening the grid doesn't fetch them again.
/// null when they can't be loaded (the grid then shows clears without frames).
Future<BadgeCollection?> cachedPlayerBadges(TufApiClient api, int playerId) {
  final cached = _badgeCache[playerId];
  if (cached != null && DateTime.now().difference(cached.at) < _badgeCacheAge) return cached.badges;
  final badges = api.getPlayerBadges(playerId).then<BadgeCollection?>((value) => value, onError: (_) => null);
  _badgeCache[playerId] = (at: DateTime.now(), badges: badges);
  return badges;
}

const _badgeCacheAge = Duration(minutes: 5);
final _badgeCache = <int, ({DateTime at, Future<BadgeCollection?> badges})>{};

/// Every difficulty by band (P, G, U, GQ/UQ, special), cleared ones lit, with WF/PP frames like the website's
/// profile header grid. Opened from the icon row of a player page.
class PlayerDifficultyPanel extends StatefulWidget {
  const PlayerDifficultyPanel({super.key, required this.player, required this.catalog});

  final PlayerProfileDetail player;
  final DifficultyCatalog catalog;

  @override
  State<PlayerDifficultyPanel> createState() => _PlayerDifficultyPanelState();
}

class _PlayerDifficultyPanelState extends State<PlayerDifficultyPanel> {
  BadgeCollection? _badges;
  Map<String, FrameArt> _frames = const {};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope can't be read in initState. Load only once.
    if (_started) return;
    _started = true;
    unawaited(_load(AppScope.of(context).api));
  }

  Future<void> _load(TufApiClient api) async {
    final (badges, frames) = await (
      cachedPlayerBadges(api, widget.player.id),
      DifficultyFrameArt.instance.frames(),
    ).wait;
    if (mounted) {
      setState(() {
        _badges = badges;
        _frames = frames;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final difficulties = widget.catalog.all;
    final badges = _badges;
    return DifficultyGrid(
      difficulties: difficulties,
      clears: playerClearsByDifficulty(player, widget.catalog, badges: badges),
      achievements: badges == null
          ? const {}
          : difficultyAchievements(
              badges.badges,
              difficulties,
              worldsFirstAndPpByDifficulty: playerCountsByDifficulty(player, 'worldsFirstAndPpByDifficulty'),
            ),
      frames: _frames,
    );
  }
}

/// Grid sections in order. Unranked and legacy difficulties are left out.
enum _Section { p, g, u, quantum, special }

_Section? _sectionOf(Difficulty difficulty) {
  if (difficulty.type == 'LEGACY') return null;
  final token = difficultyToken(difficulty.name).toUpperCase();
  if (token == 'UNRANKED') return null;
  if (const {'P0', 'CENSORED', 'IMPOSSIBLE', 'QQ'}.contains(token)) return _Section.special;
  if (token.startsWith('GQ') || token.startsWith('UQ')) return _Section.quantum;
  if (difficulty.type == 'PGU') {
    if (token.startsWith('P')) return _Section.p;
    if (token.startsWith('G')) return _Section.g;
    if (token.startsWith('U')) return _Section.u;
  }
  return difficulty.type == 'SPECIAL' ? _Section.special : null;
}

/// The grid itself, ten icons per row with a line between sections.
class DifficultyGrid extends StatelessWidget {
  const DifficultyGrid({
    super.key,
    required this.difficulties,
    required this.clears,
    this.achievements = const {},
    this.frames = const {},
  });

  final List<Difficulty> difficulties;
  final Map<int, int> clears;
  final Map<int, DifficultyAchievement> achievements;

  /// Frame images by key ("g-pp", band and kind).
  final Map<String, FrameArt> frames;

  /// Same sizes as the website: 2.25rem cells, a 2rem icon, 0.5rem gaps, ten columns.
  static const columns = 10;
  static const cell = 36.0;
  static const icon = 32.0;
  static const gap = 8.0;
  static const width = columns * cell + (columns - 1) * gap;

  @override
  Widget build(BuildContext context) {
    final sections = <_Section, List<Difficulty>>{};
    for (final difficulty in difficulties) {
      final section = _sectionOf(difficulty);
      if (section != null) (sections[section] ??= []).add(difficulty);
    }
    // GQ before UQ, then the catalog order.
    int letterRank(Difficulty difficulty) => difficulty.name.toUpperCase().startsWith('UQ') ? 1 : 0;
    for (final list in sections.values) {
      list.sort((a, b) {
        final byLetter = letterRank(a) - letterRank(b);
        return byLetter != 0 ? byLetter : a.sortOrder.compareTo(b.sortOrder);
      });
    }

    final visible = [
      for (final section in _Section.values)
        if (sections[section] case final list? when list.isNotEmpty) list,
    ];
    return Padding(
      // Frames are bigger than the cells and reach past the grid's edge.
      padding: const EdgeInsets.all(gap * 2),
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, list) in visible.indexed) ...[
              if (index > 0) const Divider(height: gap * 4),
              _section(list),
            ],
          ],
        ),
      ),
    );
  }

  /// Backgrounds first, then all icons and frames on top, so a frame reaching into the next cell isn't covered by
  /// that cell's background (the website draws them the same way).
  Widget _section(List<Difficulty> list) {
    final rows = (list.length + columns - 1) ~/ columns;
    Rect place(int index) =>
        Offset((index % columns) * (cell + gap), (index ~/ columns) * (cell + gap)) & const Size.square(cell);
    return SizedBox(
      width: width,
      height: rows * cell + (rows - 1) * gap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (index, difficulty) in list.indexed)
            Positioned.fromRect(
              rect: place(index),
              child: Opacity(opacity: _lit(difficulty) ? 1 : 0.35, child: const _CellBackground()),
            ),
          for (final (index, difficulty) in list.indexed)
            Positioned.fromRect(
              rect: place(index),
              child: Opacity(
                opacity: _lit(difficulty) ? 1 : 0.35,
                child: _DifficultyCell(
                  difficulty: difficulty,
                  clears: clears[difficulty.id] ?? 0,
                  achievement: achievements[difficulty.id],
                  frame: _frameOf(difficulty),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _lit(Difficulty difficulty) => (clears[difficulty.id] ?? 0) > 0;

  FrameArt? _frameOf(Difficulty difficulty) {
    final kind = achievements[difficulty.id]?.kind;
    final band = kind == null ? null : difficultyFrameBand(difficulty.name);
    return band == null ? null : frames['${band.toLowerCase()}-${kind!.name}'];
  }
}

class _CellBackground extends StatelessWidget {
  const _CellBackground();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.4),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      borderRadius: BorderRadius.circular(8),
    ),
  );
}

/// One difficulty with its frame behind it. Hovering shows the clear count and what earned the frame.
class _DifficultyCell extends StatelessWidget {
  const _DifficultyCell({required this.difficulty, required this.clears, this.achievement, this.frame});

  final Difficulty difficulty;
  final int clears;
  final DifficultyAchievement? achievement;
  final FrameArt? frame;

  @override
  Widget build(BuildContext context) {
    final frame = this.frame;
    final achievement = this.achievement;
    final credits = [
      if (frame != null && achievement != null && achievement.pp > 0) '${achievement.pp} PP',
      if (frame != null && achievement != null && achievement.wf > 0) '${achievement.wf} WF',
    ];
    final message = [
      l10n.difficultyClearCount(difficulty.name, clears),
      if (credits.isNotEmpty) credits.join(' | '),
    ].join('\n');

    final iconUrl = difficulty.icon;
    return HoverTip(
      message: message,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (frame != null) _Frame(frame: frame),
          if (iconUrl != null)
            NetworkIcon(iconUrl, size: DifficultyGrid.icon)
          else
            Text(
              difficulty.name.length > 2 ? difficulty.name.substring(0, 2) : difficulty.name,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
        ],
      ),
    );
  }
}

/// The frame image, centered on the icon at its scale and nudged like the website places it.
class _Frame extends StatelessWidget {
  const _Frame({required this.frame});

  final FrameArt frame;

  @override
  Widget build(BuildContext context) {
    final size = DifficultyGrid.icon * frame.scale;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Positioned(
      left: (DifficultyGrid.cell - size) / 2 + frame.x,
      top: (DifficultyGrid.cell - size) / 2 + frame.y,
      width: size,
      height: size,
      child: IgnorePointer(
        child: Image(
          image: DiskCachedImage(frame.url, maxWidth: pixels),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) {
            // A new website release renames its images; look them up again for next time.
            DifficultyFrameArt.instance.refresh();
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }
}
