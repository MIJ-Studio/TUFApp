import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/app_update.dart';
import 'package:tufapp/core/l10n.dart';
import 'package:tufapp/core/level_downloader.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/widgets/update_button.dart';

final _setup = utf8.encode('the setup program');

/// A release like GitHub's API describes it.
Map<String, Object?> _json({String tag = 'v1.2.0', String? digest, String? url, String notes = ''}) => {
  'tag_name': tag,
  'html_url': 'https://github.com/MIJ-Studio/TUFApp/releases/tag/$tag',
  'body': notes,
  'assets': [
    {'name': 'notes.txt', 'browser_download_url': 'https://github.com/x', 'digest': null, 'size': 1},
    {
      'name': 'TUFApp-Setup-1.2.0.exe',
      'browser_download_url':
          url ?? 'https://github.com/MIJ-Studio/TUFApp/releases/download/$tag/TUFApp-Setup-1.2.0.exe',
      'digest': digest ?? 'sha256:${sha256.convert(_setup)}',
      'size': _setup.length,
    },
  ],
};

/// Downloads and installs when the test says so.
class _FakeUpdater extends Fake implements AppUpdater {
  @override
  bool isInstalled = true;

  AppRelease? newer = AppRelease.fromJson(_json(notes: '- 새 기능'));

  @override
  Future<String?> currentVersion() async => '1.0.0';

  @override
  Future<AppRelease?> findNewer(String current) async => failure == null ? newer : throw failure!;

  TufApiException? failure;

  late void Function(DownloadProgress progress) report;
  var downloaded = Completer<File>();
  var installed = Completer<void>();
  int installs = 0;

