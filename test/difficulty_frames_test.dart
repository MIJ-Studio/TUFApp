import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tufapp/core/difficulty_frame_art.dart';
import 'package:tufapp/core/difficulty_frames.dart';
import 'package:tufapp/core/models/badges.dart';
import 'package:tufapp/core/models/difficulty.dart';

/// Difficulty frames on a player's clear grid, following the website (utils/profileIconSlots.js).
void main() {
  Object? fixture(String name) => jsonDecode(File('test/fixtures/$name.json').readAsStringSync());
  final difficulties = [
    for (final row in fixture('difficulties')! as List) Difficulty.fromJson(row as Map<String, dynamic>),
  ];
  // Real badges of player #25 (2026-12).
  final collection = BadgeCollection.fromJson(fixture('player_25_badges')! as Map<String, dynamic>);
  int idOf(String token) => difficulties.firstWhere((d) => difficultyToken(d.name) == token).id;

  ProfileBadge badge(String slug, {bool earned = true, double credit = 1}) =>
      ProfileBadge(id: slug.hashCode, slug: slug, name: slug, earned: earned, credit: credit);

  group('프레임 종류', () {
    test('얻은 WF/PP 배지로 난이도마다 프레임을 정하고, 둘 다면 WF+PP', () {
      final frames = difficultyAchievements(collection.badges, difficulties);
      final u1 = frames[idOf('U1')]!;
      expect((u1.kind, u1.wf, u1.pp), (FrameKind.wfpp, 4, 4));
      expect(frames[idOf('G5')]!.kind, FrameKind.wf);
      expect(frames[idOf('G1')]!.kind, FrameKind.pp);
      expect(frames[idOf('Censored')]!.kind, FrameKind.wfpp, reason: '특수 난이도도 이름으로 맞춘다');
      expect(frames.containsKey(idOf('GQ1')), isFalse, reason: 'GQ/UQ는 배지만으로는 프레임이 없다');
    });

    test('얻지 못한 배지와 난이도 이름이 아닌 배지는 세지 않는다', () {
      final frames = difficultyAchievements([
        badge('wf-u5', earned: false),
        badge('completionist'),
        badge('pp-u5', credit: 0),
      ], difficulties);
      expect(frames.keys, [idOf('U5')]);
      expect(frames[idOf('U5')]!.pp, 1, reason: '크레딧이 없으면 1로 센다');
    });

    test('GQ/UQ는 같은 기록이 WF와 PP일 때만, 지금 평가된 G/U 티어나 아직 평가 전인 Q 난이도에 PP 프레임', () {
      final frames = difficultyAchievements(
        const [],
        difficulties,
        worldsFirstAndPpByDifficulty: {idOf('G6'): 1, idOf('G7'): 2, idOf('UQ2'): 1, idOf('P20'): 3},
      );
      final gq1 = frames[idOf('GQ1')]!;
      expect((gq1.kind, gq1.pp), (FrameKind.pp, 3), reason: 'G6, G7은 GQ1 (G5~G8)');
      expect(frames[idOf('UQ2')]!.pp, 1);
      expect(frames.containsKey(idOf('P20')), isFalse, reason: 'P는 Q 티어가 없다');
    });

    test('프레임 그림의 계열', () {
      expect(difficultyFrameBand('P12'), 'P');
      expect(difficultyFrameBand('G20'), 'G');
      expect(difficultyFrameBand('UQ2 (U9~U12)'), 'U');
      expect(difficultyFrameBand('Censored'), 'P');
      expect(difficultyFrameBand('P0'), 'P');
      expect(difficultyFrameBand('Impossible'), 'U');
      expect(difficultyFrameBand('Qq'), 'U');
      expect(difficultyFrameBand('Unranked'), isNull);
    });
  });

  group('클리어 표의 횟수', () {
    test('GQ/UQ는 그 티어의 WF 수: 평가된 G/U와 아직 Q인 레벨을 함께 센다', () {
      final rollup = quantumWorldsFirsts({idOf('G5'): 1, idOf('G8'): 2, idOf('GQ1'): 1, idOf('U20'): 1}, difficulties);
      expect(rollup.countsByQuantumId[idOf('GQ1')], 4);
      expect(rollup.top['G'], (tier: 1, count: 4));
      expect(rollup.top['U'], (tier: 4, count: 1));

      final clears = difficultyGridClears(
        clears: {idOf('GQ1'): 9, idOf('G5'): 3},
        worldsFirstByDifficulty: {idOf('G5'): 1},
        difficulties: difficulties,
      );
      expect(clears[idOf('GQ1')], 1, reason: 'Q 칸은 클리어 수가 아니라 WF 수');
      expect(clears[idOf('G5')], 3);
    });

    test('Impossible과 Qq는 재평가를 거슬러 센 배지 쪽 기록으로, 얻은 배지 크레딧이 최소', () {
      final clears = difficultyGridClears(
        clears: const {},
        worldsFirstByDifficulty: const {},
        difficulties: difficulties,
        historicalClears: collection.historicalClears,
        badges: [badge('wf-impossible', credit: 3)],
      );
      expect(clears[idOf('Qq')], 2);
      expect(clears[idOf('Impossible')], 3);
    });
  });

  group('TUF 웹사이트에서 프레임 그림 찾기', () {
    // Shapes of the website's built files (names change with every release).
    const html = '<script type="module" crossorigin src="/assets/index.AbC123_x.js"></script>';
    const main = 'import("./assets/ProfileHeaderIconPanelPortal.Zz9-y.js")';
    const panel =
        'const V="/assets/p-wf.DoCV1bK4.png",ee="/assets/g-wf.CCFb-VnMS.png",oe="/assets/u-wfpp.Bk6n0PUK.png",'
        'ae={"p-wf":{source:V,options:{scale:2}},"g-wf":{source:ee,options:{scale:2.3,y:3.6}},'
        '"u-wfpp":{source:oe,options:{scale:2.2,x:-1,y:3}}};';

    test('페이지 → 주 스크립트 → 난이도 표 스크립트 → 그림과 크기', () {
      final site = Uri.parse('https://tuforums.com/');
      expect(DifficultyFrameArt.mainScriptOf(html), '/assets/index.AbC123_x.js');
      expect(DifficultyFrameArt.panelScriptOf(main), 'assets/ProfileHeaderIconPanelPortal.Zz9-y.js');
      final frames = DifficultyFrameArt.framesOf(panel, site);
      expect(frames.keys, ['p-wf', 'g-wf', 'u-wfpp']);
      expect(frames['g-wf']!.url, 'https://tuforums.com/assets/g-wf.CCFb-VnMS.png');
      expect((frames['g-wf']!.scale, frames['g-wf']!.x, frames['g-wf']!.y), (2.3, 0, 3.6));
      expect((frames['u-wfpp']!.x, frames['u-wfpp']!.y), (-1, 3));
      expect(frames['p-wf']!.scale, 2);
    });

    test('찾은 것은 디스크에 두고 다음에는 사이트를 다시 읽지 않는다. 사이트가 안 되면 프레임 없이', () async {
      final dir = Directory.systemTemp.createTempSync('tufapp_frames_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return switch (request.url.path) {
          '/' => http.Response(html, 200),
          '/assets/index.AbC123_x.js' => http.Response(main, 200),
          '/assets/ProfileHeaderIconPanelPortal.Zz9-y.js' => http.Response(panel, 200),
          _ => http.Response('', 404),
        };
      });

      final first = await DifficultyFrameArt.forTesting(client: client, directory: dir).frames();
      expect(first, hasLength(3));
      expect(requests, 3);

      final again = await DifficultyFrameArt.forTesting(client: client, directory: dir).frames();
      expect(again.keys, first.keys);
      expect(requests, 3, reason: '저장해 둔 것을 쓴다');

      final empty = Directory.systemTemp.createTempSync('tufapp_frames_offline_');
      addTearDown(() => empty.deleteSync(recursive: true));
      final offline = DifficultyFrameArt.forTesting(
        client: MockClient((_) async => http.Response('', 503)),
        directory: empty,
      );
      expect(await offline.frames(), isEmpty);
    });
  });
}
