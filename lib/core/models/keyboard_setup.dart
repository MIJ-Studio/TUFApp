import '../json.dart';

/// The keyboards a player shows on their profile. GET /v3/players/{id}/keyboard-setups
///
/// The website keeps a dated history of every keyboard and key layout. Only what applies on the given day is kept here,
/// chosen like the website does.
class KeyboardSetup {
  const KeyboardSetup(this.rigs);

  factory KeyboardSetup.fromJson(Map<String, dynamic> json, KeyboardCatalog catalog, {DateTime? today}) {
    final day = (today ?? DateTime.now()).toUtc().toIso8601String().substring(0, 10);
    final rigs = json['visible'] == false
        ? const <KeyboardRig>[]
        : [for (final row in asObjectList(json['rigs'])) ?KeyboardRig._fromJson(row, catalog, day)];
    // Without a single key layout there is nothing to show, like on the website.
    return KeyboardSetup(rigs.any((rig) => rig.layouts.isNotEmpty) ? rigs : const []);
  }

  final List<KeyboardRig> rigs;

  bool get isEmpty => rigs.isEmpty;
}

/// Names and switches that setups only refer to by id. GET /v3/keyboards/catalog
class KeyboardCatalog {
  const KeyboardCatalog({this.formFactors = const {}, this.switches = const {}, this.geometries = const {}});

  factory KeyboardCatalog.fromJson(Map<String, dynamic> json) => KeyboardCatalog(
    formFactors: {
      for (final row in asObjectList(json['formFactors']))
        ?asStringOrNull(row['slug']): asStringOrNull(row['name']) ?? '${row['slug']}',
    },
    switches: {for (final row in asObjectList(json['switches'])) asInt(row['id']): row},
    geometries: {for (final row in asObjectList(json['geometries'])) asInt(row['id']): row},
  );

  /// Slug → name ("tkl" → "TKL").
  final Map<String, String> formFactors;

  /// Id → the switch as sent.
  final Map<int, Map<String, dynamic>> switches;

  /// Id → the board shape as sent.
  final Map<int, Map<String, dynamic>> geometries;
}

/// One keyboard with the key layouts played on it.
class KeyboardRig {
  const KeyboardRig({
    required this.id,
    required this.title,
    required this.keys,
    required this.layouts,
    this.name,
    this.formFactor,
    this.since,
    this.until,
    this.note,
  });

  /// Null for a rig without a keyboard, which the website adds by default and players often leave empty.
  static KeyboardRig? _fromJson(Map<String, dynamic> json, KeyboardCatalog catalog, String day) {
    final boards = _Period.listOf(json['boardPeriods']).where((period) => !period.isGap).toList();
    final board = _Period.at(boards, day) ?? _Period.latest(boards);
    if (board == null) return null;

    final data = board.json;
    final geometry = _map(data['geometry']) ?? catalog.geometries[asIntOrNull(data['geometryId'])];
    final keys = [for (final row in asObjectList(geometry?['keys'])) KeyboardKey.fromJson(row)];
    if (keys.isEmpty) return null;

    final product = _map(data['product']);
    final brand = product == null ? data['customBrand'] : product['brand'];
    final model = product == null ? data['customModel'] : product['model'];
    final label = [?asStringOrNull(brand), ?asStringOrNull(model)].join(' ');
    final name = asStringOrNull(json['name'])?.trim();
    final formFactor = asStringOrNull(geometry?['formFactor']);

    final lanes = [for (final row in asObjectList(json['lanes'])) (row, _Period.listOf(row['periods']))];
    final periods = [for (final (_, periods) in lanes) ...periods];
    return KeyboardRig(
      id: asInt(json['id']),
      name: name,
      title: label.isNotEmpty ? label : name ?? asStringOrNull(geometry?['name']) ?? '',
      formFactor: catalog.formFactors[formFactor] ?? formFactor,
      since: board.since,
      until: board.untilIn(boards),
      note: asStringOrNull(data['note'])?.trim(),
      keys: keys,
      layouts: [for (final (lane, own) in lanes) ?KeyLayout._fromJson(lane, own, periods, data, keys, catalog, day)],
    );
  }

