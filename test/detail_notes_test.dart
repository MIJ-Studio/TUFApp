import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/models/facet.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/level_detail.dart';
import 'package:tufapp/core/models/pass.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/level_viewer_page.dart';
import 'package:tufapp/ui/pages/pass_viewer_page.dart';
import 'package:tufapp/ui/widgets/detail_notes.dart';
import 'package:tufapp/ui/widgets/hover_tip.dart';
import 'package:tufapp/ui/widgets/legacy_difficulty_icon.dart';
import 'package:tufapp/ui/widgets/level_card.dart';

/// Histories, descriptions, likes and comments on the level and pass details pages.
void main() {
  Object? fixture(String name) => jsonDecode(File('test/fixtures/$name.json').readAsStringSync());
  Map<String, dynamic> levelOne() => fixture('level_1_detail')! as Map<String, dynamic>;

  Finder tip(String message) => find.byWidgetPredicate((widget) => widget is HoverTip && widget.message == message);

  Future<void> pump(
    WidgetTester tester,
    Widget page,
    Object? Function(String path) respond, {
    double width = 1280,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppController(
      api: TufApiClient(
        client: MockClient((request) async {
          final body = respond(request.url.path);
          return body == null ? http.Response('{}', 404) : http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        }),
      ),
    );
    addTearDown(app.dispose);
    app.levels
      ..catalog = DifficultyCatalog([
        for (final row in fixture('difficulties')! as List) Difficulty.fromJson(row as Map<String, dynamic>),
      ])
      ..curationCatalog = FacetCatalog([
        for (final row in fixture('curation_types')! as List) FacetItem.fromJson(row as Map<String, dynamic>),
      ]);
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(theme: ThemeData.dark(), home: page),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  test('레벨 응답에서 설명과 기록을 읽고, 오래된 것부터 늘어놓는다', () {
    final detail = LevelDetail.fromJson(levelOne());
    expect(detail.level.song, 'multi_arm');
    expect(detail.level.midspinCount, 182);
    expect(detail.curationDescription, startsWith('The catalyst'));
    expect(detail.creatorDescription, isNull);
    expect(
      [for (final rerate in detail.rerates) (rerate.from.difficultyId, rerate.to.difficultyId)],
      [(43, 44), (44, 45)],
    );
    expect(detail.curationChanges.first.from, [4, 17, 20]);
    expect(detail.curationChanges.last.to, [17, 21]);
  });

  for (final width in [1280.0, 900.0]) {
    testWidgets('레벨 상세: 배너에 설명이 접혀 있고, 변경 기록은 버튼으로 연다 (폭 $width)', (tester) async {
      await pump(
        tester,
        const LevelViewerPage(
          level: Level(id: 1, song: 'multi_arm', artist: 'Frums'),
        ),
        (path) => path == '/v2/database/levels/1' ? levelOne() : null,
        width: width,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('큐레이션 설명'), findsOneWidget);
      expect(find.text('난이도 변경 기록'), findsNothing);

      await tester.tap(tip('변경 기록'));
      await tester.pumpAndSettle();
      expect(find.text('난이도 변경 기록'), findsOneWidget);
      expect(find.text('큐레이션 기록'), findsOneWidget);
      expect(tip('U5 · 1,000 PP'), findsOneWidget, reason: '기본 점수는 난이도의 값');

      await tester.tap(tip('변경 기록'));
      await tester.pumpAndSettle();
      expect(find.text('난이도 변경 기록'), findsNothing, reason: '다시 누르면 닫힌다');

      final note = find.byType(NotePanel);
      final folded = tester.getSize(note).height;
      expect(tester.getRect(find.widgetWithText(TextButton, '더 보기')).right, tester.getRect(note).right - 8);
      await tester.tap(find.text('더 보기'));
      await tester.pumpAndSettle();
      expect(tester.getSize(note).height, greaterThan(folded));
      expect(find.text('접기'), findsOneWidget);
    });
  }

  testWidgets('제작자 설명도 있으면 제목을 눌러 바꿔 본다', (tester) async {
    final json = levelOne();
    (json['level'] as Map<String, dynamic>)['description'] = '제작자가 쓴 글';
    await pump(
      tester,
      const LevelViewerPage(
        level: Level(id: 1, song: 'multi_arm', artist: 'Frums'),
      ),
      (path) => path == '/v2/database/levels/1' ? json : null,
      width: 900,
    );
    expect(find.text('제작자가 쓴 글'), findsNothing);
    await tester.tap(find.text('제작자 설명'));
    await tester.pumpAndSettle();
    expect(find.text('제작자가 쓴 글'), findsOneWidget);
    expect(find.textContaining('The catalyst'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('설명과 기록 카드는 아주 좁아도 넘치지 않는다', (tester) async {
    final detail = LevelDetail.fromJson(levelOne());
    await pump(
      tester,
      Scaffold(
        body: ListView(
          children: [
            NoteCard(icon: Icons.notes, title: '설명', text: detail.curationDescription!),
            LevelHistory(detail: detail),
          ],
        ),
      ),
      (_) => null,
      width: 420,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('PGU 이전 난이도는 숫자가 든 아이콘으로 보여준다', (tester) async {
    await pump(
      tester,
      const LevelViewerPage(
        level: Level(id: 1, song: 'x', artist: 'y'),
      ),
      (path) => path == '/v2/database/levels/1'
          ? {
              'level': {'id': 1, 'song': 'x', 'artist': 'y'},
              // Newest first, like the server.
              'rerateHistory': [
                {'oldLegacyValue': '20.4+', 'previousDiffId': null, 'newLegacyValue': null, 'newDiffId': 40},
                {'oldLegacyValue': '21', 'previousDiffId': null, 'newLegacyValue': '20.4+', 'newDiffId': null},
              ],
              'curationHistory': <Object>[],
            }
          : null,
    );
    await tester.tap(tip('변경 기록'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final icons = find.byType(LegacyDifficultyIcon);
    expect([for (final icon in tester.widgetList<LegacyDifficultyIcon>(icons)) icon.value], ['21', '20.4+', '20.4+']);
    expect({for (final icon in icons.evaluate()) icon.size}, {const Size.square(28)});
    // Drawn inside the circle, however long.
    for (final text in ['21', '20.4+']) {
      final label = tester.getRect(find.text(text).first);
      final circle = tester.getRect(find.ancestor(of: find.text(text), matching: icons).first);
      expect(circle.contains(label.topLeft) && circle.contains(label.bottomRight), isTrue, reason: text);
    }
  });

  test('옛 난이도 색: 21.0은 21과 같고, 모르는 값은 색이 없다', () {
    expect(LegacyDifficultyIcon.colorOf('21'), const Color(0xFF2F0565));
    expect(LegacyDifficultyIcon.colorOf('21.0'), LegacyDifficultyIcon.colorOf('21'));
    expect(LegacyDifficultyIcon.colorOf('20.0+'), LegacyDifficultyIcon.colorOf('20+'));
    expect(LegacyDifficultyIcon.colorOf('18'), isNull);
  });

  testWidgets('기록이 없는 레벨에는 아무것도 더하지 않는다', (tester) async {
    await pump(
      tester,
      const LevelViewerPage(
        level: Level(id: 1, song: 'x', artist: 'y'),
      ),
      (path) => path == '/v2/database/levels/1'
          ? {
              'level': {'id': 1, 'song': 'x', 'artist': 'y'},
              'rerateHistory': <Object>[],
              'curationHistory': <Object>[],
            }
          : null,
    );
    expect(find.byType(NotePanel), findsNothing);
    expect(tip('변경 기록'), findsNothing);
    expect(find.byIcon(Icons.arrow_drop_down), findsNothing, reason: '태그가 없으면 목록도 없다');
    for (final label in ['주간 노출', '팩 수록', '토너먼트 수록']) {
      expect(find.text(label), findsNothing);
    }
  });

  group('배너의 목록들', () {
    Object? respond(String path) => switch (path) {
      '/v2/database/levels/1' => {
        ...levelOne(),
        'level': {
          ...levelOne()['level'] as Map<String, dynamic>,
          'tags': [
            {'id': 15, 'name': 'Decorations', 'isCommunity': false},
            {'id': 50, 'name': 'Rolling', 'isCommunity': true, 'score': 0.914},
          ],
          'curationSchedules': [
            {'weekStart': '2025-09-01T00:00:00.000Z', 'listType': 'secondary'},
            {'weekStart': '2025-11-17T00:00:00.000Z', 'listType': 'primary'},
            {'weekStart': null, 'listType': 'primary'},
          ],
        },
      },
      '/v2/database/levels/packs' => {
        'total': 1,
        'packs': [
          {
            'id': 'OCu9ejmH',
            'name': 'LOTY',
            'levelCount': 192,
            'packOwner': {'id': 'x', 'nickname': 'TEO_72', 'username': 'teo_72'},
          },
        ],
      },
      '/v2/database/levels/1/tournament-appearances' => {
        'appearances': [
          {
            'placementId': 3618,
            'tier': {'code': 'GALLERY', 'label': 'GALLERY AWARD'},
            'tournament': {'id': 69, 'fullName': 'LOTY 2021 - Summer', 'sortYear': 2021, 'packRef': 'nadZIOuo'},
          },
        ],
      },
      _ => null,
    };

    Future<void> open(WidgetTester tester, double width) => pump(
      tester,
      const LevelViewerPage(
        level: Level(id: 1, song: 'multi_arm', artist: 'Frums'),
      ),
      respond,
      width: width,
    );

    testWidgets('태그를 누르면 이름과 투표 비율이 나온다', (tester) async {
      await open(tester, 1280);
      expect(find.text('Rolling'), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_drop_down));
      await tester.pumpAndSettle();
      expect(find.text('Decorations'), findsOneWidget);
      expect(find.text('Rolling'), findsOneWidget);
      expect(find.text('91%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('주간 노출, 팩, 토너먼트를 버튼으로 연다', (tester) async {
      await open(tester, 1280);
      await tester.tap(find.text('주간 노출'));
      await tester.pumpAndSettle();
      final newest = tester.getTopLeft(find.text('2025년 11월 17일')).dy;
      expect(newest, lessThan(tester.getTopLeft(find.text('2025년 9월 1일')).dy), reason: '최근 것부터');
      expect(find.text('1순위'), findsOneWidget);
      expect(find.text('2순위'), findsOneWidget);
      await tester.tap(find.text('주간 노출').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('팩 수록'));
      await tester.pumpAndSettle();
      expect(find.text('LOTY'), findsOneWidget);
      expect(find.text('TEO_72 · 레벨 192개'), findsOneWidget);
      await tester.tap(find.text('팩 수록').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('토너먼트 수록'));
      await tester.pumpAndSettle();
      expect(find.text('LOTY 2021 - Summer'), findsOneWidget);
      expect(find.text('GALLERY AWARD · 2021'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('태그가 많아도 시간·타일·BPM은 카드처럼 오른쪽에 남는다', (tester) async {
      await pump(
        tester,
        LevelViewerPage(
          level: Level(
            id: 1,
            song: 'x',
            artist: 'y',
            bpm: 180,
            tags: [for (var i = 0; i < 40; i++) LevelTag(id: i, name: 'tag $i')],
          ),
        ),
        (_) => null,
      );
      final arrow = tester.getRect(find.byIcon(Icons.arrow_drop_down));
      final meta = tester.getRect(find.byType(LevelMeta));
      expect((meta.center.dy - arrow.center.dy).abs(), lessThan(1), reason: '같은 줄');
      expect(tester.getTopLeft(find.text('제작자')).dx - meta.right, closeTo(16, 0.5), reason: '제작자 바로 왼쪽');
      expect(tester.takeException(), isNull);
    });

    testWidgets('팩을 누르면 팩 페이지로 간다', (tester) async {
      await open(tester, 1280);
      final app = AppScope.of(tester.element(find.byType(LevelViewerPage)));
      expect(app.page, isNot(AppPage.packs));
      await tester.tap(find.text('팩 수록'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('LOTY'));
      await tester.pumpAndSettle();
      expect(app.page, AppPage.packs);
      expect(tester.takeException(), isNull);
    });

    testWidgets('좁은 창에서는 아이콘만 두고 넘치지 않는다', (tester) async {
      await open(tester, 700);
      expect(find.text('팩 수록'), findsNothing);
      expect(find.byTooltip('팩 수록'), findsOneWidget);
      expect(find.byTooltip('주간 노출'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('기록 상세: 목록에 없던 좋아요와 플레이어의 글을 상세 응답에서 채운다', (tester) async {
    await pump(
      tester,
      PassViewerPage(
        level: const Level(id: 1, song: 'multi_arm', artist: 'Frums'),
        pass: LevelPass.fromJson({'id': 5, 'playerId': 7}),
      ),
      (path) => path == '/v2/database/passes/5'
          ? {'id': 5, 'playerId': 7, 'likes': 12, 'feelingExplanation': 'U13~U14가 적당', 'details': ' 이게되네 '}
          : null,
    );
    expect(tester.takeException(), isNull);
    // Likes are a heart at the top right of the card, above the score.
    expect(find.text('좋아요'), findsNothing);
    final likes = tester.getCenter(find.text('12'));
    expect(likes.dy, lessThan(tester.getCenter(find.text('점수')).dy));
    expect(tester.getCenter(find.byIcon(Icons.favorite_border)).dx, greaterThan(likes.dx));
    expect(find.text('U13~U14가 적당'), findsOneWidget);
    expect(find.text('이게되네'), findsOneWidget);
    expect(find.text('더 보기'), findsNothing, reason: '짧은 글은 접지 않는다');
  });
}
