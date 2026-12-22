import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/image_cache_store.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/pass.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/core/web_adofai.dart';
import 'package:tufapp/ui/pages/level_viewer_page.dart';
import 'package:tufapp/ui/pages/pass_viewer_page.dart';
import 'package:tufapp/ui/widgets/level_card.dart';
import 'package:tufapp/ui/widgets/pass_row.dart';

/// Web ADOFAI: replays of auto-submitted passes and the level viewer.
void main() {
  const runId = '5c477bb6-7cb2-4ca8-8107-cf77814529cc';
  final levelJson = {
    'id': 500,
    'song': 'He He He',
    'artist': 'cardboard box',
    'diffId': 1,
    'dlLink': 'https://example.com/level.zip',
    'bpm': 253,
    'tilecount': 700,
    'levelLengthInMs': 110000,
  };
  // As in lists, which leave out the replay id.
  final passJson = {
    'id': 63633,
    'levelId': 500,
    'playerId': 7,
    'accuracy': 0.99,
    'submissionSource': 'auto_submission',
    'player': {'name': 'someone'},
  };

  Future<void> show(WidgetTester tester, Widget page, {Map<String, Object?>? detail}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppController(
      api: TufApiClient(
        client: MockClient(
          (request) async => detail != null && request.url.path.endsWith('/passes/63633')
              ? http.Response(jsonEncode(detail), 200)
              : http.Response('{}', 500),
        ),
      ),
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(theme: ThemeData.dark(), home: page),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  test('리플레이 주소는 올바른 기록 번호로만 만든다', () {
    expect(
      WebAdofai.replayUrl(runId: runId, passId: 63633, levelId: 500),
      'https://web-adofai.impl1113.dev/replay/embed?runId=$runId&passId=63633&levelId=500',
    );
    expect(WebAdofai.replayUrl(runId: null, passId: 1, levelId: 1), isNull);
    expect(WebAdofai.replayUrl(runId: '$runId&x=1', passId: 1, levelId: 1), isNull);
  });

  test('레벨 목록으로 나가는 주소만 닫기로 본다', () {
    expect(WebAdofai.isLevelList('https://web-adofai.impl1113.dev/levels'), isTrue);
    expect(WebAdofai.isLevelList(WebAdofai.levelUrl(500, embed: true)), isFalse);
    expect(WebAdofai.isLevelList('https://example.com/levels'), isFalse);
    expect(WebAdofai.isLevelList('about:blank'), isFalse);
  });

  testWidgets('자동 제출 기록은 상세 정보에서 리플레이를 찾아 재생 버튼을 보여준다', (tester) async {
    final page = PassViewerPage(level: Level.fromJson(levelJson), pass: LevelPass.fromJson(passJson));
    await show(tester, page, detail: {...passJson, 'autoSubmissionRunId': runId});
    expect(find.text('리플레이 재생'), findsOneWidget);
  });

  testWidgets('리플레이를 찾지 못하면 없다고 알려준다', (tester) async {
    await show(tester, PassViewerPage(level: Level.fromJson(levelJson), pass: LevelPass.fromJson(passJson)));
    expect(find.text('리플레이 재생'), findsNothing);
    expect(find.text('리플레이가 없어요'), findsOneWidget);
  });

  testWidgets('올라온 파일이 있는 레벨만 WebADOFAI로 열 수 있다', (tester) async {
    await show(tester, LevelViewerPage(level: Level.fromJson(levelJson)));
    expect(find.text('WebADOFAI로 열기'), findsOneWidget);
    await show(tester, LevelViewerPage(key: UniqueKey(), level: Level.fromJson({...levelJson, 'dlLink': null})));
    expect(find.text('WebADOFAI로 열기'), findsNothing);
  });

  testWidgets('소개 글 안의 레벨 카드는 시간, 타일, BPM을 뺀다', (tester) async {
    final level = Level.fromJson(levelJson);
    await show(tester, Scaffold(body: LevelCard(level: level, compact: false)));
    expect(find.text('253 BPM'), findsOneWidget);
    await show(tester, Scaffold(body: LevelCard(level: level, compact: false, embedded: true)));
    expect(find.text('253 BPM'), findsNothing);
    expect(find.text('He He He'), findsWidgets);
  });

  testWidgets('영상이 없는 기록은 레벨 썸네일을 배경으로 쓴다', (tester) async {
    LevelPass pass(int id, {String? video}) => LevelPass.fromJson({...passJson, 'id': id, 'videoLink': ?video});
    Level level(int id, {String? video}) => Level.fromJson({...levelJson, 'id': id, 'videoLink': ?video});
    final lookups = <String>[];
    final app = AppController(
      api: TufApiClient(
        client: MockClient((request) async {
          if (!request.url.path.endsWith('/levels')) return http.Response('{}', 404);
          lookups.add(request.url.queryParameters['query']!);
          final results = [
            {'id': 2, 'videoLink': 'https://youtu.be/bbbbbbbbbbb'},
            {'id': 3, 'videoLink': 'https://youtu.be/ccccccccccc'},
          ];
          return http.Response(jsonEncode({'results': results}), 200);
        }),
      ),
    );
    addTearDown(app.dispose);
    Widget row(LevelPass pass, Level level, {bool hidden = false}) => PassRow(
      pass: pass,
      level: level,
      videoBackdrop: !hidden,
      leading: const SizedBox.shrink(),
      title: const Text(''),
      onTap: () {},
    );
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                row(pass(1, video: 'https://youtu.be/ppppppppppp'), level(9, video: 'https://youtu.be/aaaaaaaaaaa')),
                row(pass(2), level(1, video: 'https://youtu.be/aaaaaaaaaaa')),
                // A player's pass list doesn't say the level's video.
                row(pass(3), level(2)),
                row(pass(4), level(3)),
                row(pass(5), level(4), hidden: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(lookups, ['id:2 | id:3'], reason: '모르는 레벨은 한 번에 찾는다');
    final pictures = [
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        if (image.image case final DiskCachedImage picture) picture.url,
    ];
    expect(pictures, [
      for (final id in ['ppppppppppp', 'aaaaaaaaaaa', 'bbbbbbbbbbb', 'ccccccccccc'])
        'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    ]);
  });
}
