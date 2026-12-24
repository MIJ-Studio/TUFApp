import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/models/keyboard_setup.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/profile/keyboard_module.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/select_menu.dart';

/// The keyboard module of player pages, with the shape of real responses (2026-12).
void main() {
  const codes = ['KeyQ', 'KeyW', 'KeyE', 'Space'];
  final geometry = {
    'id': 6,
    'name': '60%',
    'formFactor': '60',
    'keys': [
      for (final (index, code) in codes.indexed)
        {'code': code, 'label': code.replaceFirst('Key', ''), 'x': index, 'y': 0, 'w': 1, 'h': 1, 'bindable': true},
      {'code': 'Knob', 'label': 'LCD', 'x': 4, 'y': 0, 'w': 2, 'h': 1, 'bindable': false, 'variant': 'display'},
    ],
  };

  Map<String, dynamic> board({
    int id = 1,
    String? since,
    String? until,
    bool untilAuto = true,
    bool gap = false,
    String model = 'FUN60',
    String sensing = 'hall',
    Map<String, dynamic> more = const {},
  }) => {
    'id': id,
    'sinceDate': since,
    'untilDate': until,
    'untilAuto': untilAuto,
    'isGap': gap,
    'geometryId': 6,
    'customBrand': 'AKKO',
    'customModel': model,
    'sensing': sensing,
    'geometry': gap ? null : geometry,
    'switches': <Object>[],
    'keyOverrides': <Object>[],
    ...more,
  };

  Map<String, dynamic> period(List<String>? keys, {int id = 1, String? since, Object? setup, List<String>? ghost}) => {
    'id': id,
    'sinceDate': since,
    'untilDate': null,
    'untilAuto': true,
    'keys': keys,
    'ghostKeys': ghost ?? <String>[],
    'isGap': keys == null,
    'setup': setup,
  };

  Map<String, dynamic> lane(List<Object> periods, {int id = 1, String name = '2K'}) => {
    'id': id,
    'name': name,
    'periods': periods,
  };

  Map<String, dynamic> rig(List<Object> boards, List<Object> lanes, {int id = 1, String? name}) => {
    'id': id,
    'name': name,
    'boardPeriods': boards,
    'lanes': lanes,
  };

  final catalogJson = {
    'formFactors': [
      {'slug': '60', 'name': '60%'},
    ],
    'geometries': [geometry],
    'switches': [
      {'id': 10, 'name': 'Corsair OPX', 'sensing': 'optical', 'stem': 'linear', 'baseColor': '#f0f0f0'},
    ],
  };
  final catalog = KeyboardCatalog.fromJson(jsonDecode(jsonEncode(catalogJson)) as Map<String, dynamic>);

  KeyboardSetup setup(List<Object> rigs, {String today = '2026-12-23'}) => KeyboardSetup.fromJson(
    jsonDecode(jsonEncode({'visible': true, 'rigs': rigs})) as Map<String, dynamic>,
    catalog,
    today: DateTime.parse('${today}T12:00:00Z'),
  );

  group('기간', () {
    test('오늘 쓰는 키보드를 고르고, 다음 것이 시작하는 날을 끝으로 본다', () {
      final boards = [
        board(model: 'Old'),
        board(id: 2, model: 'Now', since: '2026-01-01'),
        board(id: 3, model: 'Next', since: '2027-01-01'),
      ];
      final lanes = [
        lane([
          period(['KeyQ']),
        ]),
      ];
      final now = setup([rig(boards, lanes)]).rigs.single;
      expect(now.title, 'AKKO Now');
      expect(now.formFactor, '60%');
      expect((now.since, now.until), ('2026-01-01', '2027-01-01'));

      final before = setup([rig(boards, lanes)], today: '2025-05-05').rigs.single;
      expect(before.title, 'AKKO Old');
      expect((before.since, before.until), (null, '2026-01-01'));
    });

    test('오늘 쓰는 것이 없으면 마지막 것을 보인다', () {
      final boards = [
        board(since: '2024-01-01', until: '2025-01-01', untilAuto: false),
        board(id: 2, since: '2025-01-01', gap: true),
      ];
      final shown = setup([
        rig(boards, [
          lane([
            period(['KeyQ']),
          ]),
        ]),
      ]).rigs.single;
      expect((shown.since, shown.until), ('2024-01-01', '2025-01-01'));
    });

    test('키 배치는 키 수가 같은 다음 배치가 시작하면 끝난다', () {
      final layouts = setup([
        rig(
          [board()],
          [
            lane([
              period(['KeyQ', 'KeyW'], since: '2025-01-01'),
              period(['KeyQ', 'KeyE'], id: 2, since: '2026-01-01'),
              period(['KeyW', 'KeyE'], id: 3, since: '2027-01-01'),
            ]),
            lane(id: 2, name: ' ', [
              period(['KeyQ', 'KeyW', 'Space'], id: 4),
            ]),
          ],
        ),
      ]).rigs.single.layouts;
      expect([for (final layout in layouts) layout.name], ['2K', '3K'], reason: '이름이 없으면 키 수');
      expect(layouts.first.keys, {'KeyQ', 'KeyE'});
      expect((layouts.first.since, layouts.first.until), ('2026-01-01', '2027-01-01'));
    });
  });

  test('빈 구성은 빼고, 쓰는 키가 하나도 없으면 비어 있다', () {
    final filled = rig(
      [board()],
      [
        lane([
          period(['KeyQ']),
        ]),
      ],
      id: 2,
    );
    expect(
      [
        for (final shown in setup([rig([], []), filled]).rigs) shown.id,
      ],
      [2],
    );
    expect(
      setup([
        rig([], []),
        rig([board()], []),
      ]).isEmpty,
      isTrue,
    );
    expect(KeyboardSetup.fromJson({'visible': false, 'rigs': <Object>[]}, catalog).isEmpty, isTrue);
  });

  test('배치에 저장한 설정이 키보드 설정보다 먼저고, 키마다 다른 값은 그 키에만', () {
    final layout = setup([
      rig(
        [
          board(more: {'actuationMm': 2, 'customSwitch': 'Board switch'}),
        ],
        [
          lane([
            period(
              ['KeyQ', 'KeyW'],
              setup: {
                'customSwitch': 'Jade Pro',
                'baseColor': '#abd4bd',
                'actuationMm': 0.5,
                'rapidTriggerSplit': true,
                'rapidTriggerPressMm': 0.1,
                'rapidTriggerReleaseMm': 1.3,
                'switches': [
                  {'switchId': 10},
                ],
                'keyOverrides': [
                  {'code': 'KeyQ', 'actuationMm': 0.15, 'periodSwitchIndex': 0},
                  {'code': 'KeyW', 'rapidTriggerSplit': false},
                  {'code': 'Space', 'socketEmpty': true},
                ],
              },
            ),
          ]),
        ],
      ),
    ]).rigs.single.layouts.single;

    expect(layout.actuation, {'KeyQ': 0.15, 'KeyW': 0.5, 'KeyE': 0.5});
    expect(layout.emptySockets, {'Space'});
    expect(layout.rapidTrigger.keys, ['KeyQ', 'KeyE'], reason: 'W는 꺼 두었다');
    expect(layout.rapidTrigger['KeyQ']!.isSplit, isTrue);
    expect([for (final used in layout.usedSwitches) used.name], ['Jade Pro', 'Corsair OPX'], reason: '많이 쓴 순서');
    final optical = layout.switches['KeyQ']!;
    expect((optical.sensing, optical.stem), (KeySensing.optical, SwitchStem.linear));
    expect((optical.baseColor, optical.topColor, optical.stemColor), ('#f0f0f0', '#f0f0f0', '#e23b3b'));
  });

  test('멤브레인은 스위치와 거리가 없다', () {
    final layout = setup([
      rig(
        [
          board(sensing: 'membrane', more: {'customSwitch': 'x', 'actuationMm': 2}),
        ],
        [
          lane([
            period(['KeyQ'], setup: {'customSwitch': 'y', 'actuationMm': 1}),
          ]),
        ],
      ),
    ]).rigs.single.layouts.single;
    expect(layout.switches, isEmpty);
    expect(layout.actuation, isEmpty);
    expect(KeyboardViewMode.of(layout), [KeyboardViewMode.keys]);
  });

  test('거리는 소수 한 자리부터', () {
    expect(
      [
        for (final mm in [2.0, 0.1, 0.15]) formatDepth(mm),
      ],
      ['2.0', '0.1', '0.15'],
    );
  });

  group('화면', () {
    /// Long enough for a menu to close and the picture to fade over after that.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pump(WidgetTester tester, List<Object>? rigs, {double width = 900}) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = MockClient((request) async {
        final body = request.url.path == '/v3/keyboards/catalog' ? catalogJson : {'visible': true, 'rigs': rigs};
        return rigs == null ? http.Response('{}', 500) : http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      });
      final app = AppController(api: TufApiClient(client: client));
      addTearDown(app.dispose);
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const Scaffold(body: SingleChildScrollView(child: KeyboardModule(playerId: 1))),
          ),
        ),
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    final hall = board(
      more: {'customSwitch': 'Jade Pro', 'actuationMm': 0.1, 'rapidTriggerActuationMm': 0.3, 'note': '메모'},
    );
    final two = [
      lane([
        period(['KeyQ', 'KeyW'], since: '2026-06-01'),
      ]),
      lane(id: 2, name: '3K', [
        period(['KeyQ', 'KeyW', 'Space'], id: 2),
      ]),
    ];

    testWidgets('키보드와 배치, 스위치 정보를 보이고 보기를 바꾼다', (tester) async {
      await pump(tester, [
        rig([hall], two),
      ]);
      expect(find.text('AKKO FUN60'), findsOneWidget);
      expect(find.text('Jade Pro'), findsOneWidget);
      expect(find.text('0.1 mm'), findsOneWidget);
      expect(find.text('0.3 mm'), findsOneWidget);
      expect(find.text('메모'), findsOneWidget);
      expect(find.text('고스트 키'), findsNothing, reason: '없으면 말하지 않는다');
      expect(find.bySemanticsLabel('쓰는 키: Q, W, Space'), findsOneWidget, reason: '마지막 배치가 먼저');

      final below = tester.getTopLeft(find.text('Jade Pro'));
      for (final mode in KeyboardViewMode.values) {
        await tester.tap(find.widgetWithText(FilledButton, mode.label));
        await settle(tester);
        expect(tester.widget<KeyboardPicture>(find.byType(KeyboardPicture)).mode, mode);
        expect(tester.getTopLeft(find.text('Jade Pro')), below, reason: '아래 내용이 움직이지 않는다');
      }
      expect(tester.takeException(), isNull);

      // Another layout.
      await tester.tap(find.byType(SelectMenu<KeyLayout>));
      await settle(tester);
      await tester.tap(find.text('2K').last);
      await settle(tester);
      expect(find.bySemanticsLabel('쓰는 키: Q, W'), findsOneWidget);
      expect(find.text('2026년 6월 1일부터'), findsOneWidget);
    });

    testWidgets('키보드가 여럿이면 고를 수 있고, 같은 이름에는 번호를 붙인다', (tester) async {
      await pump(tester, [
        rig([hall], two),
        rig([board(sensing: 'membrane')], two, id: 2),
        rig([hall], two, id: 3, name: '옛날 것'),
      ], width: 640);
      await tester.tap(find.byType(SelectMenu<KeyboardRig>));
      await settle(tester);
      expect(find.text('옛날 것'), findsOneWidget);
      await tester.tap(find.text('AKKO FUN60 (2)'));
      await settle(tester);
      expect(find.text('멤브레인'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing, reason: '볼 것이 키 배치뿐');
      expect(tester.takeException(), isNull);
    });

    testWidgets('고스트 키는 실제로 치는 키를 빼고 몇 개인지 보인다', (tester) async {
      await pump(tester, [
        rig(
          [hall],
          [
            lane([
              period(['KeyQ', 'KeyW'], ghost: ['KeyW', 'Space']),
            ]),
          ],
        ),
      ]);
      expect(find.text('고스트 키'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('보일 것이 없으면 사라진다', (tester) async {
      await pump(tester, [rig([], [])]);
      expect(find.text('키보드 세팅'), findsNothing);
    });

    testWidgets('불러오지 못하면 알린다', (tester) async {
      await pump(tester, null);
      expect(find.text('키보드 세팅을 불러오지 못했어요'), findsOneWidget);
    });
  });
}
