import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/pack.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/level_viewer_page.dart';
import 'package:tufapp/ui/pages/packs_page.dart';
import 'package:tufapp/ui/pages/profile/creator_profile_page.dart';
import 'package:tufapp/ui/pages/profile/player_profile_page.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/level_card.dart';
import 'package:tufapp/ui/widgets/level_info_dialog.dart';

/// Names open the person's page instead of the card they are on.
void main() {
  LevelCredit credit(String role, String name, [int? id]) => LevelCredit(role: role, creatorName: name, creatorId: id);

  Level level(List<LevelCredit> credits, {String? team, String? creator}) =>
      Level(id: 1, song: 'Song', artist: 'Artist', credits: credits, team: team, creator: creator);

  Future<AppController> pump(WidgetTester tester, Widget child, {List<Object> players = const []}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppController(
      api: TufApiClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('v3/players/search')) {
            return http.Response(jsonEncode({'results': players}), 200);
          }
          if (request.url.path.contains('passes/level/')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 5,
                  'levelId': 1,
                  'playerId': 25,
                  'scoreV2': 100,
                  'accuracy': 0.99,
                  'speed': 1,
                  'vidUploadDate': '2026-01-01T00:00:00.000Z',
                  'player': {'id': 25, 'name': 'Jipper'},
                },
              ]),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      ),
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return app;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Widget card(Level level) => Align(
    alignment: Alignment.topLeft,
    child: SizedBox(width: 1100, child: LevelCard(level: level, compact: false)),
  );

  testWidgets('레벨 카드의 제작자 이름마다 그 사람의 페이지가 열린다', (tester) async {
    await pump(tester, card(level([credit('charter', 'Aa', 7), credit('vfxer', 'Bb', 8)])));
    expect(find.text(' | '), findsOneWidget);
    await tap(tester, find.text('Bb'));
    expect(tester.widget<CreatorProfilePage>(find.byType(CreatorProfilePage)).creatorId, 8);
    expect(find.byType(LevelViewerPage), findsNothing);
  });

  testWidgets('이름만 있고 번호가 없으면 카드를 누른 것과 같다', (tester) async {
    await pump(tester, card(level([credit('charter', 'Aa')])));
    await tap(tester, find.text('Aa'));
    expect(find.byType(CreatorProfilePage), findsNothing);
    expect(find.byType(LevelViewerPage), findsOneWidget);
  });

  testWidgets('"2 more"는 모두가 나오는 레벨 정보를 연다', (tester) async {
    final people = [credit('charter', 'Aa', 7), credit('charter', 'Bb', 8), credit('charter', 'Cc', 9)];
    await pump(tester, card(level(people)));
    await tap(tester, find.text('2 more'));
    expect(find.byType(LevelInfoDialog), findsOneWidget);
    await tap(tester, find.text('Cc'));
    expect(find.byType(LevelInfoDialog), findsNothing);
    expect(tester.widget<CreatorProfilePage>(find.byType(CreatorProfilePage)).creatorId, 9);
  });

  testWidgets('팀 이름도 팀원이 나오는 레벨 정보를 연다', (tester) async {
    await pump(tester, card(level([credit('charter', 'Aa', 7)], team: 'Team X')));
    await tap(tester, find.text('Team X'));
    expect(find.byType(LevelInfoDialog), findsOneWidget);
    expect(find.text('Aa'), findsOneWidget);
  });

  testWidgets('이름에 마우스를 올리면 밑줄이 생긴다', (tester) async {
    await pump(tester, card(level([credit('charter', 'Aa', 7)])));
    TextDecoration? decoration() => tester.widget<Text>(find.text('Aa')).style?.decoration;
    expect(decoration(), isNot(TextDecoration.underline));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Aa')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(decoration(), TextDecoration.underline);
  });

  testWidgets('이미 열려 있는 사람의 페이지는 또 열지 않는다', (tester) async {
    await pump(tester, card(level([credit('charter', 'Aa', 7)])));
    // Kept: the callback of the name, as if it were on the opened page.
    final open = tester
        .widget<InkWell>(find.ancestor(of: find.text('Aa'), matching: find.byType(InkWell)).first)
        .onTap!;
    await tap(tester, find.text('Aa'));
    open();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CreatorProfilePage, skipOffstage: false), findsOneWidget);
  });

  testWidgets('레벨 상세의 기록 이름은 그 플레이어의 페이지를 연다', (tester) async {
    await pump(tester, LevelViewerPage(level: level(const [])));
    await tap(tester, find.text('Jipper').first);
    expect(tester.widget<PlayerProfilePage>(find.byType(PlayerProfilePage)).playerId, 25);
  });

  group('팩', () {
    Map<String, Object> player(int id, String user) => {
      'id': id,
      'user': {'id': user},
    };

    Future<AppController> pumpPack(WidgetTester tester, Map<String, Object> owner, List<Object> players) async {
      final app = await pump(tester, const PacksPage(), players: players);
      app.packs
        ..packs = [
          LevelPack.fromJson({'id': 'abc', 'name': 'Pack', 'levelCount': 0, 'packOwner': owner}),
        ]
        ..total = 1
        ..hasSearched = true;
      app.packs.notifyListeners();
      await tester.pump(const Duration(seconds: 1));
      return app;
    }

    testWidgets('만든 사람을 누르면 같은 계정의 플레이어 페이지가 열리고 팩은 열리지 않는다', (tester) async {
      final app = await pumpPack(
        tester,
        {'id': 'u1', 'username': 'star4th', 'nickname': 'Star'},
        [player(3, 'other'), player(13, 'u1')],
      );
      await tap(tester, find.text('Star'));
      expect(tester.widget<PlayerProfilePage>(find.byType(PlayerProfilePage)).playerId, 13);
      expect(app.packs.openedPack, isNull);
    });

    testWidgets('플레이어 페이지가 없으면 알려준다', (tester) async {
      final app = await pumpPack(tester, {'id': 'u1', 'username': 'star4th', 'nickname': 'Star'}, [player(3, 'other')]);
      final error = app.errors.first;
      await tap(tester, find.text('Star'));
      expect(find.byType(PlayerProfilePage), findsNothing);
      expect(await error, contains('Star 님은 플레이어 페이지가 없습니다'));
    });
  });
}
