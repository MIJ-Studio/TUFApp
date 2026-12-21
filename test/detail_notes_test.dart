import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
    testWidgets('레벨 상세: 설명은 접혀 있고, 난이도와 큐레이션 기록이 보인다 (폭 $width)', (tester) async {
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
      expect(find.text('난이도 변경 기록'), findsOneWidget);
      expect(find.text('큐레이션 기록'), findsOneWidget);
      expect(tip('U5 · 1,000 PP'), findsOneWidget, reason: '기본 점수는 난이도의 값');

      final note = find.byType(NoteCard);
      final folded = tester.getSize(note).height;
      await tester.tap(find.text('더 보기'));
      await tester.pumpAndSettle();
      expect(tester.getSize(note).height, greaterThan(folded));
      expect(find.text('접기'), findsOneWidget);
    });
  }

  testWidgets('설명과 기록 카드는 아주 좁아도 넘치지 않는다', (tester) async {
    final detail = LevelDetail.fromJson(levelOne());
    await pump(
      tester,
      Scaffold(
        body: ListView(
          children: [
            NoteCard(icon: Icons.notes, title: '설명', text: detail.curationDescription!),
            LevelHistoryCards(detail: detail),
          ],
        ),
      ),
      (_) => null,
      width: 420,
    );
    expect(tester.takeException(), isNull);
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
    expect(find.byType(NoteCard), findsNothing);
    expect(find.byType(LevelHistoryCards), findsNothing);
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
    expect(find.text('좋아요'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('U13~U14가 적당'), findsOneWidget);
    expect(find.text('이게되네'), findsOneWidget);
    expect(find.text('더 보기'), findsNothing, reason: '짧은 글은 접지 않는다');
  });
}
