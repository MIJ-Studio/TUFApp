import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/l10n.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/main.dart';
import 'package:tufapp/ui/pages/settings_page.dart';
import 'package:tufapp/ui/widgets/setup_dialog.dart';

/// First-run setup dialog: shown only when settings.json is absent, lets the user pick
/// language, library folder, folder template and metadata filling without creating the default folder first.
void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tufapp_setup_test_');
    AppSettings.directoryForTesting = dir.path;
    appLanguage = AppLanguage.ko;
  });
  tearDown(() {
    appLanguage = AppLanguage.ko;
    AppSettings.directoryForTesting = null;
    dir.deleteSync(recursive: true);
  });

  AppController newApp() => AppController(
    api: TufApiClient(
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/difficulties')) {
          return http.Response.bytes(File('test/fixtures/difficulties.json').readAsBytesSync(), 200);
        }
        return http.Response('{"results": [], "total": 0, "hasMore": false}', 200);
      }),
    ),
  );

  test('첫 실행에는 기본 폴더를 미리 만들지 않고, 기존 settings.json이 있으면 초기 설정을 건너뛴다', () async {
    final defaultPath = p.join(dir.path, 'default_levels');
    final customPath = p.join(dir.path, 'custom_levels');
    final loaded = await AppSettings.load();
    expect(loaded.isFirstRun, isTrue);

    final first = newApp();
    addTearDown(first.dispose);
    await first.initialize(settings: AppSettings(libraryPath: defaultPath, isFirstRun: true));
    expect(first.needsSetup, isTrue);
    expect(Directory(defaultPath).existsSync(), isFalse, reason: '확정 전에는 기본 폴더를 만들지 않는다');

    final ok = await first.completeSetup(
      libraryPath: customPath,
      language: AppLanguage.en,
      levelFolderTemplate: '{artist} - {song} [{id}]',
      fillChartMetadata: true,
    );
    expect(ok, isTrue);
    expect(first.needsSetup, isFalse);
    expect(Directory(defaultPath).existsSync(), isFalse);
    expect(Directory(customPath).existsSync(), isTrue);

    final savedJson = jsonDecode(File(p.join(dir.path, 'settings.json')).readAsStringSync()) as Map;
    expect(savedJson['libraryPath'], customPath);
    expect(savedJson['language'], 'en');
    expect(savedJson['levelFolderTemplate'], '{artist} - {song} [{id}]');
    expect(savedJson['fillChartMetadata'], isTrue);

    // Next launch sees settings.json and skips setup.
    final secondSettings = await AppSettings.load();
    expect(secondSettings.isFirstRun, isFalse);
    final second = newApp();
    addTearDown(second.dispose);
    await second.initialize(settings: secondSettings);
    expect(second.needsSetup, isFalse);
    expect(second.library.rootPath, customPath);
  });

  Future<void> waitUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('초기 설정 창에서 언어(첫 항목)를 바꾸면 즉시 반영되고, 선택한 경로와 옵션으로 시작한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final defaultPath = p.join(dir.path, 'unused_default');
    final pickedPath = p.join(dir.path, 'my_levels');
    final app = newApp();
    addTearDown(app.dispose);
    app.library.settings = AppSettings(libraryPath: defaultPath, isFirstRun: true);
    app.needsSetup = true;

    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => SetupDialog(pickDirectory: (_) async => pickedPath),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Fits without overflow at the smallest window size too.
    await tester.binding.setSurfaceSize(const Size(944, 501));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pump();

    // Language is the first item, above library folder.
    expect(
      tester.getTopLeft(find.text('언어')).dy,
      lessThan(tester.getTopLeft(find.text('라이브러리 폴더')).dy),
    );

    // Pick custom folder.
    await tester.tap(find.text('변경').first);
    await tester.pumpAndSettle();
    expect(find.text(pickedPath), findsOneWidget);

    // Edit folder name template.
    await tester.tap(find.text('변경').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(SettingsPage.folderTemplateKey), '{song} ({id})');
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.folderNameExample('multi_arm (1)')), findsOneWidget);

    // Enable auto-fill chart metadata.
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    // Confirm setup.
    await tester.tap(find.text('시작하기'));
    await waitUntil(tester, () => find.byType(SetupDialog).evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(find.byType(SetupDialog), findsNothing);
    expect(app.needsSetup, isFalse);
    expect(app.library.rootPath, pickedPath);
    expect(app.levelFolderTemplate, '{song} ({id})');
    expect(app.fillChartMetadata, isTrue);
    expect(Directory(defaultPath).existsSync(), isFalse);
    expect(Directory(pickedPath).existsSync(), isTrue);
  });

  testWidgets('AppShell은 첫 실행 시 초기 설정 창을 자동으로 띄우고 언어 전환이 즉시 반영된다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final customPath = p.join(dir.path, 'levels');
    final app = newApp();
    addTearDown(app.dispose);
    app.library.settings = AppSettings(libraryPath: customPath, isFirstRun: true);
    app.needsSetup = true;

    await tester.pumpWidget(TufApp(controller: app));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SetupDialog), findsOneWidget);
    expect(find.text('TUFApp 초기 설정'), findsOneWidget);

    // Switch language to English live inside the dialog.
    await app.setLanguage(AppLanguage.en);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Welcome to TUFApp'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);

    // Complete setup and dialog closes.
    await tester.tap(find.text('Get started'));
    await waitUntil(tester, () => find.byType(SetupDialog).evaluate().isEmpty);
    expect(app.needsSetup, isFalse, reason: 'status=${app.status}, root=${app.library.rootPath}');
    expect(find.byType(SetupDialog), findsNothing);
  });
}
