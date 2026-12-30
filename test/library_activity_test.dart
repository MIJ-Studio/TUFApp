import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/level_downloader.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/library_organizer.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/main.dart';
import 'package:tufapp/ui/pages/level_viewer_page.dart';
import 'package:tufapp/ui/widgets/activity_button.dart';
import 'package:tufapp/ui/widgets/common.dart';

/// Downloads run when the test says so.
class _FakeManager extends LevelManager {
  _FakeManager(super.api, super.library);

  final started = <int>[];
  final _ends = <int, Completer<void>>{};

  void finish(int id) => _ends[id]!.complete();
  void fail(int id, String message) => _ends[id]!.completeError(TufApiException(message));

  @override
  Future<InstalledLevel> install(
    Level level, {
    void Function(InstallProgress progress)? onProgress,
    CancelToken? cancelToken,
    String? parentFolder,
  }) async {
    started.add(level.id);
    final end = _ends[level.id] = Completer<void>();
    onProgress?.call(
      InstallProgress(level.id, InstallStage.downloading, const DownloadProgress(512 * 1024, 1024 * 1024)),
    );
    await Future.any([end.future, if (cancelToken != null) cancelToken.whenCancelled]);
    cancelToken?.throwIfCancelled();
    return InstalledLevel(
      levelId: level.id,
      song: level.song,
      artist: level.artist,
      fileId: level.fileId ?? '',
      folderName: 'level${level.id}',
      sizeBytes: 2048,
      installedAt: DateTime(2026),
    );
  }
}

Level _level(int id) => Level(id: id, song: 'Song $id', artist: 'Artist');

