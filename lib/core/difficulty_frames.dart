import 'dart:math' show max, min;

import 'models/badges.dart';
import 'models/difficulty.dart';

// Which difficulties of a player's clear grid get a frame, following the website (utils/profileIconSlots.js).
// A frame marks a world's first (WF), a world's first pure perfect (PP) or both on that difficulty, and its art
// follows the difficulty's P/G/U band.

/// What a frame marks.
enum FrameKind {
  wf,
  pp,
  wfpp;

  /// Kinds earned on the same difficulty add up to WF+PP.
  FrameKind merge(FrameKind other) => this == other ? this : wfpp;

  static FrameKind? named(String name) => values.where((kind) => kind.name == name).firstOrNull;
}

/// A difficulty's frame and the WF and PP counts that earned it (shown in its tooltip).
class DifficultyAchievement {
  const DifficultyAchievement({required this.kind, this.wf = 0, this.pp = 0});

  final FrameKind kind;
  final int wf;
  final int pp;
}

/// "GQ1 (G5~G8)" → "GQ1": the first word of a difficulty name.
String difficultyToken(String name) => name.trim().split(RegExp(r'[\s(]')).first;

final _pgu = RegExp(r'^([PGU])(\d{1,2})$', caseSensitive: false);
final _quantum = RegExp(r'^(GQ|UQ)([0-4])(?:\s|\(|$)', caseSensitive: false);

/// P1–G20–U20 as letter and number, or null.
({String letter, int number})? parsePguName(String? name) {
  final match = name == null ? null : _pgu.firstMatch(name.trim());
  if (match == null) return null;
  final number = int.parse(match.group(2)!);
  if (number < 1 || number > 20) return null;
  return (letter: match.group(1)!.toUpperCase(), number: number);
}

/// "GQ1" or "UQ2 (U9~U12)" as the rated letter (G or U) and tier (0–4), or null. A bare "Q" is neither.
({String letter, int tier})? parseQuantumName(String? name) {
  final match = name == null ? null : _quantum.firstMatch(name.trim());
  if (match == null) return null;
  return (letter: match.group(1)![0].toUpperCase(), tier: int.parse(match.group(2)!));
}

/// P1–P4 → 0, P5–P8 → 1, … (the four-rank buckets of GQ/UQ tiers).
int? quantumTierOf(int number) => number < 1 || number > 20 ? null : min((number - 1) ~/ 4, 4);

/// The art family of a difficulty's frame: P, G or U.
/// Censored and P0 use P. Impossible and Qq use U: both are rerated off the chart when cleared.
/// GQ/UQ follow their rated letter. Unranked has no frame.
String? difficultyFrameBand(String name) {
  final token = difficultyToken(name);
  final lower = token.toLowerCase();
  if (lower == 'censored' || lower == 'p0') return 'P';
  if (lower == 'impossible' || lower == 'qq') return 'U';
  return parsePguName(token)?.letter ?? parseQuantumName(name)?.letter;
}

/// "wf-u12", "pp-gq3", "wfpp-impossible": badges named after a difficulty that earn its frame.
final _achievementSlug = RegExp(r'^(wf|pp|wfpp)-([a-z0-9]+)$');

/// Frames per difficulty id from the earned WF/PP badges.
///
/// GQ/UQ only take the PP frame, and only for a pass that is both the world's first and the world's first pure
/// perfect ([worldsFirstAndPpByDifficulty], counts per difficulty id). That pass counts on the Q tier of its current
/// G/U rating, or on the GQ/UQ difficulty itself while the chart is still unrated.
Map<int, DifficultyAchievement> difficultyAchievements(
  List<ProfileBadge> badges,
  List<Difficulty> difficulties, {
  Map<int, int> worldsFirstAndPpByDifficulty = const {},
}) {
  final kindByToken = <String, FrameKind>{};
  final wfByToken = <String, int>{};
  final ppByToken = <String, int>{};
  for (final badge in badges) {
    if (!badge.earned) continue;
    final match = _achievementSlug.firstMatch(badge.slug.trim().toLowerCase());
    if (match == null) continue;
    final kind = FrameKind.named(match.group(1)!)!;
    final token = match.group(2)!;
    kindByToken[token] = kindByToken[token]?.merge(kind) ?? kind;
    final credit = (badge.credit ?? 0) > 0 ? badge.credit!.round() : 1;
    if (kind != FrameKind.pp) wfByToken[token] = (wfByToken[token] ?? 0) + credit;
    if (kind != FrameKind.wf) ppByToken[token] = (ppByToken[token] ?? 0) + credit;
  }

  final byId = <int, DifficultyAchievement>{};
  for (final difficulty in difficulties) {
    // GQ/UQ frames come only from same-clear WF+PP passes (below).
    if (parseQuantumName(difficulty.name) != null) continue;
    final token = difficultyToken(difficulty.name).toLowerCase();
    final kind = kindByToken[token];
    if (kind == null) continue;
    byId[difficulty.id] = DifficultyAchievement(
      kind: kind,
      wf: kind == FrameKind.pp ? 0 : wfByToken[token] ?? 0,
      pp: kind == FrameKind.wf ? 0 : ppByToken[token] ?? 0,
    );
  }

  final quantumIds = _quantumIdsByTier(difficulties);
  final byDifficultyId = {for (final difficulty in difficulties) difficulty.id: difficulty};
  for (final MapEntry(key: id, value: count) in worldsFirstAndPpByDifficulty.entries) {
    if (count <= 0) continue;
    final difficulty = byDifficultyId[id];
    if (difficulty == null) continue;
    final rated = parsePguName(difficulty.name);
    final int? target;
    if (rated != null) {
      final tier = rated.letter == 'P' ? null : quantumTierOf(rated.number);
      target = tier == null ? null : quantumIds[rated.letter]?[tier];
    } else {
      target = parseQuantumName(difficulty.name) == null ? null : difficulty.id;
    }
    if (target == null) continue;
    byId[target] = DifficultyAchievement(kind: FrameKind.pp, pp: (byId[target]?.pp ?? 0) + count);
  }
  return byId;
}

