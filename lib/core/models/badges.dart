import '../json.dart';
import 'level.dart';
import 'pass.dart';

/// A player's or creator's badges. GET /v3/badges/players/{id}, /v3/badges/creators/{id}
class BadgeCollection {
  const BadgeCollection({this.badges = const [], this.equippedIds = const [], this.historicalClears = const {}});

  factory BadgeCollection.fromJson(Map<String, dynamic> json) {
    final progress = json['difficultyProgress'];
    final clears = progress is Map<String, dynamic> ? progress['clearsByDifficulty'] : null;
    return BadgeCollection(
      badges: asObjectList(json['badges']).map(ProfileBadge.fromJson).toList(),
      equippedIds: [
        if (json['equippedIds'] case final List ids)
          for (final id in ids) ?asIntOrNull(id),
      ],
      historicalClears: {
        if (clears is Map<String, dynamic>)
          for (final entry in clears.entries) ?int.tryParse(entry.key): asInt(entry.value),
      },
    );
  }

  final List<ProfileBadge> badges;

  /// Badges the owner picked to show first (up to five), in their order.
  final List<int> equippedIds;

  /// Clears per difficulty id with rerates followed back (players only). Impossible and Qq are rerated as soon as
  /// they are cleared, so this is the only place that still counts them.
  final Map<int, int> historicalClears;
}

/// One badge (a goal like "WF U12" or "Completionist") and how far its owner got.
class ProfileBadge {
  const ProfileBadge({
    required this.id,
    required this.slug,
    required this.name,
    this.description,
    this.icon,
    this.purple = false,
    this.earned = false,
    this.manual = false,
    this.tier = 0,
    this.maxTier,
    this.tierLabel,
    this.stat = 'barThenNumber',
    this.unit,
    this.credit,
    this.bar,
    this.nextRequirement,
    this.groupId,
    this.groupName,
    this.groupSortOrder = 0,
    this.sortOrder = 0,
    this.confirms = const [],
  });

  factory ProfileBadge.fromJson(Map<String, dynamic> json) => ProfileBadge(
    id: asInt(json['id']),
    slug: asStringOrNull(json['slug']) ?? '',
    name: asStringOrNull(json['name']) ?? '',
    description: asStringOrNull(json['description']),
    icon: asStringOrNull(json['icon']),
    purple: asBool(json['purple']),
    earned: asBool(json['earned']),
    manual: asBool(json['manual']),
    tier: asInt(json['tier']),
    maxTier: asIntOrNull(json['maxTier']),
    tierLabel: asStringOrNull(json['tierLabel']),
    stat: asStringOrNull(json['stat']) ?? 'barThenNumber',
    unit: asStringOrNull(json['unit']),
    credit: asDoubleOrNull(json['credit']),
    bar: switch (json['bar']) {
      final Map<String, dynamic> bar => BadgeBar.fromJson(bar),
      _ => null,
    },
    nextRequirement: asDoubleOrNull(json['nextRequirement']),
    groupId: asIntOrNull(json['groupId']),
    groupName: asStringOrNull(json['groupName']),
    groupSortOrder: asInt(json['groupSortOrder']),
    sortOrder: asInt(json['sortOrder']),
    confirms: [for (final row in asObjectList(json['confirm'])) ?BadgeConfirm.fromJson(row)],
  );

  final int id;

  /// Machine name, e.g. "wf-u12", "pp-gq3", "completionist".
  final String slug;
  final String name;
  final String? description;

  /// An image URL or a single emoji, if the badge has one.
  final String? icon;

  /// Purple badges are the harder, showier kind (the website's "purple" tone).
  final bool purple;
  final bool earned;

  /// A reviewer awards it after checking a clear video with a webcam.
  final bool manual;
  final int tier;
  final int? maxTier;

  /// Rarity word like "legendary" or "common".
  final String? tierLabel;

  /// How progress is shown: "barThenNumber", "credit", "bar" or "tier".
  final String stat;

  /// What [credit] counts ("days", "keys", ...); "id" means it names a chart.
  final String? unit;

  /// Progress so far: clears, days, ...
  final double? credit;
  final BadgeBar? bar;
  final double? nextRequirement;
  final int? groupId;
  final String? groupName;
  final int groupSortOrder;
  final int sortOrder;

  /// Clears that earned the badge, for badges that show them.
  final List<BadgeConfirm> confirms;

  bool get isLegendary => tierLabel?.toLowerCase() == 'legendary';
}

/// Progress between the last tier reached ([from]) and the next one ([to]).
class BadgeBar {
  const BadgeBar({required this.from, required this.to, required this.value});

  factory BadgeBar.fromJson(Map<String, dynamic> json) => BadgeBar(
    from: asDoubleOrNull(json['from']) ?? 0,
    to: asDoubleOrNull(json['to']) ?? 0,
    value: asDoubleOrNull(json['value']) ?? 0,
  );

  final double from;
  final double to;
  final double value;
}

/// A clear shown under a badge as proof.
class BadgeConfirm {
  const BadgeConfirm({required this.pass, required this.level});

  static BadgeConfirm? fromJson(Map<String, dynamic> json) {
    final clear = json['clear'];
    final level = clear is Map<String, dynamic> ? clear['level'] : null;
    if (clear is! Map<String, dynamic> || level is! Map<String, dynamic>) return null;
    return BadgeConfirm(
      pass: LevelPass.fromJson({...clear, 'levelId': clear['levelId'] ?? level['id']}),
      level: Level.fromJson(level),
    );
  }

  final LevelPass pass;
  final Level level;
}
