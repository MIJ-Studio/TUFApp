import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/difficulty_frame_art.dart';
import 'package:tufapp/core/difficulty_frames.dart';
import 'package:tufapp/core/image_cache_store.dart';
import 'package:tufapp/core/models/badges.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/profile/badges_page.dart';
import 'package:tufapp/ui/pages/profile/difficulty_grid.dart';
import 'package:tufapp/ui/widgets/hover_tip.dart';
import 'package:tufapp/ui/widgets/slide_overflow.dart';

void main() {
  String fixture(String name) => File('test/fixtures/$name.json').readAsStringSync();
  final difficulties = [
    for (final row in jsonDecode(fixture('difficulties')) as List) Difficulty.fromJson(row as Map<String, dynamic>),
  ];

  Future<AppController> pumpBadges(WidgetTester tester, {double height = 1000}) async {
    await tester.binding.setSurfaceSize(Size(1280, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppController(
      api: TufApiClient(
        client: MockClient(
          (request) async => request.url.path == '/v3/badges/players/25'
              ? http.Response.bytes(utf8.encode(fixture('player_25_badges')), 200)
              : http.Response('{}', 404),
        ),
      ),
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const BadgesPage.player(id: 25, name: 'Player'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return app;
  }

  testWidgets('배지 화면: 묶음마다 카드로 보여 주고, 검색과 상태로 거른다', variant: TargetPlatformVariant.only(TargetPlatform.windows), (
    tester,
  ) async {
    await pumpBadges(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Player의 배지'), findsOneWidget);
    expect(find.text('89개 중 89개 표시'), findsOneWidget);
    expect(find.text('Explorers'), findsOneWidget, reason: '묶음 이름');
    expect(find.text('Galactic Explorer'), findsOneWidget);
    expect(find.text('티어 16'), findsOneWidget, reason: 'Universal Explorer 티어');

    // Cards fill the width (three per row at this size), each as tall as its content, the tallest first.
    Rect cardOf(String name) =>
        tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(BadgeCard)).first);
    const explorers = [
      'Planetary Explorer',
      'Galactic Explorer',
      'Universal Explorer',
      'Galactic Quantum Explorer',
      'Universal Quantum Explorer',
    ];
    final cards = [for (final name in explorers) cardOf(name)];
    expect(cards.first.width, greaterThan(340));
    expect(cards.map((card) => card.height).toSet().length, greaterThan(1), reason: '옆 카드에 맞춰 늘리지 않는다');
    final tallestFirst = [...cards]
      ..sort((a, b) {
        final byHeight = b.height.compareTo(a.height);
        return byHeight != 0 ? byHeight : cards.indexOf(a).compareTo(cards.indexOf(b));
      });
    final shown = [...cards]..sort((a, b) => a.top != b.top ? a.top.compareTo(b.top) : a.left.compareTo(b.left));
    expect(shown, tallestFirst, reason: '긴 카드부터, 높이가 같으면 원래 순서');
    expect(shown[2].top, shown[0].top, reason: '한 줄에 세 장');
    expect(shown[3].top, shown[0].bottom + 12, reason: '다음 줄은 가장 긴 카드 바로 아래');

    // A badge without progress ends right below its text, with the same 12 px as around the other sides.
    final description = tester.getRect(find.text('Rate 9 different charts in one week.'));
    expect(cardOf('Community Rater').bottom - description.bottom, 12);

    final search = find.byWidgetPredicate((widget) => widget is TextField && widget.decoration?.hintText == '배지 이름');
    await tester.enterText(search, 'WF U1');
    await tester.pump();
    Finder card(String name) => find.descendant(of: find.byType(BadgeCard), matching: find.text(name));
    expect(card('WF U1'), findsOneWidget);
    expect(card('WF U12'), findsOneWidget, reason: '이름에 검색어가 들어 있으면 보인다');
    expect(find.text('Explorers'), findsNothing, reason: '맞는 배지가 없는 묶음은 숨긴다');

    await tester.enterText(search, 'zzz');
    await tester.pump();
    expect(find.text('이 필터에 맞는 배지가 없습니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('배지를 얻게 한 클리어는 곡 이름과 정확도로 보인다', variant: TargetPlatformVariant.only(TargetPlatform.windows), (
    tester,
  ) async {
    await pumpBadges(tester, height: 3000);
    final card = find.ancestor(of: find.text('So Close!'), matching: find.byType(BadgeCard));
    expect(find.descendant(of: card, matching: find.textContaining('GHOST VS GHOUL')), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.byType(InkWell)),
      findsNWidgets(4),
      reason: '클리어마다 한 줄',
    );
    expect(
      find.descendant(of: card, matching: find.byType(SlideOverflow)),
      findsNWidgets(4),
      reason: '긴 곡 제목은 말줄임 대신 가로 스크롤로 보인다',
    );
    final satisfying = find.ancestor(of: find.text('Satisfying'), matching: find.byType(BadgeCard));
    expect(tester.getTopLeft(card).dx, lessThan(tester.getTopLeft(satisfying).dx), reason: '긴 카드가 먼저');
  });

  testWidgets('배지 필터: 넓으면 검색창과 한 줄, 좁으면 아래로', variant: TargetPlatformVariant.only(TargetPlatform.windows), (
    tester,
  ) async {
    await pumpBadges(tester);
    final search = find.byType(SearchBar);
    final earned = find.text('획득').first;
    expect(tester.getCenter(earned).dy, moreOrLessEquals(tester.getCenter(search).dy, epsilon: 1));

    await tester.binding.setSurfaceSize(const Size(700, 1000));
    await tester.pump();
    expect(tester.getTopLeft(earned).dy, greaterThan(tester.getBottomLeft(search).dy));
    expect(tester.takeException(), isNull);
  });

  test('배지 진행 글: 다음 목표, 단위, 열린 끝', () {
    ProfileBadge badge({double? credit, BadgeBar? bar, double? next, String? unit, int tier = 1, bool earned = true}) =>
        ProfileBadge(
          id: 1,
          slug: 'x',
          name: 'x',
          earned: earned,
          tier: tier,
          credit: credit,
          bar: bar,
          nextRequirement: next,
          unit: unit,
        );
    expect(
      BadgeCard.creditText(badge(credit: 254, bar: const BadgeBar(from: 250, to: 270, value: 254), next: 270)),
      '254 / 270',
    );
    expect(
      BadgeCard.creditText(badge(credit: 3, bar: const BadgeBar(from: 1, to: 100001, value: 3), next: 100001)),
      '3',
      reason: '끝이 없는 배지는 다음 목표를 적지 않는다',
    );
    expect(
      BadgeCard.creditText(
        badge(credit: 1262.8886, bar: const BadgeBar(from: 730, to: 100730, value: 1262.8886), unit: 'days'),
      ),
      '1262.89 일',
    );
    expect(BadgeCard.barFraction(badge(credit: 254, bar: const BadgeBar(from: 250, to: 270, value: 255))), 0.25);
    expect(BadgeCard.atMaxTier(badge(bar: const BadgeBar(from: 5, to: 5, value: 5))), isTrue);
  });

  testWidgets('클리어 표: 프레임은 아이콘 뒤에, 툴팁에 클리어 수와 WF/PP', (tester) async {
    final dir = Directory.systemTemp.createTempSync('tufapp_grid_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final previous = ImageCacheStore.instance;
    ImageCacheStore.instance = ImageCacheStore.forTesting(
      directory: dir,
      client: MockClient((_) async => http.Response('', 404)),
    );
    addTearDown(() => ImageCacheStore.instance = previous);

    int idOf(String name) => difficulties.firstWhere((d) => difficultyToken(d.name) == name).id;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DifficultyGrid(
              difficulties: difficulties,
              clears: {idOf('U1'): 5, idOf('G5'): 2},
              achievements: {idOf('U1'): const DifficultyAchievement(kind: FrameKind.wfpp, wf: 4, pp: 4)},
              frames: const {'u-wfpp': FrameArt(url: 'https://tuforums.com/assets/u-wfpp.x.png', scale: 2.2, y: 3)},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final frames = tester.widgetList<Image>(find.byType(Image)).where((image) {
      final provider = image.image;
      return provider is DiskCachedImage && provider.url.endsWith('u-wfpp.x.png');
    });
    expect(frames, hasLength(1), reason: 'WF+PP를 얻은 U1에만');
    expect(
      find.byWidgetPredicate((widget) => widget is HoverTip && widget.message == 'U1 · 5회 클리어\n4 PP | 4 WF'),
      findsOneWidget,
    );
    expect(find.byWidgetPredicate((widget) => widget is HoverTip && widget.message == 'G5 · 2회 클리어'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is HoverTip && widget.message.startsWith('Unranked')),
      findsNothing,
      reason: 'Unranked는 표에 없다',
    );
  });
}