/// Lets everything already completed run.
Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('tufapp_activity_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// Writes a library index with [folders] (level id → folder), all with file id "old".
  void writeLibrary(Map<int, String> folders) {
    for (final folder in folders.values) {
      Directory(p.join(root.path, folder)).createSync(recursive: true);
      File(p.join(root.path, folder, 'main.adofai')).writeAsStringSync('{}');
    }
    File(p.join(root.path, LevelLibrary.indexFileName)).writeAsStringSync(
      jsonEncode([
        for (final MapEntry(key: id, value: folder) in folders.entries)
          InstalledLevel(
            levelId: id,
            song: 'Song $id',
            artist: 'Artist',
            fileId: 'old',
            folderName: folder,
            sizeBytes: 1024,
            installedAt: DateTime(2026),
          ).toJson(),
      ]),
    );
  }

  for (final width in [1300.0, 700.0]) {
    testWidgets('레벨 페이지에서 받는 동안 배너에 진행 상황이 보인다 (폭 $width)', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
      addTearDown(app.dispose);
      final library = (await tester.runAsync(() => LevelLibrary.open(root.path)))!;
      final manager = app.installs.manager = _FakeManager(app.api, library);
      const level = Level(
        id: 7,
        song: 'Song',
        artist: 'Artist',
        dlLink: 'https://api.tuforums.com/cdn/01345520-f812-4f61-8da2-4edbf1a5f58a',
      );
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: const MaterialApp(home: LevelViewerPage(level: level)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('받기'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(manager.started, [7]);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(JobProgressIndicator)).width, greaterThan(100));

      manager.finish(7);
      await tester.pumpAndSettle();
      expect(find.byType(JobProgressIndicator), findsNothing);
    });
  }

  group('다운로드 대기열', () {
    late InstallCenter installs;
    late _FakeManager manager;

    setUp(() async {
      installs = InstallCenter(onStatus: (_) {});
      installs.manager = manager = _FakeManager(TufApiClient(), await LevelLibrary.open(root.path));
    });

    test('한 번에 3개까지 받고 나머지는 순서대로 기다린다', () async {
      final all = Future.wait([for (var id = 1; id <= 5; id++) installs.install(_level(id))]);
      await _flush();
      expect(manager.started, [1, 2, 3]);
      expect(installs.activeCount, 5);
      expect(installs.jobFor(4)!.phase, InstallPhase.queued);
      expect(installs.progress, closeTo(0.3, 0.001), reason: '5개 중 3개가 절반씩');

      manager.finish(2);
      await _flush();
      expect(manager.started, [1, 2, 3, 4]);
      expect(installs.progress, closeTo((1 + 1.5) / 5, 0.001));

      for (final id in [1, 3, 4]) {
        manager.finish(id);
      }
      await _flush();
      manager.finish(5);
      expect(await all, everyElement(isTrue));
      expect(installs.activeCount, 0);
      expect(installs.recent.first.levelId, 5, reason: '최근 것이 위로');
    });

    test('기다리던 것을 취소하면 시작하지 않고, 자리는 다음 것이 쓴다', () async {
      final all = Future.wait([for (var id = 1; id <= 5; id++) installs.install(_level(id))]);
      await _flush();
      installs.jobFor(4)!.cancel();
      await _flush();
      expect(installs.jobFor(4), isNull);
      manager.finish(1);
      await _flush();
      expect(manager.started, [1, 2, 3, 5]);

      installs.cancelAll();
      expect(await all, [true, false, false, false, false]);
      expect(installs.recent.map((job) => job.levelId), [1], reason: '취소한 것은 기록에 남기지 않는다');

      // Every slot was given back.
      unawaited(Future.wait([for (var id = 11; id <= 14; id++) installs.install(_level(id))]));
      await _flush();
      expect(manager.started.skip(4), [11, 12, 13]);
      installs.cancelAll();
      await _flush();
    });

    test('실패는 이유와 함께 남고 다시 시도하면 기록에서 빠진다', () async {
      final first = installs.install(_level(1), parentFolder: 'pack');
      await _flush();
      manager.fail(1, 'broken');
      expect(await first, isFalse);
      expect(installs.failedCount, 1);
      expect(installs.recent.single.error, 'broken');

      final again = installs.retry(installs.recent.single);
      await _flush();
      expect(installs.failedCount, 0);
      expect(installs.jobFor(1)!.parentFolder, 'pack');
      manager.finish(1);
      expect(await again, isTrue);
    });

    test('대기 중인 항목을 취소해도 전체 진행률이 올라가지 않고, dispose해도 안전하다', () async {
      final all = Future.wait([for (var id = 1; id <= 5; id++) installs.install(_level(id))]);
      await _flush();
      expect(installs.progress, closeTo(1.5 / 5, 0.001));

      installs.jobFor(4)!.cancel();
      installs.jobFor(5)!.cancel();
      await _flush();
      // Only 3 jobs remain, each at 50% -> 50%, not inflated by the 2 cancelled items.
      expect(installs.progress, closeTo(0.5, 0.001));
      expect(installs.runningJobs, hasLength(3));

      installs.dispose();
      await all;
      expect(installs.activeCount, 0);
    });
  });

  group('업데이트 확인', () {
    /// Levels whose id is in [changed] have a new file; ids in [broken] make their request fail.
    TufApiClient server({Set<int> changed = const {}, Set<int> broken = const {}, List<int>? requests}) => TufApiClient(
      client: MockClient((request) async {
        final query = request.url.queryParameters['query'] ?? '';
        final ids = [for (final match in RegExp(r'id:(\d+)').allMatches(query)) int.parse(match.group(1)!)];
        requests?.add(ids.length);
        if (ids.any(broken.contains)) return http.Response('{}', 500);
        return http.Response(
          jsonEncode({
            'results': [
              for (final id in ids) {'id': id, 'song': 'Song $id', 'fileId': changed.contains(id) ? 'new' : 'OLD'},
            ],
          }),
          200,
        );
      }),
    );

    test('여러 레벨을 한 번에 물어보고, 확인하지 못한 수를 알려준다', () async {
      writeLibrary({for (var id = 10000; id < 10100; id++) id: 'level$id'});
      final requests = <int>[];
      final manager = LevelManager(
        server(changed: {10003, 10099}, broken: {10030}, requests: requests),
        await LevelLibrary.open(root.path),
      );
      final progress = <int>[];
      final result = await manager.checkUpdates(onProgress: (done, total) => progress.add(done));

      expect(result.updates.map((update) => update.installed.levelId), [10003, 10099]);
      expect(result.unchecked, 23);
      expect(requests, hasLength(lessThan(10)));
      expect(progress.last, 100);
    });

    test('다른 폴더에 있는 업데이트도 찾고, 그 레벨이 있는 폴더를 연다', () async {
      writeLibrary({1: 'level1', 2: 'pack/inner/level2', 3: 'pack/level3'});
      final messages = <String>[];
      final library = LibraryController(
        api: server(changed: {2, 3}),
        installs: InstallCenter(onStatus: messages.add),
        onStatus: messages.add,
      );
      addTearDown(library.dispose);
      await library.open(root.path);
      await library.checkUpdatesOnce();

      expect(library.updateCount, 2);
      expect(library.lastUpdateCheck, isNotNull);
      expect(library.updatesInside('pack'), hasLength(2));
      expect(library.updatesInside('pack/inner').single.id, 2);
      expect(library.updatesInside('pac'), isEmpty);

      await library.reveal(2);
      expect(library.currentPath, 'pack/inner');
      expect(library.selection, {'pack/inner/level2'});
    });

    test('업데이트 확인 시 파일이 그대로여도 바뀐 난도·메타데이터를 라이브러리에 반영한다', () async {
      Directory(p.join(root.path, 'level17835')).createSync(recursive: true);
      File(p.join(root.path, LevelLibrary.indexFileName)).writeAsStringSync(
        jsonEncode([
          InstalledLevel(
            levelId: 17835,
            song: '1KXYZ',
            artist: 'Silentroom',
            creator: 'Old',
            difficulty: 'UQ3',
            fileId: 'SAME',
            folderName: 'level17835',
            sizeBytes: 100,
            installedAt: DateTime(2026, 11, 16),
          ).toJson(),
        ]),
      );
      final api = TufApiClient(
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'results': [
                  {
                    'id': 17835,
                    'song': '1KXYZ∅',
                    'artist': 'Silentroom',
                    'creator': '노가다 크루',
                    'difficulty': {'id': 54, 'name': 'U14', 'type': 'PGU'},
                    'fileId': 'SAME',
                  },
                ],
              }),
            ),
            200,
          ),
        ),
      );
      addTearDown(api.close);

      final library = LibraryController(
        api: api,
        installs: InstallCenter(onStatus: (_) {}),
        onStatus: (_) {},
      );
      addTearDown(library.dispose);
      await library.open(root.path);
      expect(library.library!.get(17835)!.difficulty, 'UQ3');

      await library.checkUpdates();
      final updated = library.library!.get(17835)!;
      expect(updated.difficulty, 'U14');
      expect(updated.song, '1KXYZ∅');
      expect(updated.creator, '노가다 크루');
      expect(library.updateCount, 0);
      expect((library.entries.single as LevelEntry).level.difficulty, 'U14');
    });

    test('서버에 닿지 못하면 이전 결과를 지우지 않고, 자동 확인은 조용하다', () async {
      writeLibrary({1: 'level1'});
      final messages = <String>[];
      final library = LibraryController(
        api: server(broken: {1}),
        installs: InstallCenter(onStatus: messages.add),
        onStatus: messages.add,
      );
      addTearDown(library.dispose);
      await library.open(root.path);
      await library.checkUpdatesOnce();
      expect(messages, isEmpty);
      expect(library.lastUpdateCheck, isNull, reason: '다음에 다시 확인한다');
      await library.checkUpdates();
      expect(messages.last, contains('확인하지 못했습니다'));
    });

    test('업데이트 확인을 취소하거나 외부 링크로 바뀐 레벨은 건너뛴다', () async {
      writeLibrary({1: 'level1', 2: 'level2'});
      final externalApi = TufApiClient(
        client: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'results': [
                {'id': 1, 'song': 'Song 1', 'fileId': 'new', 'dlLink': 'https://drive.google.com/file'},
                {'id': 2, 'song': 'Song 2', 'fileId': 'new', 'dlLink': 'https://cdn.tuforums.com/2.zip'},
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(externalApi.close);
      final manager = LevelManager(externalApi, await LevelLibrary.open(root.path));
      final result = await manager.checkUpdates();
      expect(result.updates.map((u) => u.installed.levelId), [2]);

      final stuck = Completer<http.Response>();
      final slowManager = LevelManager(
        TufApiClient(client: MockClient((_) => stuck.future)),
        await LevelLibrary.open(root.path),
      );
      final cancel = CancelToken();
      final checking = slowManager.checkUpdates(cancelToken: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      await expectLater(checking.timeout(const Duration(seconds: 2)), throwsA(isA<OperationCancelledException>()));
    });
  });

  group('화면', () {
    late AppController app;
    late _FakeManager manager;

    Future<void> pumpLibrary(WidgetTester tester, {double zoom = 1, Map<int, String>? levels}) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      writeLibrary(levels ?? {1: 'level1', 2: 'level2', 3: 'pack/level3'});
      app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
      addTearDown(app.dispose);
      app.zoom = zoom;
      await tester.runAsync(() => app.library.open(root.path));
      app.installs.manager = manager = _FakeManager(app.api, app.library.library!);
      app.page = AppPage.library;
      await tester.pumpWidget(TufApp(controller: app));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> rightClick(WidgetTester tester, Offset at) async {
      await tester.tapAt(at, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
      await settle(tester);
    }

    for (final zoom in [1.0, 1.5]) {
      testWidgets('우클릭 메뉴는 배율 $zoom에서도 누른 자리에 뜨고, 다른 항목을 누르면 바로 옮겨 간다', (tester) async {
        await pumpLibrary(tester, zoom: zoom);
        final first = tester.getCenter(find.text('Song 1')) + const Offset(40, 0);
        await rightClick(tester, first);
        expect(find.text('레벨 정보 보기'), findsOneWidget);
        expect(app.library.selection, {'level1'});

        // Near the bottom the menu opens upwards, so its bottom corner is at the pointer.
        double cornerDistance(Offset at) {
          final menu = tester.getRect(
            find.ancestor(of: find.text('레벨 정보 보기'), matching: find.byType(FocusScope)).first,
          );
          return math.min((menu.topLeft - at).distance, (menu.bottomLeft - at).distance);
        }

        expect(cornerDistance(first), lessThan(1));

        final second = tester.getCenter(find.text('Song 2')) - const Offset(20, 0);
        await rightClick(tester, second);
        expect(find.text('레벨 정보 보기'), findsOneWidget, reason: '한 번만 눌러도 새 자리에 뜬다');
        expect(cornerDistance(second), lessThan(1));
        expect(app.library.selection, {'level2'});

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(find.text('레벨 정보 보기'), findsNothing);
      });
    }

    testWidgets('메뉴를 키보드로 쓰고, 연 대화상자에 바로 입력된다', (tester) async {
      await pumpLibrary(tester);
      await rightClick(tester, tester.getCenter(find.text('pack')));
      expect(find.text('열기'), findsOneWidget);
      // Open, Open in Explorer, Rename
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('열기'), findsNothing);
      expect(tester.widget<EditableText>(find.byType(EditableText).last).focusNode.hasFocus, isTrue);
    });

    testWidgets('⋮ 버튼은 메뉴를 열고, 다시 누르면 닫는다', (tester) async {
      await pumpLibrary(tester);
      final button = find.byIcon(Icons.more_vert).last;
      await tester.tap(button);
      await settle(tester);
      expect(find.text('폴더로 이동'), findsOneWidget);
      await tester.tap(button);
      await settle(tester);
      expect(find.text('폴더로 이동'), findsNothing);
      // The next click opens it again.
      await tester.tap(button);
      await settle(tester);
      expect(find.text('폴더로 이동'), findsOneWidget);
    });

    testWidgets('빈 곳을 우클릭하면 선택이 풀리고 폴더 메뉴가 뜬다', (tester) async {
      await pumpLibrary(tester);
      app.library.selectAll();
      await settle(tester);
      await rightClick(tester, const Offset(700, 700));
      expect(find.text('모두 선택'), findsOneWidget);
      expect(app.library.selection, isEmpty);
    });

    testWidgets('작업 버튼을 누르면 받는 중·대기·실패가 보이고 취소할 수 있다', (tester) async {
      await pumpLibrary(tester);
      final button = find.descendant(of: find.byType(ActivityButton), matching: find.byType(IconButton));
      expect(button, findsNothing, reason: '할 일이 없으면 없다');

      for (var id = 11; id <= 15; id++) {
        unawaited(app.installs.install(_level(id)));
      }
      await settle(tester);
      await tester.tap(button);
      await settle(tester);
      expect(find.text('Song 11 - Artist'), findsOneWidget);
      expect(find.textContaining('50%  ·  512 KB / 1.0 MB'), findsNWidgets(3));
      expect(find.text('대기 중'), findsNWidgets(2));

      manager.fail(11, '서버 오류');
      await settle(tester);
      expect(find.text('서버 오류'), findsOneWidget);
      expect(find.byTooltip('다시 시도'), findsOneWidget);

      await tester.tap(find.text('모두 취소'));
      await settle(tester);
      expect(app.installs.activeCount, 0);
      expect(find.text('대기 중'), findsNothing);
      await tester.tap(find.text('기록 지우기'));
      await settle(tester);
      expect(find.text('진행 중인 작업이 없습니다'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('낮은 창에서는 작업 목록만 스크롤되고 제목은 남는다', (tester) async {
      await pumpLibrary(tester);
      for (var id = 11; id <= 18; id++) {
        unawaited(app.installs.install(_level(id)));
      }
      await settle(tester);
      await tester.binding.setSurfaceSize(const Size(1400, 340));
      tester.view
        ..physicalSize = const Size(1400, 340)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(ActivityButton), matching: find.byType(IconButton)));
      await settle(tester);

      final list = find.ancestor(of: find.text('Song 11 - Artist').last, matching: find.byType(Scrollable));
      expect(list, findsOneWidget, reason: '목록을 감싼 메뉴는 스크롤되지 않는다');
      expect(tester.state<ScrollableState>(list).position.maxScrollExtent, greaterThan(0));
      app.installs.cancelAll();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
