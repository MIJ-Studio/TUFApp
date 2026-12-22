import '../json.dart';
import 'level.dart';
import 'pack.dart';
import 'profile.dart';

/// Everything the level details page shows besides passes. GET /v2/database/levels/{id}
class LevelDetail {
  const LevelDetail({
    required this.level,
    this.curationDescription,
    this.creatorDescription,
    this.rerates = const [],
    this.curationChanges = const [],
    this.weeks = const [],
  });

  /// [json] is the whole response: the level next to its histories.
  factory LevelDetail.fromJson(Map<String, dynamic> json) {
    final level = json['level'] as Map<String, dynamic>;
    // The server lists the newest first; both histories read from the oldest.
    return LevelDetail(
      level: Level.fromJson(level),
      curationDescription: [
        for (final curation in [level['curation'], ...asObjectList(level['curations'])])
          if (curation is Map<String, dynamic>) ?asStringOrNull(curation['description'])?.trim(),
      ].firstOrNull,
      creatorDescription: asStringOrNull(level['description'])?.trim(),
      rerates: asObjectList(json['rerateHistory']).map(LevelRerate.fromJson).toList().reversed.toList(),
      curationChanges: asObjectList(json['curationHistory']).map(CurationChange.fromJson).toList().reversed.toList(),
      weeks: [
        for (final row in asObjectList(level['curationSchedules']))
          if (DateTime.tryParse(asStringOrNull(row['weekStart']) ?? '') case final start?)
            (start: start, primary: row['listType'] == 'primary'),
      ]..sort((a, b) => b.start.compareTo(a.start)),
    );
  }

  final Level level;

  /// Why the level was curated, written by a curator.
  final String? curationDescription;

  /// The creator's own words about the level.
  final String? creatorDescription;
  final List<LevelRerate> rerates;
  final List<CurationChange> curationChanges;

  /// Weeks the level was on the website's weekly list, newest first.
  final List<WeeklyAppearance> weeks;

  bool get hasHistory => rerates.isNotEmpty || curationChanges.isNotEmpty;
}

/// A week starting at [start] that featured a level; [primary] is the main list of the two.
typedef WeeklyAppearance = ({DateTime start, bool primary});

/// Public packs and tournaments a level is part of.
typedef LevelAppearances = ({List<LevelPack> packs, List<TournamentPlacement> tournaments});

/// One change of a level's difficulty or base score.
class LevelRerate {
  const LevelRerate({required this.from, required this.to, this.date});

  factory LevelRerate.fromJson(Map<String, dynamic> json) => LevelRerate(
    from: (
      difficultyId: asInt(json['previousDiffId']),
      baseScore: asInt(json['previousBaseScore']),
      legacy: _text(json['oldLegacyValue']),
    ),
    to: (
      difficultyId: asInt(json['newDiffId']),
      baseScore: asInt(json['newBaseScore']),
      legacy: _text(json['newLegacyValue']),
    ),
    date: DateTime.tryParse(asStringOrNull(json['createdAt']) ?? ''),
  );

  final LevelRating from;
  final LevelRating to;
  final DateTime? date;

  static String? _text(Object? value) => value is num ? '$value' : asStringOrNull(value);
}

/// A rating at one point: [baseScore] is 0 when it was the difficulty's default, and [legacy] is the old
/// numeric difficulty ("21.1") for changes from before PGU.
typedef LevelRating = ({int difficultyId, int baseScore, String? legacy});

/// One change of a level's curation types.
class CurationChange {
  const CurationChange({required this.from, required this.to, this.date});

  factory CurationChange.fromJson(Map<String, dynamic> json) => CurationChange(
    from: _ids(json['previousTypeIds']),
    to: _ids(json['newTypeIds']),
    date: DateTime.tryParse(asStringOrNull(json['createdAt']) ?? ''),
  );

  final List<int> from;
  final List<int> to;
  final DateTime? date;

  static List<int> _ids(Object? value) => [
    if (value is List)
      for (final id in value) ?asIntOrNull(id),
  ];
}