  final int id;

  /// What the player calls it.
  final String? name;

  /// Brand and model, or the best other name for it.
  final String title;

  /// "TKL", "60%", …
  final String? formFactor;

  /// Days ("2026-01-31") from which and until which it was used.
  final String? since;
  final String? until;
  final String? note;
  final List<KeyboardKey> keys;
  final List<KeyLayout> layouts;
}

/// A key of a keyboard. Positions and sizes are in key units: a letter key is 1 × 1.
class KeyboardKey {
  const KeyboardKey({
    required this.code,
    required this.label,
    required this.x,
    required this.y,
    this.width = 1,
    this.height = 1,
    this.bindable = true,
  });

  factory KeyboardKey.fromJson(Map<String, dynamic> json) => KeyboardKey(
    code: asStringOrNull(json['code']) ?? '',
    label: '${json['label'] ?? ''}',
    x: (asDoubleOrNull(json['x']) ?? 0) + (asDoubleOrNull(json['offsetX']) ?? 0),
    y: asDoubleOrNull(json['y']) ?? 0,
    width: asDoubleOrNull(json['w']) ?? 1,
    height: asDoubleOrNull(json['h']) ?? 1,
    bindable: json['bindable'] != false,
  );

  /// The browser's key code ("KeyQ", "ShiftLeft").
  final String code;

  /// Text on the key, with a line break between two symbols.
  final String label;
  final double x;
  final double y;
  final double width;
  final double height;

  /// Displays and dials aren't.
  final bool bindable;
}

/// Which keys are played with, and how the switches are set for that.
class KeyLayout {
  const KeyLayout({
    required this.id,
    required this.name,
    required this.keys,
    required this.sensing,
    this.ghostKeys = const {},
    this.since,
    this.until,
    this.emptySockets = const {},
    this.switches = const {},
    this.actuation = const {},
    this.rapidTrigger = const {},
  });

  /// Null without a period that has keys.
  static KeyLayout? _fromJson(
    Map<String, dynamic> lane,
    List<_Period> own,
    List<_Period> all,
    Map<String, dynamic> board,
    List<KeyboardKey> boardKeys,
    KeyboardCatalog catalog,
    String day,
  ) {
    final keyed = own.where((period) => period.keys.isNotEmpty).toList();
    // A layout ends where the next one with as many keys begins, also when that is another lane.
    List<_Period> group(_Period period) => [
      for (final other in all)
        if (other.keys.length == period.keys.length) other,
    ];
    final current =
        _Period.latest([
          for (final period in keyed)
            if (period.covers(day, group(period))) period,
        ]) ??
        _Period.latest(keyed);
    if (current == null) return null;

    final sensing = KeySensing.of(board['sensing']);
    // Settings saved with the layout replace those of the board.
    final source = sensing == KeySensing.membrane ? board : _map(current.json['setup']) ?? board;
    final overrides = {for (final row in asObjectList(source['keyOverrides'])) ?asStringOrNull(row['code']): row};
    final empty = {
      for (final MapEntry(key: code, value: row) in overrides.entries)
        if (row['socketEmpty'] == true) code,
    };
    final codes = [
      for (final key in boardKeys)
        if (key.bindable && !empty.contains(key.code)) key.code,
    ];

    final switches = <String, KeySwitch>{};
    final actuation = <String, double>{};
    final rapidTrigger = <String, RapidTrigger>{};
    if (sensing != KeySensing.membrane) {
      final standard = KeySwitch._fromJson(source, catalog, sensing);
      final listed = [for (final row in asObjectList(source['switches'])) KeySwitch._fromJson(row, catalog, sensing)];
      final boardActuation = asDoubleOrNull(source['actuationMm']);
      final boardTrigger = sensing == KeySensing.hall ? RapidTrigger._fromJson(source) : null;
      for (final code in codes) {
        final row = overrides[code];
        final index = asIntOrNull(row?['periodSwitchIndex']);
        final known = index != null && index >= 0 && index < listed.length ? listed[index] : standard;
        if (row?['switchAbsent'] != true && known != null) switches[code] = known;
        if (asDoubleOrNull(row?['actuationMm']) ?? boardActuation case final depth?) actuation[code] = depth;
        final trigger = row != null && RapidTrigger._isSetIn(row) ? RapidTrigger._fromJson(row) : boardTrigger;
        if (trigger != null) rapidTrigger[code] = trigger;
      }
    }

    final name = asStringOrNull(lane['name'])?.trim();
    return KeyLayout(
      id: asInt(lane['id']),
      name: name ?? '${current.keys.length}K',
      keys: current.keys.toSet(),
      ghostKeys: _codes(current.json['ghostKeys']).toSet(),
      since: current.since,
      until: current.untilIn(group(current)),
      sensing: sensing,
      emptySockets: empty,
      switches: switches,
      actuation: actuation,
      rapidTrigger: rapidTrigger,
    );
  }