  @override
  Future<File> download(
    AppInstaller installer, {
    void Function(DownloadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    report = onProgress!;
    final file = await Future.any([downloaded.future, cancelToken!.whenCancelled.then((_) => null)]);
    cancelToken.throwIfCancelled();
    return file!;
  }

  @override
  Future<void> install(File installer) {
    installs++;
    return installed.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('릴리스', () {
    test('버전, 바뀐 점, 설치 파일을 읽는다', () {
      final release = AppRelease.fromJson(
        _json(
          notes:
              "## What's Changed\r\n* **저장 공간** 페이지 ([#3](https://x.y/3))\r\n- `빠르게`\r\n\r\n\r\n\r\n"
              '**Full Changelog**: https://github.com/a/compare/1...2',
        ),
      )!;
      expect(release.version, '1.2.0');
      expect(release.notesIn(AppLanguage.ko), [
        (kind: NoteKind.heading, text: "What's Changed"),
        (kind: NoteKind.item, text: '저장 공간 페이지 (#3)'),
        (kind: NoteKind.item, text: '빠르게'),
      ]);
      expect(release.installer!.name, 'TUFApp-Setup-1.2.0.exe');
      expect(release.installer!.sha256, '${sha256.convert(_setup)}');
    });

    test('변경 내역은 앱 언어의 것만, 설치 방법 없이 보여준다', () {
      const korean = '고쳤습니다.\r\n\r\n- 빠르게\r\n\r\n**설치:** 아래 파일을 실행하세요.\r\n경고가 뜰 수 있습니다.\r\n';
      const english = 'Fixes.\r\n\r\n- Faster\r\n\r\n**Install:** run the file below.\r\n';
      List<String> notes(String markdown, AppLanguage language) => [
        for (final line in AppRelease(version: '1.0.1', page: '', notes: markdown).notesIn(language)) line.text,
      ];

      const both = '$korean\r\n---\r\n\r\n$english\r\n---\r\n\r\nNot approved by the TUF Dev Team.';
      expect(notes(both, AppLanguage.ko), ['고쳤습니다.', '빠르게']);
      expect(notes(both, AppLanguage.en), ['Fixes.', 'Faster']);
      expect(notes(english, AppLanguage.ko), ['Fixes.', 'Faster'], reason: '그 언어의 것이 없으면 있는 것을 보여준다');
      expect(notes('', AppLanguage.ko), isEmpty);
    });

    test('버전은 숫자로 비교한다', () {
      bool newer(String a, String b) => AppRelease(version: a, page: '').isNewerThan(b);
      expect(newer('1.0.10', '1.0.9'), isTrue);
      expect(newer('2.0.0', '1.9.9'), isTrue);
      expect(newer('1.0.0', '1.0.0'), isFalse);
      expect(newer('1.0.9', '1.1.0'), isFalse);
      expect(newer('1.1.0', '1.0.0-beta.1'), isTrue);
      expect(newer('1.1.0', 'unknown'), isFalse);
      expect(AppRelease.fromJson(_json(tag: 'nightly')), isNull);
    });

    test('확인할 수 없거나 이 저장소의 것이 아닌 설치 파일은 쓰지 않는다', () {
      expect(AppRelease.fromJson(_json(digest: 'md5:00'))!.installer, isNull);
      expect(AppRelease.fromJson(_json(url: 'https://example.com/TUFApp-Setup-1.2.0.exe'))!.installer, isNull);
      expect(
        AppRelease.fromJson(_json(url: 'https://github.com/other/TUFApp/releases/download/v1/a.exe'))!.installer,
        isNull,
      );
    });
  });

  group('받기', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('tufapp_update_test_'));
    tearDown(() {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    });

    AppUpdater updater(List<int> file, {int status = 200}) => AppUpdater(
      TufApiClient(
        client: MockClient((request) async {
          if (request.url.host == 'api.github.com') {
            expect(request.url.path, '/repos/MIJ-Studio/TUFApp/releases/latest');
            return http.Response.bytes(utf8.encode(jsonEncode(_json())), status);
          }
          return http.Response.bytes(file, 200);
        }),
      ),
      folder: folder,
    );

    test('새 버전만 알려 주고, 지난번 설치 파일은 지운다', () async {
      final old = File(p.join(folder.path, 'TUFApp-Setup-1.0.0.exe'))..writeAsStringSync('old');
      expect((await updater(_setup).findNewer('1.0.0'))!.version, '1.2.0');
      expect(old.existsSync(), isFalse);
      expect(await updater(_setup).findNewer('1.2.0'), isNull);
    });

    test('아직 릴리스가 없으면 새 버전도 없고, 서버 오류는 오류로 끝난다', () async {
      expect(await updater(_setup, status: 404).findNewer('1.0.0'), isNull);
      expect(updater(_setup, status: 500).findNewer('1.0.0'), throwsA(isA<TufApiException>()));
    });

    test('올린 그대로 왔을 때만 파일을 넘기고, 이미 검증된 파일은 다시 받지 않는다', () async {
      final installer = AppRelease.fromJson(_json())!.installer!;
      var downloads = 0;
      final counting = AppUpdater(
        TufApiClient(
          client: MockClient((_) async {
            downloads++;
            return http.Response.bytes(_setup, 200);
          }),
        ),
        folder: folder,
      );
      final file = await counting.download(installer);
      expect(file.readAsBytesSync(), _setup);
      expect(downloads, 1);

      // Reuses the already-verified installer on retry without hitting the network again.
      final reused = await counting.download(installer);
      expect(reused.path, file.path);
      expect(downloads, 1);

      file.deleteSync();
      await expectLater(
        updater(utf8.encode('something else...')).download(installer),
        throwsA(isA<TufApiException>().having((e) => e.message, 'message', '받은 파일이 손상되었습니다.')),
      );
      expect(folder.listSync(), isEmpty);
    });

    test('ETag 304 응답이면 캐시한 릴리스를 그대로 쓴다', () async {
      var calls = 0;
      final etagUpdater = AppUpdater(
        TufApiClient(
          client: MockClient((request) async {
            calls++;
            expect(request.headers['accept'], 'application/vnd.github+json');
            if (calls == 1) {
              return http.Response.bytes(utf8.encode(jsonEncode(_json())), 200, headers: {'etag': '"r1"'});
            }
            expect(request.headers['if-none-match'], '"r1"');
            return http.Response('', 304);
          }),
        ),
        folder: folder,
      );
      expect((await etagUpdater.findNewer('1.0.0'))!.version, '1.2.0');
      expect((await etagUpdater.findNewer('1.0.0'))!.version, '1.2.0');
      expect(calls, 2);
    });

    test('실행할 수 없는 설치 파일은 이유만 알려 준다', () async {
      final file = File(p.join(folder.path, 'setup.exe'))..writeAsStringSync('nonsense');
      await expectLater(
        updater(_setup).install(file),
        throwsA(isA<TufApiException>().having((e) => e.message, 'message', isNot(contains('.cc')))),
      );
    }, testOn: 'windows');
  });

  group('업데이트', () {
    late _FakeUpdater updater;
    late ValueNotifier<bool> busy;
    late UpdateController updates;
    late List<UpdatePhase> phases;

    setUp(() async {
      updater = _FakeUpdater();
      busy = ValueNotifier(false);
      updates = UpdateController(updater, isBusy: () => busy.value, work: busy);
      phases = [];
      updates.addListener(() {
        if ((phases.lastOrNull ?? UpdatePhase.none) != updates.phase) phases.add(updates.phase);
      });
      await updates.check();
    });
    tearDown(() => updates.dispose());

    Future<void> flush() => Future<void>.delayed(Duration.zero);

    test('누르기 전에는 받지 않고, 받은 다음 설치한다', () async {
      expect(phases, [UpdatePhase.available]);
      unawaited(updates.install());
      await flush();
      updater.report(const DownloadProgress(30, 100));
      expect(updates.progress, 0.3);
      // Falls back to installer.bytes when HTTP Content-Length is absent.
      updater.report(DownloadProgress(_setup.length ~/ 2, null));
      expect(updates.progress, closeTo(0.5, 0.05));
      updater.downloaded.complete(File('setup.exe'));
      await flush();
      expect(phases, [UpdatePhase.available, UpdatePhase.downloading, UpdatePhase.installing]);
      expect(updates.progress, isNull);
      expect(updater.installs, 1);
    });

    test('다른 작업이 끝날 때까지 기다렸다가 설치한다', () async {
      busy.value = true;
      unawaited(updates.install());
      updater.downloaded.complete(File('setup.exe'));
      await flush();
      expect(updates.phase, UpdatePhase.waiting);
      expect(updater.installs, 0);

      busy.value = false;
      await flush();
      expect(updates.phase, UpdatePhase.installing);
      expect(updater.installs, 1);
    });

    test('받는 중이나 기다리는 중에 취소하면 설치하지 않는다', () async {
      unawaited(updates.install());
      await flush();
      updates.cancel();
      await flush();
      expect(updates.phase, UpdatePhase.available);

      busy.value = true;
      unawaited(updates.install());
      updater.downloaded.complete(File('setup.exe'));
      await flush();
      expect(updates.phase, UpdatePhase.waiting);
      updates.cancel();
      busy.value = false;
      await flush();
      expect(updates.phase, UpdatePhase.available);
      expect(updater.installs, 0);
    });

    test('설치가 앱을 닫지 못하고 끝나면 이유를 알려 주고, 다시 할 수 있다', () async {
      updater.downloaded.complete(File('setup.exe'));
      updater.installed.complete();
      await updates.install();
      expect(updates.phase, UpdatePhase.failed);
      expect(updates.error, '설치가 취소되었거나 시작되지 않았습니다.');

      updater.downloaded = Completer()..completeError(const TufApiException('끊김'));
      await updates.install();
      expect(updates.error, '끊김');
    });

    test('확인에 실패하면 조용히 넘어간다', () async {
      final quiet = UpdateController(
        AppUpdater(TufApiClient(client: MockClient((_) async => http.Response('', 500)))),
        isBusy: () => false,
        work: busy,
      );
      addTearDown(quiet.dispose);
      await quiet.check();
      expect(quiet.phase, UpdatePhase.none);
      expect(quiet.isUpToDate, isFalse);
    });

    test('확인 결과: 최신, 실패, 다시 확인', () async {
      final checked = UpdateController(updater, isBusy: () => false, work: busy);
      addTearDown(checked.dispose);
      updater.newer = null;
      final running = checked.check();
      expect(checked.isChecking, isTrue);
      await running;
      expect((checked.isChecking, checked.isUpToDate, checked.checkError), (false, true, null));
      expect(checked.currentVersion, '1.0.0');

      updater.failure = const TufApiException('끊김');
      await checked.check();
      expect((checked.isChecking, checked.isUpToDate, checked.checkError), (false, false, '끊김'));

      updater
        ..failure = null
        ..newer = AppRelease.fromJson(_json());
      await checked.check();
      expect((checked.phase, checked.isUpToDate, checked.checkError), (UpdatePhase.available, false, null));
    });
  });

  group('화면', () {
    late _FakeUpdater updater;
    late AppController app;

    Future<void> show(WidgetTester tester) async {
      updater = _FakeUpdater();
      app = AppController(
        api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))),
        updater: updater,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: const MaterialApp(home: Scaffold(body: UpdateButton())),
        ),
      );
    }

    testWidgets('새 버전이 있을 때만 버튼이 나오고, 받는 동안 진행률을 보여준다', (tester) async {
      await show(tester);
      expect(find.byType(FilledButton), findsNothing);
      await app.updates.check();
      await tester.pumpAndSettle();

      await tester.tap(find.text('앱 업데이트'));
      await tester.pumpAndSettle();
      expect(find.text('TUFApp 1.2.0'), findsOneWidget);
      expect(find.textContaining('지금 쓰는 버전: 1.0.0'), findsOneWidget);
      expect(find.text('새 기능'), findsOneWidget);
      expect(find.text('업데이트하면 앱이 다시 시작됩니다.'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '업데이트'));
      await tester.pump();
      updater.report(const DownloadProgress(42, 100));
      await tester.pump();
      expect(find.text('42%'), findsOneWidget);
      // Right edge stays flush with AnimatedSize during the width shrink animation instead of centering.
      expect(
        tester.getRect(find.byType(FilledButton).first).right,
        closeTo(tester.getRect(find.byType(AnimatedSize)).right, 0.5),
      );
      expect(app.workProgress, 0.42);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.42);
      expect(find.text('42%  ·  7 B / 17 B'), findsOneWidget);
      expect(find.text('다운로드 페이지'), findsNothing);

      await tester.tap(find.text('숨기기'));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateDialog), findsNothing);
      expect(app.updates.phase, UpdatePhase.downloading, reason: '창을 닫아도 계속 받는다');
      await tester.tap(find.text('42%'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('취소'));
      await tester.pump();
      await tester.pump();
      expect(find.widgetWithText(FilledButton, '업데이트'), findsOneWidget);
    });

    testWidgets('설치 파일로 설치한 앱이 아니면 다운로드 페이지만 알려 준다', (tester) async {
      await show(tester);
      updater.isInstalled = false;
      await app.updates.check();
      await tester.pumpAndSettle();
      await tester.tap(find.text('앱 업데이트'));
      await tester.pumpAndSettle();
      expect(find.textContaining('다시 시작됩니다'), findsNothing);
      expect(find.widgetWithText(FilledButton, '업데이트'), findsNothing);
      expect(find.widgetWithText(FilledButton, '다운로드 페이지'), findsOneWidget);
    });
  });
}
