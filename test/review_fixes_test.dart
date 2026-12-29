import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/app/paged_list.dart';
import 'package:tufapp/core/image_cache_store.dart';
import 'package:tufapp/core/level_downloader.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';

/// Guards fixes made during code review from regressing.
void main() {
  group('다음 묶음을 받다가 실패하면', () {
    test('저절로 다시 받지 않고, 다시 시도를 눌러야 받는다', () async {
      final list = _FlakyList();
      await list.reload();
      expect(list.items, [0, 1]);

      list.failNext = true;
      await list.loadMore();
      expect(list.loadMoreError, isNotNull);
      final calls = list.calls;

      // No requests however often it is called during rebuilds.
      for (var i = 0; i < 5; i++) {
        await list.loadMore();
      }
      expect(list.calls, calls, reason: '실패한 뒤에는 쏟아지듯 다시 요청하지 않는다');

      await list.retryLoadMore();
      expect(list.loadMoreError, isNull);
      expect(list.items, [0, 1, 2, 3]);
    });

    test('새로 검색하면 실패 표시가 지워진다', () async {
      final list = _FlakyList();
      await list.reload();
      list.failNext = true;
      await list.loadMore();
      expect(list.loadMoreError, isNotNull);
      await list.reload();
      expect(list.loadMoreError, isNull);
    });
  });

  group('받은 레벨 목록 파일이 깨져 있으면', () {
    late Directory root;
    setUp(() async => root = await Directory.systemTemp.createTemp('tufapp_review_'));
    tearDown(() async => root.delete(recursive: true));

    File index() => File(p.join(root.path, LevelLibrary.indexFileName));

    test('읽을 수 없는 파일은 남겨 두고 빈 목록으로 시작한다 (멈추지 않는다)', () async {
      await index().writeAsString('{not json');
      final library = await LevelLibrary.open(root.path);
      expect(library.getAll(), isEmpty);
      expect(library.recovery, isNotNull);
      final backups = root.listSync().where(
        (e) => p.basename(e.path).startsWith('${LevelLibrary.indexFileName}.broken'),
      );
      expect(backups, hasLength(1), reason: '원래 파일은 지우지 않는다');
    });

    test('폴더 이름이 비었거나 라이브러리 밖을 가리키는 항목은 뺀다', () async {
      Map<String, Object?> entry(int id, Object? folder) => {
        'levelId': id,
        'song': 's$id',
        'artist': 'a',
        'fileId': 'f',
        'folderName': folder,
        'installedAt': '2026-01-01T00:00:00Z',
      };
      await index().writeAsString(
        jsonEncode([
          entry(1, '#1 good'),
          entry(2, ''),
          entry(3, '../outside'),
          entry(4, null),
          entry(5, 42),
          {'levelId': 'not a number'},
        ]),
      );
      final library = await LevelLibrary.open(root.path);
      expect(library.getAll().map((l) => l.levelId), [1]);
      expect(library.recovery, contains('5개'));
    });

    test('레벨을 지울 때 라이브러리 폴더 자체는 절대 지우지 않는다', () async {
      final keep = File(p.join(root.path, 'other level', 'keep.adofai'))..createSync(recursive: true);
      await index().writeAsString(
        jsonEncode([
          {'levelId': 7, 'song': 's', 'artist': 'a', 'fileId': 'f', 'folderName': '#7 s', 'installedAt': ''},
        ]),
      );
      final library = await LevelLibrary.open(root.path);
      Directory(p.join(root.path, '#7 s')).createSync();
      final manager = LevelManager(TufApiClient(client: MockClient((_) async => http.Response('{}', 404))), library);

      expect(await manager.uninstall(7), isTrue);
      expect(Directory(p.join(root.path, '#7 s')).existsSync(), isFalse);
      expect(keep.existsSync(), isTrue);
      expect(root.existsSync(), isTrue);
    });
  });

  group('받기', () {
    test('데이터가 오지 않고 멈춘 받기도 취소하면 바로 끝난다', () async {
      final dir = await Directory.systemTemp.createTemp('tufapp_review_dl_');
      addTearDown(() => dir.delete(recursive: true));
      final stalled = StreamController<List<int>>();
      addTearDown(stalled.close);
      final client = MockClient.streaming(
        (request, body) async => http.StreamedResponse(stalled.stream, 200, contentLength: 1000),
      );
      final downloader = LevelDownloader(TufApiClient(client: client));
      final cancel = CancelToken();

      final download = downloader.download(
        'https://api.tuforums.com/cdn/x',
        p.join(dir.path, 'x.zip'),
        cancelToken: cancel,
      );
      stalled.add([1, 2, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      cancel.cancel();

      await expectLater(download.timeout(const Duration(seconds: 2)), throwsA(isA<OperationCancelledException>()));
      expect(File(p.join(dir.path, 'x.zip.part')).existsSync(), isFalse, reason: '받다 만 파일은 지운다');
    });
  });

  group('레벨 검색', () {
    late http.Response Function(Uri uri) answer;
    late AppController app;

    http.Response json(Object body) =>
        http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    Object page(List<int> ids, {bool hasMore = true}) => {
      'results': [
        for (final id in ids) {'id': id, 'song': 'Song $id', 'artist': 'A'},
      ],
      'total': 100,
      'hasMore': hasMore,
    };

    setUp(() {
      app = AppController(api: TufApiClient(client: MockClient((request) async => answer(request.url))));
      app.levels.catalog = DifficultyCatalog(
        (jsonDecode(File('test/fixtures/difficulties.json').readAsStringSync()) as List)
            .cast<Map<String, dynamic>>()
            .map(Difficulty.fromJson),
      );
    });
    tearDown(() => app.dispose());

    test('실패하면 이전 결과 대신 오류를 남기고, 다시 검색하면 지워진다', () async {
      answer = (_) => json(page([1, 2]));
      await app.levels.search();
      expect(app.levels.levels, hasLength(2));

      answer = (_) => http.Response('<html>${'x' * 5000}</html>', 502);
      await app.levels.search();
      expect(app.levels.levels, isEmpty);
      expect(app.levels.error, startsWith('502'));
      expect(app.levels.error, isNot(contains('html')), reason: '응답 본문을 그대로 보여주지 않는다');
      expect(app.levels.isSearching, isFalse);

      // An answer in an unexpected format is an error too, not an endless spinner.
      answer = (_) => json({'results': 'nope'});
      await app.levels.search();
      expect(app.levels.isSearching, isFalse);

      answer = (_) => json(page([3]));
      await app.levels.search();
      expect(app.levels.error, isNull);
      expect(app.levels.levels.single.id, 3);
    });

    test('다음 묶음에 겹쳐 온 레벨은 한 번만 넣는다', () async {
      answer = (_) => json(page([1, 2]));
      await app.levels.search();
      answer = (_) => json(page([2, 3]));
      await app.levels.loadMore();
      expect(app.levels.levels.map((level) => level.id), [1, 2, 3]);
    });

    test('팩: 새로운 것이 없는 묶음이 오면 더 요청하지 않는다', () async {
      var requests = 0;
      answer = (_) {
        requests++;
        return json({
          'packs': [
            {'id': 'a', 'name': 'A'},
          ],
          'total': 5,
        });
      };
      await app.packs.search();
      expect(app.packs.hasMore, isTrue);
      await app.packs.loadMore();
      await app.packs.loadMore();
      expect(app.packs.packs, hasLength(1));
      expect(requests, 2);
    });

    test('팩 내용을 못 읽으면 다음에 다시 받는다', () async {
      answer = (_) => json([1, 2]);
      expect(await app.packs.detailFor('a'), isNull);
      answer = (_) => json({'id': 'a', 'name': 'A', 'items': <Object>[]});
      expect(await app.packs.detailFor('a'), isNotNull);
    });
  });

  test('팩은 한 번에 세 개씩 받고, 멈추면 더 시작하지 않는다', () async {
    final root = await Directory.systemTemp.createTemp('tufapp_review_pack_');
    addTearDown(() => root.delete(recursive: true));
    final app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
    addTearDown(app.dispose);
    final manager = _SlowManager(app.api, await LevelLibrary.open(root.path));
    app.installs.manager = manager;

    final items = [for (var id = 1; id <= 6; id++) (level: Level(id: id, song: '$id', artist: ''), folder: 'pack')];
    final all = app.packs.startDownload('pack', 'pack', items);
    Future<void> flush() => Future<void>.delayed(Duration.zero);
    await flush();
    expect(manager.started, [1, 2, 3]);
    expect(app.packs.download!.runningIds, {1, 2, 3});

    manager.ends[2]!.complete();
    await flush();
    expect(manager.started, [1, 2, 3, 4]);
    expect(app.packs.download!.done, 1);

    app.packs.cancelDownload();
    await all;
    expect(manager.started, [1, 2, 3, 4]);
    expect(app.packs.download, isNull);
  });

  test('이미 개별 다운로드 중인 레벨이 팩에 들어 있어도 실패로 세지 않고 완료를 기다린다', () async {
    final root = await Directory.systemTemp.createTemp('tufapp_review_pack_overlap_');
    addTearDown(() => root.delete(recursive: true));
    final app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
    addTearDown(app.dispose);
    final manager = _SlowManager(app.api, await LevelLibrary.open(root.path));
    app.installs.manager = manager;

    const first = Level(id: 1, song: '1', artist: '');
    const second = Level(id: 2, song: '2', artist: '');
    final single = app.installs.install(first);
    await Future<void>.delayed(Duration.zero);

    final packRun = app.packs.startDownload('pack', 'Pack', [
      (level: first, folder: 'Pack'),
      (level: second, folder: 'Pack'),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(app.packs.download!.failed, 0);

    manager.ends[1]!.complete();
    manager.ends[2]!.complete();
    expect(await single, isTrue);
    await packRun;
    expect(app.status, isNot(contains('실패')));
  });

  group('라이브러리', () {
    late Directory root;
    setUp(() async => root = await Directory.systemTemp.createTemp('tufapp_review_race_'));
    tearDown(() async => root.delete(recursive: true));

    test('폴더를 연달아 열면 늦게 끝난 앞의 목록이 나중 폴더를 덮지 않는다', () async {
      final app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
      addTearDown(app.dispose);
      for (var i = 0; i < 80; i++) {
        Directory(p.join(root.path, 'big', 'inner$i', 'deep')).createSync(recursive: true);
      }
      Directory(p.join(root.path, 'small', 'only')).createSync(recursive: true);
      await app.library.open(root.path);

      final first = app.library.openPath('big');
      final second = app.library.openPath('small');
      await first;
      expect(app.library.entries.map((entry) => entry.name), ['only'], reason: '먼저 연 쪽도 최신 목록까지 기다린다');
      await second;
      expect(app.library.currentPath, 'small');
      expect(app.library.entries.map((entry) => entry.name), ['only']);
    });

    test('설정을 연달아 저장해도 마지막 값이 온전한 파일로 남는다', () async {
      AppSettings.directoryForTesting = root.path;
      addTearDown(() => AppSettings.directoryForTesting = null);
      final settings = AppSettings(libraryPath: 'x');
      final saves = <Future<void>>[];
      for (final zoom in [1.1, 1.2, 1.3]) {
        settings.zoom = zoom;
        saves.add(settings.save());
      }
      await Future.wait(saves);
      expect((await AppSettings.load()).zoom, 1.3);
      expect(root.listSync().map((file) => p.basename(file.path)), ['settings.json']);
    });
  });

  test('그림 캐시 파일 이름은 주소가 길어도 짧고, 주소마다 다르다', () {
    final long = 'https://example.com/${'a' * 1000}';
    final name = ImageCacheStore.fileNameFor(long);
    expect(name.length, lessThan(48));
    expect(ImageCacheStore.fileNameFor('${long}b'), isNot(name));
    expect(ImageCacheStore.fileNameFor(long), name, reason: '같은 주소는 같은 파일');
  });

  test('TufApiClient는 일시적 5xx 오류를 재시도하고 404는 바로 실패한다', () async {
    final previousAgent = TufApiClient.userAgent;
    addTearDown(() => TufApiClient.userAgent = previousAgent);
    TufApiClient.setAppVersion('1.0.2');

    var attempts = 0;
    String? seenAgent;
    final api = TufApiClient(
      retryDelay: Duration.zero,
      client: MockClient((request) async {
        attempts++;
        seenAgent = request.headers['User-Agent'];
        if (request.url.path.endsWith('/tags') && attempts < 2) {
          return http.Response('busy', 503);
        }
        if (request.url.path.endsWith('/tags')) return http.Response('[]', 200);
        return http.Response('missing', 404);
      }),
    );
    addTearDown(api.close);

    expect(await api.getTags(), isEmpty);
    expect(attempts, 2);
    expect(seenAgent, 'TUFApp/1.0.2');

    attempts = 0;
    await expectLater(api.getCurationTypes(), throwsA(isA<TufApiException>()));
    expect(attempts, 1, reason: '404는 재시도하지 않는다');
  });
}

/// Returns two items per batch, failing once if [failNext].
class _FlakyList extends PagedList<int> {
  _FlakyList() : super(TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));

  bool failNext = false;
  int calls = 0;

  @override
  Future<({List<int> items, int total, bool hasMore})> fetch(int offset) async {
    calls++;
    if (failNext) {
      failNext = false;
      throw const TufApiException('서버 오류');
    }
    return (items: [offset, offset + 1], total: 10, hasMore: offset + 2 < 10);
  }

  @override
  Object keyOf(int item) => item;
}

/// Downloads end when the test says so.
class _SlowManager extends LevelManager {
  _SlowManager(super.api, super.library);

  final started = <int>[];
  final ends = <int, Completer<void>>{};

  @override
  Future<InstalledLevel> install(
    Level level, {
    void Function(InstallProgress progress)? onProgress,
    CancelToken? cancelToken,
    String? parentFolder,
  }) async {
    started.add(level.id);
    final end = ends[level.id] = Completer<void>();
    await Future.any([end.future, cancelToken!.whenCancelled]);
    cancelToken.throwIfCancelled();
    return InstalledLevel(
      levelId: level.id,
      song: level.song,
      artist: level.artist,
      fileId: '',
      folderName: 'level${level.id}',
      sizeBytes: 1,
      installedAt: DateTime(2026),
    );
  }
}