  final int id;

  /// "16K", or what the player calls it.
  final String name;
  final Set<String> keys;

  /// Keys pressed only to keep the rhythm, which don't count as input.
  final Set<String> ghostKeys;
  final String? since;
  final String? until;
  final KeySensing? sensing;
  final Set<String> emptySockets;

  // By key code; keys without a value are left out.
  final Map<String, KeySwitch> switches;

  /// How far a key has to go down to count, in mm.
  final Map<String, double> actuation;
  final Map<String, RapidTrigger> rapidTrigger;

  /// The different switches used, the most common first.
  List<KeySwitch> get usedSwitches {
    final counts = <KeySwitch, int>{};
    for (final used in switches.values) {
      counts[used] = (counts[used] ?? 0) + 1;
    }
    return counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  }
}

/// How a keyboard notices that a key is pressed.
enum KeySensing {
  mechanical,
  optical,
  hall,
  membrane,
  other;

  static KeySensing? of(Object? value) => values.where((sensing) => sensing.name == value).firstOrNull;
}

/// How a switch feels.
enum SwitchStem {
  linear('#e23b3b'),
  tactile('#7a4e2d'),
  clicky('#2f6fdb'),
  optical(null),
  magnetic(null);

  const SwitchStem(this.color);

  /// Color of the stem when none is given.
  final String? color;

  static SwitchStem? of(Object? value) => values.where((stem) => stem.name == value).firstOrNull;
}

/// A kind of switch in a keyboard. Two of the same kind are equal.
class KeySwitch {
  const KeySwitch({
    this.name,
    this.sensing,
    this.stem,
    required this.baseColor,
    required this.topColor,
    required this.stemColor,
    this.topOpacity = 1,
  });

  /// Null when nothing about the switch is known.
  static KeySwitch? _fromJson(Map<String, dynamic> json, KeyboardCatalog catalog, KeySensing? sensing) {
    if (json['absent'] == true) return null;
    final known = _map(json['switch']) ?? catalog.switches[asIntOrNull(json['switchId'])];
    final name = asStringOrNull(known?['name']) ?? asStringOrNull(json['customSwitch']);
    String? color(String key) => asStringOrNull(json[key]) ?? asStringOrNull(known?[key]);

    final stem = SwitchStem.of(known?['stem']);
    final base = color('baseColor');
    final top = color('topColor');
    final stemColor = color('stemColor') ?? stem?.color;
    if (name == null && base == null && top == null && stemColor == null) return null;
    return KeySwitch(
      name: name?.trim(),
      sensing: KeySensing.of(known?['sensing']) ?? sensing,
      stem: stem,
      baseColor: base ?? _defaultBase,
      topColor: top ?? base ?? _defaultBase,
      stemColor: stemColor ?? '#b0b4ba',
      topOpacity: (asDoubleOrNull(json['baseOpacity']) ?? asDoubleOrNull(known?['baseOpacity']) ?? 1).clamp(0, 1),
    );
  }

