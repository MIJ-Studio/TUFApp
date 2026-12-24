import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/app_update.dart';
import 'package:tufapp/core/l10n.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/about_page.dart';
import 'package:tufapp/ui/pages/licenses_page.dart';
import 'package:tufapp/ui/pages/settings_page.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/app_icon.dart';
import 'package:tufapp/ui/widgets/update_button.dart';

class _FakeUpdater extends Fake implements AppUpdater {
  AppRelease? newer;
  Object? failure;

  @override
  bool get isInstalled => true;

  @override
  Future<String?> currentVersion() async => '1.0.0';

  @override
  Future<AppRelease?> findNewer(String current) async => failure == null ? newer : throw failure!;
}

/// 설정 맨 위의 앱 정보와 거기서 열리는 페이지들.
void main() {
  late _FakeUpdater updater;
  late AppController app;

  Future<void> pump(WidgetTester tester, Widget page, {Size size = const Size(1280, 1300)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    updater = _FakeUpdater();
    app = AppController(
      api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))),
      updater: updater,
    );
    addTearDown(app.dispose);
    await app.updates.loadVersion();
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(theme: buildAppTheme(), home: page),
      ),
    );
    await tester.pump();
  }

  testWidgets('설정 맨 위의 카드에서 연다', (tester) async {
    await pump(tester, const SettingsPage());
    final card = find.byType(AboutTile);
    expect(find.descendant(of: card, matching: find.byType(AppIcon)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('버전 1.0.0')), findsOneWidget);
    expect(tester.getTopLeft(card).dy, lessThan(tester.getTopLeft(find.text('일반')).dy));
    final text = find.descendant(of: card, matching: find.byType(Text));
    final middle = (tester.getTopLeft(text.first).dy + tester.getBottomLeft(text.last).dy) / 2;
    expect(middle, closeTo(tester.getCenter(card).dy, 2), reason: '글자는 카드의 가운데');

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('MIJ-Studio/TUFApp'), findsOneWidget);
    expect(find.text('GNU General Public License v3.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('업데이트 확인: 실패, 최신, 새 버전', (tester) async {
    await pump(tester, const AboutPage());
    final errors = <String>[];
    app.errors.listen(errors.add);
    final button = find.text('업데이트 확인');

    updater.failure = const TufApiException('끊김');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(errors, ['업데이트를 확인하지 못했습니다: 끊김']);
    expect(find.text('최신 버전'), findsNothing);

    updater.failure = null;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('최신 버전'), findsOneWidget);

    updater.newer = const AppRelease(version: '1.1.0', page: 'https://github.com/x');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('새 버전 1.1.0'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '업데이트'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
  });

  testWidgets('시스템 정보를 버전과 함께 복사한다', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pump(tester, const AboutPage());
    await tester.tap(find.text('복사'));
    await tester.pump();
    expect(copied, startsWith('TUFApp 1.0.0\n'));
    expect(copied, isNot(contains('"')));
    expect(find.text('복사했습니다'), findsOneWidget);
  });

  testWidgets('라이선스: 이름순 목록과 본문, 앱의 것은 따로', (tester) async {
    LicenseRegistry.reset();
    LicenseRegistry.addLicense(
      () => Stream.fromIterable(const [
        LicenseEntryWithLineBreaks(['zeta', 'Alpha'], 'shared text'),
        LicenseEntryWithLineBreaks(['Alpha'], 'second text'),
        LicenseEntryWithLineBreaks(['tufapp'], 'app text'),
      ]),
    );
    addTearDown(LicenseRegistry.reset);

    await pump(tester, const AboutPage());
    await tester.tap(find.text('오픈소스 라이선스'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensesPage), findsOneWidget);
    expect(find.text('tufapp'), findsNothing);
    expect(tester.getTopLeft(find.text('Alpha')).dy, lessThan(tester.getTopLeft(find.text('zeta')).dy));

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text('shared text'), findsOneWidget);
    expect(find.text('second text'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(find.text('GNU General Public License v3.0'));
    await tester.pumpAndSettle();
    expect(find.text('app text'), findsOneWidget);
    expect(find.text('shared text'), findsNothing);
  });

  testWidgets('작은 창과 영어에서도 넘치지 않는다', (tester) async {
    appLanguage = AppLanguage.en;
    addTearDown(() => appLanguage = AppLanguage.ko);
    await pump(tester, const AboutPage(), size: const Size(700, 500));
    expect(find.text('About TUFApp'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.textContaining('7th Beat Games'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });
}
