import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/models/browse.dart';
import 'package:tufapp/core/models/pack.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/main.dart';

/// Pages come back the way they were left, and failures pop up.
void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tufapp_view_test_');
    AppSettings.directoryForTesting = dir.path;
  });
  tearDown(() {
    AppSettings.directoryForTesting = null;
    dir.deleteSync(recursive: true);
  });

  final requests = <Uri>[];
  AppController newApp() {
    requests.clear();
    return AppController(
      api: TufApiClient(
        client: MockClient((request) async {
          requests.add(request.url);
          final path = request.url.path;
          http.Response file(String name) =>
              http.Response.bytes(File('test/fixtures/$name.json').readAsBytesSync(), 200);
          if (path.endsWith('/difficulties')) return file('difficulties');
          if (path.contains('curations/types')) return file('curation_types');
          if (path.contains('leaderboard')) return file('leaderboard');
          return http.Response('{"results": [], "total": 0, "hasMore": false}', 200);
        }),
      ),
    );
  }

  Future<AppController> start({Map<String, Map<String, Object?>>? views}) async {
    final app = newApp();
    final settings = views == null
        ? await AppSettings.load()
        : AppSettings(libraryPath: p.join(dir.path, 'levels'), views: views);
    await app.initialize(settings: settings);
    expect(app.startupError, isNull);
    return app;
  }

  test('정렬·필터·보기 방식이 다음 실행에 그대로 돌아온다', () async {
    final first = await start(views: {});
    final pgu = first.levels.catalog!.pgu;
    first.levels
      ..setSort(const SortOption(LevelSortKey.bpm))
      ..toggleOrder()
      ..setCompact(true)
      ..toggleFilterOpen()
      ..setPguRange(3, 10)
      ..toggleSpecial(first.levels.catalog!.special.first.name)
      ..setClearedFilter(FilterState.hide)
      ..setSearchText('찾던 곡');
    first.packs.setSort(PackSort.name);
    first.clears
      ..setPguRange(1, 5)
      ..setIncludeQ(true)
      ..setQRange(2, 4)
      ..toggleTag(7)
      ..setTagsMatchAll(true)
      ..setKeyCount(KeyCountFilter.values.last);
    first.creators.toggleOrder();
    first.library.setSort(LibrarySort.size);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    first.dispose();

    final second = await start();
    final levels = second.levels;
    expect(levels.sort.key, LevelSortKey.bpm);
    expect(levels.ascending, isTrue);
    expect(levels.compact, isTrue);
    expect(levels.filterOpen, isTrue);
    expect((levels.pguLower, levels.pguUpper), (3, 10));
    expect(levels.selectedSpecials, first.levels.selectedSpecials);
    expect(levels.clearedFilter, FilterState.hide);
    expect(levels.searchText, isEmpty, reason: '검색어는 기억하지 않는다');
    expect(second.packs.sort, PackSort.name);
    expect((second.clears.pguLower, second.clears.pguUpper), (1, 5));
    expect((second.clears.includeQ, second.clears.qLower, second.clears.qUpper), (true, 2, 4));
    expect(second.clears.keyCount, KeyCountFilter.values.last);
    expect(second.clears.selectedTagIds, {7});
    expect(second.clears.tagsMatchAll, isTrue);
    expect(second.creators.descending, isFalse);
    expect(second.library.sort, LibrarySort.size);

    // The first search already uses them.
    final search = requests.where((uri) => uri.path.endsWith('/levels')).toList();
    expect(search, hasLength(1));
    expect('${search.single}', contains('BPM_ASC'));
    expect('${search.single}', contains(pgu[3].name));

    // Back to the defaults leaves nothing in the file.
    levels
      ..resetFilters()
      ..setSort(defaultLevelSort)
      ..toggleOrder()
      ..setCompact(false)
      ..toggleFilterOpen();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    second.dispose();
    // On a busy machine the last save can still have the file open.
    final file = File(p.join(dir.path, 'settings.json'));
    String? text;
    for (var tries = 0; text == null && tries < 50; tries++) {
      try {
        text = file.readAsStringSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    final json = jsonDecode(text!) as Map;
    expect((json['views'] as Map).keys, isNot(contains('levels')));
    expect((json['views'] as Map).keys, contains('packs'));
  });

  test('저장된 값이 이상하거나 이제 없는 것이면 건너뛴다', () async {
    final app = await start(
      views: {
        'levels': {
          'sort': 'gone',
          'compact': 'yes',
          'pgu': ['P1', 'Z99'],
          'special': ['없는 난이도', 3],
          'tags': 'x',
          'cleared': 7,
        },
        'packs': {'sort': null, 'ascending': true},
        'clears': {'pgu': 5},
      },
    );
    final levels = app.levels;
    expect(levels.sort.key, defaultLevelSort.key);
    expect(levels.compact, isFalse);
    expect(levels.activeFilterCount, 0);
    expect(app.packs.descending, isFalse);
    expect(app.clears.activeFilterCount, 0);
    app.dispose();
  });

  testWidgets('실패는 어느 페이지에서든 알림으로 뜨고 마지막 것만 남는다', (tester) async {
    final app = newApp();
    addTearDown(app.dispose);
    await tester.pumpWidget(TufApp(controller: app));
    app
      ..reportError('첫 번째')
      ..reportError('두 번째');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final bar = find.byType(SnackBar);
    expect(find.descendant(of: bar, matching: find.text('두 번째')), findsOneWidget);
    expect(find.descendant(of: bar, matching: find.text('첫 번째')), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(bar, findsNothing);
  });

  testWidgets('창을 가장 작게 줄여도 모든 페이지가 넘치지 않는다', (tester) async {
    // The smallest window (win32_window.cpp) without its frame.
    await tester.binding.setSurfaceSize(const Size(944, 501));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() => (FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Roboto.ttf'))).load());
    late AppController app;
    await tester.runAsync(() async => app = await start(views: {}));
    addTearDown(app.dispose);
    await tester.pumpWidget(TufApp(controller: app));
    app.levels.toggleFilterOpen();
    app.clears.toggleFilterOpen();
    app.creators.toggleFilterOpen();
    for (final page in AppPage.values) {
      app.setPage(page);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: '$page');
      }
    }
    // The filters' saving timer.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 1));
  });
}
