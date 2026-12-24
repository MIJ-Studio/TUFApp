import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/l10n.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/models/facet.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/pages/profile/creator_profile_page.dart';
import 'package:tufapp/ui/pages/profile/difficulty_grid.dart';
import 'package:tufapp/ui/pages/profile/player_profile_page.dart';
import 'package:tufapp/ui/pages/profile/profile_header.dart';
import 'package:tufapp/ui/pages/profile/profile_modules.dart';
import 'package:tufapp/ui/pages/profile/profile_surface_view.dart';
import 'package:tufapp/ui/widgets/page_layout.dart';
import 'package:tufapp/ui/widgets/stellar_icon.dart';

/// Renders player and creator pages against a fake server returning real responses (2026-10).
void main() {
  String fixture(String name) => File('test/fixtures/$name.json').readAsStringSync();

  /// Response for each requested path; anything else is 404.
  final routes = <String, String Function()>{
    '/v3/players/25/profile': () => fixture('player_25_profile'),
    '/v3/players/25/passes': () => fixture('player_25_passes'),
    '/v3/players/25/rank-history': () => fixture('player_25_rank_history'),
    '/v3/creators/180/profile': () => fixture('creator_180_profile'),
    '/v2/database/levels': () => jsonEncode({'results': [], 'total': 0, 'hasMore': false}),
  };

  Future<AppController> pump(WidgetTester tester, Widget page, {Size size = const Size(1280, 900)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add(request.url.path);
      final body = routes[request.url.path];
      return body == null
          ? http.Response('{}', 404)
          : http.Response.bytes(utf8.encode(body()), 200, headers: {'content-type': 'application/json'});
    });
    final app = AppController(api: TufApiClient(client: client));
    addTearDown(app.dispose);
    app.levels.catalog = DifficultyCatalog(
      (jsonDecode(fixture('difficulties')) as List).cast<Map<String, dynamic>>().map(Difficulty.fromJson),
    );
    app.levels.curationCatalog = FacetCatalog(
      (jsonDecode(fixture('curation_types')) as List).cast<Map<String, dynamic>>().map(FacetItem.fromJson).toList(),
    );

    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(theme: ThemeData.dark(), home: page),
      ),
    );
    // Fake responses arrive immediately, but wait for images and animations to finish.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return app;
  }

  /// The page only builds what is visible, so drag down until [finder] shows up.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    final page = find.byType(Scrollable).first;
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await tester.drag(page, const Offset(0, -250));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(finder, findsWidgets);
  }

  testWidgets('플레이어 페이지: 머리글과 사이트 기본 순서의 모듈', (tester) async {
    await tester.runAsync(() async {});
    await pump(tester, const PlayerProfilePage(playerId: 25));

    final error = tester.takeException();
    if (error is FlutterError) debugPrint(error.toStringDeep());
    expect(error, isNull, reason: "넘치거나 깨지지 않는다");
    expect(find.text('Jipper'), findsWidgets);
    expect(find.textContaining('@jipper1214'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget, reason: '순위 (금색)');
    expect(find.textContaining('ID 25'), findsOneWidget);
    expect(find.textContaining('팔로워 171명'), findsOneWidget);
    expect(find.text('460,778.52'), findsWidgets, reason: '랭크 점수');

    // Modules: the bio is empty, so it is left out.
    for (final title in ['토너먼트', '점수 상세', '난이도별 클리어', '순위 변화', '점수']) {
      await scrollTo(tester, find.text(title));
    }
    expect(find.text('내 소개'), findsNothing);

    // The pass list is appended at the bottom. Contributions to the ranked score show as green chips.
    await scrollTo(tester, find.text('326개 클리어'));
    await scrollTo(tester, find.text('QuomodocunquizE 『CROWN』'));
    expect(find.text('+67,016.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('좁은 창에서도 넘치지 않는다', (tester) async {
    await pump(tester, const PlayerProfilePage(playerId: 25), size: const Size(900, 800));
    expect(tester.takeException(), isNull);
  });

  testWidgets('전체 통계는 카드 안에서 펼쳐지고 접힌다', (tester) async {
    for (final size in const [Size(1280, 900), Size(900, 800)]) {
      await pump(tester, const PlayerProfilePage(playerId: 25), size: size);
      expect(find.text('빠름/느림 쏠림'), findsNothing);
      final before = tester.getSize(find.byType(ProfileHeader)).height;

      await tester.tap(find.text('전체 통계'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(Dialog), findsNothing);
      for (final title in ['클리어 수', '판정', '기록', '활동']) {
        expect(find.descendant(of: find.byType(ProfileHeader), matching: find.text(title)), findsOneWidget);
      }
      expect(tester.getSize(find.byType(ProfileHeader)).height, greaterThan(before + 300));

      await tester.tap(find.text('전체 통계'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('빠름/느림 쏠림'), findsNothing);
      expect(tester.getSize(find.byType(ProfileHeader)).height, before);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('구독자는 이름 옆 아이콘과 직접 꾸민 배경이 보인다', (tester) async {
    await pump(tester, const PlayerProfilePage(playerId: 25));
    expect(find.byType(StellarIcon), findsNothing);
    expect(find.byType(ProfileSurfaceView), findsNothing);
    await tester.pumpWidget(const SizedBox());

    final original = routes['/v3/players/25/profile']!;
    addTearDown(() => routes['/v3/players/25/profile'] = original);
    final profile = jsonDecode(original()) as Map<String, dynamic>;
    (profile['user'] as Map)['tufStellarSubscriptionExpiresAt'] = '2999-01-01T00:00:00.000Z';
    profile['tufStellarIconVariant'] = '3';
    profile['profileHeaderSurfaceStyle'] = {
      'version': 3,
      'stack': [
        {
          'id': 'a',
          'kind': 'gradient',
          'type': 'linear',
          'angleDeg': 135,
          'stops': [
            {'color': '#291148', 'offsetPercent': 0},
            {'color': '#971993', 'offsetPercent': 100},
          ],
        },
      ],
    };
    routes['/v3/players/25/profile'] = () => jsonEncode(profile);

    await pump(tester, const PlayerProfilePage(playerId: 25));
    expect(tester.takeException(), isNull);
    expect(tester.widget<StellarIcon>(find.byType(StellarIcon)).variant, 3);
    // The artwork fills the whole card, also when it is unfolded.
    await tester.tap(find.text('전체 통계'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(find.byType(ProfileSurfaceView)), tester.getSize(find.byType(ProfileHeader)));
  });

  testWidgets('랭크 점수 반영 선은 위아래 카드의 가운데에 있다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Align(
          alignment: Alignment.topCenter,
          child: PageRows.row(
            const Column(mainAxisSize: MainAxisSize.min, children: [SizedBox(height: 96), RankedCutoffNote(score: 10)]),
          ),
        ),
      ),
    );
    final line = tester.getCenter(find.byType(Divider).first).dy;
    const next = 96 + RankedCutoffNote.height + PageRows.gap;
    expect(line - 96, next - line);
  });

  testWidgets('낮은 창에서는 깬 난이도 창이 잘리지 않고 스크롤된다', (tester) async {
    await pump(tester, const PlayerProfilePage(playerId: 25), size: const Size(1280, 560));
    await tester.tap(find.byIcon(Icons.grid_view_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    final grid = find.byType(DifficultyGrid);
    final list = tester.state<ScrollableState>(find.ancestor(of: grid, matching: find.byType(Scrollable)).first);
    final whole = list.position.maxScrollExtent;
    expect(whole, greaterThan(0));
    final center = tester.getCenter(find.byType(AlertDialog));
    tester.binding.handlePointerEvent(PointerScrollEvent(position: center, scrollDelta: const Offset(0, 1000)));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(list.position.pixels, inExclusiveRange(0, whole), reason: '한 번에 뛰지 않는다');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(list.position.pixels, whole);
  });

  testWidgets('제작자 페이지: 인증 상태, 큐레이션 아이콘, 레벨 모듈', (tester) async {
    await pump(tester, const CreatorProfilePage(creatorId: 180));

    expect(tester.takeException(), isNull);
    expect(find.text('Jipper'), findsWidgets);
    expect(find.text('대기 중'), findsOneWidget, reason: '인증 상태');
    expect(find.textContaining('ID 180'), findsOneWidget);
    expect(find.text('모든 레벨'), findsOneWidget);
    await scrollTo(tester, find.text('난이도별 레벨'));
    await scrollTo(tester, find.text('레벨'));
    expect(find.text('#1'), findsNothing, reason: '제작자에게는 순위 칸이 없다');
  });

  testWidgets('없는 플레이어는 다시 시도할 수 있다', (tester) async {
    await pump(tester, const PlayerProfilePage(playerId: 999999));
    expect(find.text('페이지를 열지 못했어요'), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);
  });
  group('영어', () {
    setUp(() => appLanguage = AppLanguage.en);
    tearDown(() => appLanguage = AppLanguage.ko);

    for (final width in [900.0, 1280.0]) {
      testWidgets('플레이어 페이지가 영어로 보이고 넘치지 않는다 (폭 $width)', (tester) async {
        await pump(tester, const PlayerProfilePage(playerId: 25), size: Size(width, 900));
        expect(tester.takeException(), isNull);
        expect(find.textContaining('171 followers'), findsOneWidget);
        for (final title in ['Tournaments', 'Score breakdown', 'Clears by difficulty', 'Rank over time', 'Scores']) {
          await scrollTo(tester, find.text(title));
          expect(tester.takeException(), isNull, reason: title);
        }
        await scrollTo(tester, find.text('326 passes'));
        expect(tester.takeException(), isNull);
      });

      testWidgets('제작자 페이지가 영어로 보이고 넘치지 않는다 (폭 $width)', (tester) async {
        await pump(tester, const CreatorProfilePage(creatorId: 180), size: Size(width, 900));
        expect(tester.takeException(), isNull);
        expect(find.text('Pending'), findsOneWidget);
        await scrollTo(tester, find.text('Levels by difficulty'));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
