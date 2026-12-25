import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/app/storage_controller.dart';
import 'package:tufapp/core/disk.dart';
import 'package:tufapp/core/image_cache_store.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/library_storage.dart';
import 'package:tufapp/core/web_view_cache.dart';
import 'package:tufapp/ui/pages/storage_page.dart';

InstalledLevel _level(int id, String folder, {String? song, int day = 1}) => InstalledLevel(
  levelId: id,
  song: song ?? 'Song $id',
  artist: 'Artist',
  fileId: 'f$id',
  folderName: folder,
  installedAt: DateTime(2026, 1, day),
);

void main() {
  late Directory dir;
  late Directory root;

  File write(String path, int bytes) => File(p.join(dir.path, path))
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(bytes, 1));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tufapp_storage_');
    root = Directory(p.join(dir.path, 'library'))..createSync();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('Disk', () {
    test('한글 이름과 260자가 넘는 경로도 크기를 잰다', () {
      write('library/한글 폴더/노래.ogg', 300);
      var deep = root.path;
      while (deep.length < 300) {
        deep = p.join(deep, 'a' * 50);
      }
      final file = File('${Platform.isWindows ? r'\\?\' : ''}${p.join(deep, 'x.png')}');
      file
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(50, 1));

      expect(Disk.sizeOf(root.path), 350);
      expect(Disk.list(root.path).map((entry) => entry.isFolder), everyElement(isTrue));
    });

    test('없는 폴더는 비어 있는 것으로 본다', () {
      expect(Disk.list(p.join(dir.path, 'nope')), isEmpty);
      expect(Disk.sizeOf(p.join(dir.path, 'nope')), 0);
    });

    test('드라이브의 크기와 남은 공간을 안다', () {
      final drive = Disk.driveOf(root.path)!;
      expect(drive.free, greaterThan(0));
      expect(drive.size, greaterThan(drive.free));
    }, testOn: 'windows');

    test('다른 폴더로 가는 링크는 세지 않는다', () async {
      write('elsewhere/big.bin', 5000);
      write('library/a.txt', 10);
      final link = await Process.run('cmd', [
        '/c',
        'mklink',
        '/J',
        p.join(root.path, 'link'),
        p.join(dir.path, 'elsewhere'),
      ]);
      expect(link.exitCode, 0, reason: '${link.stderr}');
      expect(Disk.sizeOf(root.path), 10);
      Directory(p.join(root.path, 'link')).deleteSync();
    }, testOn: 'windows');
  });

  group('LibraryStorage', () {
    test('레벨마다 하위 폴더까지 더하고, 종류별 합계를 낸다', () {
      write('library/A/main.adofai', 10);
      write('library/A/song.ogg', 100);
      write('library/A/images/bg.PNG', 1000);
      write('library/Pack/B/main.adofai', 20);
      write('library/Pack/B/bga.mp4', 2000);
      write('library/Mine/level.adofai', 30);
      write('library/${LevelLibrary.indexFileName}', 5);
      // The index may differ from the disk in case.
      final storage = LibraryStorage.scan(root.path, [_level(1, 'a'), _level(2, r'Pack\B')]);

      expect(
        {for (final level in storage.levels) level.entry.relativePath: level.bytes},
        {'A': 1110, 'Pack/B': 2020, 'Mine': 30},
      );
      expect(storage.kinds, {
        FileKind.image: 1000,
        FileKind.video: 2000,
        FileKind.audio: 100,
        FileKind.chart: 60,
        FileKind.other: 5,
      });
      expect(storage.total, 3165);
      expect(storage.leftovers, 0);
    });

    test('드라이브에서 레벨 폴더와 여유 공간을 뺀 나머지가 외부다', () {
      LibraryStorage storage(({int size, int free})? drive) =>
          LibraryStorage(levels: const [], kinds: const {FileKind.image: 30}, leftovers: 0, drive: drive);
      expect(storage((size: 100, free: 20)).outside, 50);
      expect(storage((size: 100, free: 90)).outside, 0, reason: '압축된 드라이브에서는 파일 크기의 합이 더 클 수 있다');
      expect(storage(null).outside, isNull);
    });

    test('임시 폴더는 레벨이 아니라 남은 파일로 센다', () {
      write('library/${LevelLibrary.tempFolderName}/1-2/main.adofai', 40);
      write('library/${LevelLibrary.tempFolderName}/1-2.zip', 60);
      write('library/.backup/old/main.adofai', 7);
      final storage = LibraryStorage.scan(root.path, const []);
      expect(storage.levels, isEmpty);
      expect(storage.leftovers, 100);
      expect(storage.total, 107);
    });

    test('다른 레벨을 품은 폴더는 지우면 같이 지워지므로 목록에 넣지 않는다', () {
      write('library/Mine/level.adofai', 30);
      write('library/Mine/Inner/main.adofai', 10);
      final storage = LibraryStorage.scan(root.path, [_level(1, 'Mine/Inner')]);
      expect(storage.levels.map((level) => level.entry.relativePath), ['Mine/Inner']);
      expect(storage.total, 40);
    });
  });

  group('WebViewCache', () {
    test('캐시만 지우고 로그인 정보는 남긴다', () async {
      write('profile/Default/Cache/Cache_Data/f_1', 100);
      write('profile/Default/Code Cache/js/x', 50);
      write('profile/GrShaderCache/y', 7);
      final cookies = write('profile/Default/Network/Cookies', 9);
      final cache = WebViewCache(profilePath: p.join(dir.path, 'profile'));

      expect(await cache.size(), 157);
      expect(await cache.clear(), isTrue);
      expect(await cache.size(), 0);
      expect(cookies.existsSync(), isTrue);
    });

    test('사용 중이면 건드리지 않는다', () async {
      final used = write('profile/Default/Cache/Cache_Data/f_1', 100);
      write('profile/Default/Cache/Cache_Data/f_2', 100);
      final open = used.openSync();
      final cache = WebViewCache(profilePath: p.join(dir.path, 'profile'));
      expect(await cache.clear(), isFalse);
      expect(await cache.size(), 200);
      open.closeSync();
      expect(await cache.clear(), isTrue);
      expect(await cache.size(), 0);
    }, testOn: 'windows');
  });

  Future<(AppController, StorageController)> open() async {
    write('library/Big/main.adofai', 10);
    write('library/Big/bga.mp4', 5000);
    write('library/Old/main.adofai', 100);
    write('library/Mine/main.adofai', 1000);
    write('images/icon', 64);
    write('profile/Default/Cache/x', 32);
    final app = AppController();
    await app.library.open(root.path);
    await app.library.library!.set(_level(1, 'Big', song: 'Zeta', day: 9));
    await app.library.library!.set(_level(2, 'Old', song: 'Alpha', day: 2));
    final storage = StorageController(
      app.library,
      images: ImageCacheStore.forTesting(directory: Directory(p.join(dir.path, 'images'))),
      webView: WebViewCache(profilePath: p.join(dir.path, 'profile')),
    );
    return (app, storage);
  }

  group('StorageController', () {
    test('크기·오래된·이름 순으로 정렬한다', () async {
      final (app, storage) = await open();
      addTearDown(app.dispose);
      await storage.refresh();
      List<String> order(StorageSort sort) {
        storage.setSort(sort);
        return [for (final level in storage.levels) StorageController.titleOf(level)];
      }

      expect(order(StorageSort.size), ['Zeta', 'Mine', 'Alpha']);
      expect(order(StorageSort.oldest), ['Alpha', 'Zeta', 'Mine']);
      expect(order(StorageSort.name), ['Alpha', 'Mine', 'Zeta']);
      expect(storage.caches[StorageCache.images], 64);
      expect(storage.caches[StorageCache.webView], 32);
      expect(storage.canClear(StorageCache.leftovers), isFalse);
    });

    test('Shift로 범위를 고르고, 지우면 디스크와 목록에서 함께 사라진다', () async {
      final (app, storage) = await open();
      addTearDown(app.dispose);
      await storage.refresh();
      storage
        ..toggle(storage.levels[0])
        ..toggle(storage.levels[1], range: true);
      expect(storage.selectedBytes, 6010);

      await storage.delete(storage.selected);
      expect(storage.levels.map(StorageController.titleOf), ['Alpha']);
      expect(storage.selection, isEmpty);
      expect(app.library.installed.map((level) => level.levelId), [2]);
      expect(Directory(p.join(root.path, 'Big')).existsSync(), isFalse);
      expect(Directory(p.join(root.path, 'Mine')).existsSync(), isFalse);
      expect(File(p.join(root.path, 'Old', 'main.adofai')).existsSync(), isTrue);
    });

    test('캐시와 임시 파일을 비운다', () async {
      final (app, storage) = await open();
      addTearDown(app.dispose);
      write('library/${LevelLibrary.tempFolderName}/3-1.zip', 11);
      await storage.refresh();
      for (final cache in StorageCache.values) {
        expect(storage.canClear(cache), isTrue, reason: '$cache');
        await storage.clear(cache);
        expect(storage.caches[cache], 0, reason: '$cache');
      }
      expect(storage.webViewInUse, isFalse);
      expect(storage.levels, hasLength(3));
    });

    test('선택을 해제하면 Shift 범위 기준점도 함께 지운다', () async {
      final (app, storage) = await open();
      addTearDown(app.dispose);
      await storage.refresh();

      storage
        ..toggle(storage.levels[0])
        ..clearSelection()
        ..toggle(storage.levels[2], range: true);

      expect(storage.selection, {storage.levels[2].entry.relativePath});
    });
  });

  testWidgets('레벨을 골라 확인한 뒤에만 지운다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (app, storage) = (await tester.runAsync(open))!;
    addTearDown(app.dispose);
    Future<void> settle() async {
      // Every file operation needs a turn of the real clock.
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(home: StoragePage(controller: storage)),
      ),
    );
    await settle();
    expect(find.text('Zeta'), findsOneWidget);
    if (Platform.isWindows) {
      for (final part in ['영상', '외부', '여유 공간']) {
        expect(find.text(part), findsOneWidget);
      }
    }

    await tester.tap(find.text('Zeta'));
    await settle();
    expect(find.textContaining('1개 선택됨'), findsOneWidget);

    await tester.tap(find.text('삭제'));
    await settle();
    await tester.tap(find.text('취소'));
    await settle();
    expect(Directory(p.join(root.path, 'Big')).existsSync(), isTrue);

    await tester.tap(find.text('삭제'));
    await settle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle();
    expect(Directory(p.join(root.path, 'Big')).existsSync(), isFalse);
    expect(find.text('Zeta'), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