  static const _defaultBase = '#1a1a1a';

  final String? name;
  final KeySensing? sensing;
  final SwitchStem? stem;

  // "#RRGGBB"
  final String baseColor;
  final String topColor;
  final String stemColor;
  final double topOpacity;

  (String?, KeySensing?, SwitchStem?, String, String, String, double) get _parts =>
      (name, sensing, stem, baseColor, topColor, stemColor, topOpacity);

  @override
  bool operator ==(Object other) => other is KeySwitch && other._parts == _parts;

  @override
  int get hashCode => _parts.hashCode;
}

/// Distances in mm after which a key counts as pressed again or released, wherever it is.
class RapidTrigger {
  const RapidTrigger({required this.press, required this.release});

  /// Null when it is off.
  static RapidTrigger? _fromJson(Map<String, dynamic> json) {
    final split = json['rapidTriggerSplit'] == true;
    final press = asDoubleOrNull(json[split ? 'rapidTriggerPressMm' : 'rapidTriggerActuationMm']);
    final release = split ? asDoubleOrNull(json['rapidTriggerReleaseMm']) : press;
    return press == null && release == null ? null : RapidTrigger(press: press, release: release);
  }

  /// Whether a key has settings of its own, which may also turn it off.
  static bool _isSetIn(Map<String, dynamic> json) => const [
    'rapidTriggerSplit',
    'rapidTriggerActuationMm',
    'rapidTriggerPressMm',
    'rapidTriggerReleaseMm',
  ].any((key) => json[key] != null);

  final double? press;
  final double? release;

  /// Different distances for the two directions.
  bool get isSplit => press != release;

  @override
  bool operator ==(Object other) => other is RapidTrigger && other.press == press && other.release == release;

  @override
  int get hashCode => Object.hash(press, release);
}

/// A dated entry of the history. Days are "YYYY-MM-DD" texts, which sort by date.
class _Period {
  _Period(this.json)
    : id = asInt(json['id']),
      since = asStringOrNull(json['sinceDate']),
      keys = json['isGap'] == true ? const [] : _codes(json['keys']);

  static List<_Period> listOf(Object? value) => [for (final row in asObjectList(value)) _Period(row)];

  final Map<String, dynamic> json;
  final int id;

  /// Null when the player doesn't know.
  final String? since;
  final List<String> keys;

  bool get isGap => json['isGap'] == true;

  /// The day it ends (exclusive): as entered, or when the next one of [group] begins.
  String? untilIn(List<_Period> group) {
    if (json['untilAuto'] == false) return asStringOrNull(json['untilDate']);
    String? next;
    for (final other in group) {
      final start = other.since;
      if (other.id == id || start == null) continue;
      if (since case final own? when start.compareTo(own) <= 0) continue;
      if (next == null || start.compareTo(next) < 0) next = start;
    }
    return next;
  }

  bool covers(String day, List<_Period> group) {
    if (since case final start? when start.compareTo(day) > 0) return false;
    final until = untilIn(group);
    return until == null || day.compareTo(until) < 0;
  }

  static _Period? at(List<_Period> periods, String day) => latest([
    for (final period in periods)
      if (period.covers(day, periods)) period,
  ]);

  static _Period? latest(List<_Period> periods) {
    _Period? last;
    for (final period in periods) {
      if (last == null || period._compareTo(last) >= 0) last = period;
    }
    return last;
  }

  /// Unknown days come first.
  int _compareTo(_Period other) {
    final byDay = (since ?? '').compareTo(other.since ?? '');
    return byDay != 0 ? byDay : id.compareTo(other.id);
  }
}

Map<String, dynamic>? _map(Object? value) => value is Map<String, dynamic> ? value : null;

List<String> _codes(Object? value) => value is List ? value.whereType<String>().toList() : const [];