/// The first GQ/UQ difficulty of each tier, by letter.
Map<String, Map<int, int>> _quantumIdsByTier(Iterable<Difficulty> difficulties) {
  final ids = <String, Map<int, int>>{'G': {}, 'U': {}};
  for (final difficulty in difficulties) {
    final parsed = parseQuantumName(difficulty.name);
    if (parsed != null) ids[parsed.letter]!.putIfAbsent(parsed.tier, () => difficulty.id);
  }
  return ids;
}

/// World's firsts rolled into GQ0–4 / UQ0–4, and the top tier of each letter.
///
/// WFs on rated G/U levels count toward the tier of their rank (four ranks per tier). A WF on a level still on its
/// GQ/UQ difficulty counts toward that tier until the level is rated, so the total doesn't jump when rating ends.
({Map<int, int> countsByQuantumId, Map<String, ({int tier, int count})> top}) quantumWorldsFirsts(
  Map<int, int> worldsFirstByDifficulty,
  List<Difficulty> difficulties,
) {
  final quantumIds = _quantumIdsByTier(difficulties);
  final byId = {for (final difficulty in difficulties) difficulty.id: difficulty};
  final counts = <int, int>{};
  final top = <String, ({int tier, int count})>{};

  for (final MapEntry(key: id, value: count) in worldsFirstByDifficulty.entries) {
    if (count <= 0) continue;
    final name = byId[id]?.name;
    final rated = parsePguName(name);
    final ratedTier = rated == null || rated.letter == 'P' ? null : quantumTierOf(rated.number);
    final place = ratedTier != null ? (letter: rated!.letter, tier: ratedTier) : parseQuantumName(name);
    if (place == null) continue;

    if (quantumIds[place.letter]?[place.tier] case final quantumId?) {
      counts[quantumId] = (counts[quantumId] ?? 0) + count;
    }
    final current = top[place.letter];
    if (current == null || place.tier > current.tier) {
      top[place.letter] = (tier: place.tier, count: count);
    } else if (place.tier == current.tier) {
      top[place.letter] = (tier: place.tier, count: current.count + count);
    }
  }
  return (countsByQuantumId: counts, top: top);
}

/// Clears per difficulty for the clear grid.
///
/// P/G/U keep unique-level clears. GQ/UQ show world's firsts in their tier ([quantumWorldsFirsts]).
/// Impossible and Qq are rerated as soon as they are cleared, so their counts come from [historicalClears] (the
/// badges' rerate-aware counts), with earned WF/PP badges on them as a floor.
Map<int, int> difficultyGridClears({
  required Map<int, int> clears,
  required Map<int, int> worldsFirstByDifficulty,
  required List<Difficulty> difficulties,
  Map<int, int> historicalClears = const {},
  List<ProfileBadge> badges = const [],
}) {
  final result = {...clears};
  for (final MapEntry(key: id, value: count) in quantumWorldsFirsts(
    worldsFirstByDifficulty,
    difficulties,
  ).countsByQuantumId.entries) {
    if (count > 0) result[id] = count;
  }

  final creditByToken = <String, int>{};
  for (final badge in badges) {
    if (!badge.earned) continue;
    final match = _achievementSlug.firstMatch(badge.slug.trim().toLowerCase());
    final token = match?.group(2);
    if (token != 'impossible' && token != 'qq') continue;
    final credit = (badge.credit ?? 0) > 0 ? badge.credit!.round() : 1;
    creditByToken[token!] = max(creditByToken[token] ?? 0, credit);
  }
  for (final difficulty in difficulties) {
    final token = difficultyToken(difficulty.name).toLowerCase();
    if (token != 'impossible' && token != 'qq') continue;
    final count = max(historicalClears[difficulty.id] ?? 0, creditByToken[token] ?? 0);
    if (count > 0) result[difficulty.id] = count;
  }
  return result;
}
