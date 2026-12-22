import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/library_organizer.dart';
import 'package:tufapp/core/models/browse.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/main.dart';
import 'package:tufapp/ui/pages/creators_page.dart';
import 'package:tufapp/ui/pages/leaderboard_page.dart';
import 'package:tufapp/ui/pages/levels_page.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/level_card.dart';
import 'package:tufapp/ui/widgets/page_layout.dart';

/// Lists are told how tall their rows are, so jumping far doesn't build every row in between.
void main() {
  AppController newApp() => AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));

  List<Map<String, dynamic>> results(String name) =>
      ((jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map)['results'] as List).cast();

  testWidgets('목록에 알려 준 줄 높이가 실제 내용 높이와 같다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = newApp();
    addTearDown(app.dispose);
    // Rounding of text lines depends on the font, so use the real one.
    await (FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Roboto.ttf'))).load();
    for (final scale in [1.0, 1.1, 1.25, 1.5]) {
      late double player, creator;
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            theme: buildAppTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  player = LeaderboardRow.heightOf(context);
                  creator = CreatorRow.heightOf(context);
                  return SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final json in results('leaderboard').take(3))
                          LeaderboardRow(player: LeaderboardPlayer.fromJson(json), sort: LeaderboardSort.rankedScore),
                        for (final json in results('creators').take(3))
                          CreatorRow(creator: CreatorListEntry.fromJson(json), sort: CreatorSort.values.first),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getSize(find.byType(LeaderboardRow).first).height, player, reason: '글자 배율 $scale');
      expect(tester.getSize(find.byType(CreatorRow).first).height, creator, reason: '글자 배율 $scale');
    }
  });

  group('레벨 목록', () {
    late AppController app;

    Future<ScrollPosition> pump(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      app = newApp();
      addTearDown(app.dispose);
      app.levels
        ..catalog = DifficultyCatalog(
          (jsonDecode(File('test/fixtures/difficulties.json').readAsStringSync()) as List)
              .cast<Map<String, dynamic>>()
              .map(Difficulty.fromJson),
        )
        ..filterOpen = false
        ..hasSearched = true
        ..total = 400
        ..levels.addAll([for (var id = 1; id <= 400; id++) Level(id: id, song: 'Song $id', artist: 'Artist')]);
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: LevelsPage()),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!.position;
    }

    testWidgets('끝으로 뛰어도 화면 근처의 카드만 만든다', (tester) async {
      final position = await pump(tester);
      final built = <int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget case LevelCard(:final level)) built.add(level.id);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      debugOnRebuildDirtyWidget = null;
      expect(find.text('Song 400'), findsOneWidget);
      expect(built, isNotEmpty);
      expect(built.length, lessThan(30));
    });

    testWidgets('간단히 보기로 바꿔도 맨 위에 보이던 레벨이 그대로 있다', (tester) async {
      final position = await pump(tester);
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pump();

      int top() {
        final cards = find.byType(LevelCard).evaluate().where((card) {
          final box = card.renderObject! as RenderBox;
          return box.localToGlobal(Offset(0, box.size.height)).dy > 0;
        });
        return (cards.first.widget as LevelCard).level.id;
      }

      final before = top();
      app.levels.setCompact(!app.levels.compact);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        expect(top(), closeTo(before, 1));
      }
      expect(tester.getSize(find.byType(LevelCard).first).height, LevelCard.heightOf(compact: true));

      app.levels.setCompact(!app.levels.compact);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(top(), closeTo(before, 1));
      expect(tester.getSize(find.byType(LevelCard).first).height, LevelCard.heightOf(compact: false));
    });
  });

  testWidgets('라이브러리: ↓를 누르고 있으면 선택이 계속 내려가고, 줄이 넘치지 않는다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final root = Directory.systemTemp.createTempSync('tufapp_heights_');
    addTearDown(() => root.deleteSync(recursive: true));
    for (var i = 1; i <= 60; i++) {
      final dir = Directory(p.join(root.path, i <= 5 ? 'folder$i' : 'level${'$i'.padLeft(2, '0')}'))..createSync();
      if (i > 5) File(p.join(dir.path, 'main.adofai')).writeAsStringSync('{}');
    }
    File(p.join(root.path, LevelLibrary.indexFileName)).writeAsStringSync(
      jsonEncode([
        for (var i = 6; i <= 40; i++)
          {
            'levelId': i,
            'song': 'Song $i',
            'artist': 'Artist',
            'fileId': 'f',
            'folderName': 'level${'$i'.padLeft(2, '0')}',
            'installedAt': '2026-01-01T00:00:00Z',
          },
      ]),
    );
    final app = newApp();
    addTearDown(app.dispose);
    await tester.runAsync(() => app.library.open(root.path));
    app.page = AppPage.library;
    await tester.pumpWidget(TufApp(controller: app));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('folder1'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 19; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 33));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    expect(app.library.selection, {app.library.entries[20].relativePath});
    expect(find.text('Song 21'), findsOneWidget, reason: '선택한 줄이 보이게 따라간다');

    // The list knows its exact length: rows of three kinds and the space for the selection bar.
    final list = tester.renderObject<RenderSliver>(
      find.descendant(of: find.byType(PageRows), matching: find.byType(KnownExtentList)).last,
    );
    final rows = [for (final entry in app.library.entries) entry is LevelEntry ? 94.0 : 82.0];
    expect(list.geometry!.scrollExtent, closeTo(rows.reduce((a, b) => a + b), 0.01));
  });
}
