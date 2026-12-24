import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/core/image_cache_store.dart';
import 'package:tufapp/core/models/profile.dart';
import 'package:tufapp/core/models/profile_surface.dart';
import 'package:tufapp/ui/pages/profile/profile_header.dart';
import 'package:tufapp/ui/pages/profile/profile_surface_view.dart';

/// Card backgrounds designed by supporters. The expected places and colors were compared with Edge drawing the
/// website's CSS for the same styles.
void main() {
  Map<String, dynamic> gradient(Map<String, dynamic> more) => {
    'id': 'g',
    'kind': 'gradient',
    'type': 'linear',
    'angleDeg': 90,
    'stops': [
      {'color': '#ff0000', 'offsetPercent': 0},
      {'color': '#0000ff', 'offsetPercent': 100},
    ],
    ...more,
  };
  Map<String, dynamic> axis(String side, num value, [String unit = 'percent']) => {
    'side': side,
    'value': value,
    'unit': unit,
  };
  final picture = {
    'repeat': 'no-repeat',
    'sizeDimensionsLinked': true,
    'sizeDimensions': {
      'width': {'value': 356, 'unit': 'pixel'},
      'height': {'value': 356, 'unit': 'pixel'},
    },
    'position': {'x': axis('left', -39, 'pixel'), 'y': axis('bottom', 54)},
    'layerPad': {
      'top': {'value': 20, 'unit': 'percent'},
      'bottom': {'value': -60, 'unit': 'percent'},
    },
  };
  Map<String, dynamic> profile(List<Map<String, dynamic>> stack, {Map<String, dynamic> images = const {}}) => {
    'profileHeaderSurfaceStyle': {'version': 3, 'stack': stack, 'images': images},
    'profileHeaderSurfaceImageAssets': {
      for (final id in images.keys) id: {'assetId': 'a', 'url': 'https://example.test/$id.png'},
    },
  };

  test('겹 순서와 설정을 읽고, 안 보이는 겹은 뺀다', () {
    final surface = ProfileSurface.fromJson(
      profile(
        [
          gradient({'blendMode': 'multiply', 'opacity': 0.4}),
          gradient({'visible': false}),
          gradient({'opacity': 0}),
          {'id': 'girl', 'kind': 'image', 'opacity': 1, 'visible': true},
          {'id': 'lost', 'kind': 'image'},
        ],
        images: {'girl': picture},
      ),
      stellar: true,
    )!;

    expect(surface.layers, hasLength(2));
    final below = surface.layers[0] as SurfaceGradient, above = surface.layers[1] as SurfaceImage;
    expect((below.opacity, below.blend, below.angle), (0.4, 'multiply', 90));
    expect(below.stops.last, (color: 0xff0000ff, offset: 1.0));
    expect(above.url, 'https://example.test/girl.png');
    expect(above.height, isNull, reason: '비율 유지');
  });

  test('구독이 끝났거나 설정이 없으면 기본 카드', () {
    expect(ProfileSurface.fromJson(profile([gradient({})]), stellar: false), isNull);
    expect(ProfileSurface.fromJson(profile([]), stellar: true), isNull);
    expect(ProfileSurface.fromJson(const {}, stellar: true), isNull);
    expect(ProfileSurface.fromJson({'profileHeaderSurfaceStyle': 'x'}, stellar: true), isNull);
  });

  test('색 표기', () {
    expect(parseCssColor('#f80'), 0xffff8800);
    expect(parseCssColor('#11223344'), 0x44112233);
    expect(parseCssColor('rgba(255, 0, 0, 0.5)'), 0x80ff0000);
    expect(parseCssColor('hsl(120, 100%, 50%)'), 0xff00ff00);
    expect(parseCssColor('hsl(240, 100%, 25%)'), 0xff000080);
    expect(parseCssColor('url(x)'), isNull);
    expect(parseCssColor(null), isNull);
  });

  test('아이콘은 구독 중에만, 고른 모양대로', () {
    final soon = {'tufStellarSubscriptionExpiresAt': '2999-01-01T00:00:00.000Z'};
    expect(stellarIconOf({'tufStellarIconVariant': '2'}, soon), 2);
    expect(stellarIconOf({'tufStellarIconVariant': null}, soon), 1);
    expect(
      stellarIconOf(
        {'tufStellarIconVariant': '2'},
        {'tufStellarSubscriptionExpiresAt': '2020-01-01T00:00:00.000Z', 'permissionFlags': 6917529027641082000},
      ),
      isNull,
    );
    expect(stellarIconOf({'tufStellarIconVariant': '2'}, null), isNull);
  });

  group('그림 위치', () {
    const card = Size(1000, 500), natural = Size(200, 100);
    Rect tileOf(SurfaceImage layer) => surfacePictureRects(layer, card, natural)!.tile;
    const px = SurfaceLength.new;
    SurfaceLength pct(double value) => SurfaceLength(value, percent: true);

    test('크기와 가장자리', () {
      expect(tileOf(SurfaceImage(url: '', width: pct(50))), const Rect.fromLTWH(250, 125, 500, 250));
      expect(
        tileOf(
          SurfaceImage(
            url: '',
            width: const SurfaceLength(400),
            x: SurfacePosition(SurfaceSide.end, px(-40)),
            y: SurfacePosition(SurfaceSide.end, pct(50)),
          ),
        ),
        const Rect.fromLTWH(640, 150, 400, 200),
      );
    });

    test('안쪽 여백은 카드 밖까지 늘릴 수 있다', () {
      final rects = surfacePictureRects(
        SurfaceImage(
          url: '',
          width: const SurfaceLength(200),
          x: const SurfacePosition(SurfaceSide.start),
          y: const SurfacePosition(SurfaceSide.end),
          inset: (left: px(0), top: pct(20), right: px(0), bottom: pct(-60)),
        ),
        card,
        natural,
      )!;
      expect(rects.box, const Rect.fromLTRB(0, 100, 1000, 800));
      expect(rects.tile, const Rect.fromLTWH(0, 700, 200, 100));
    });

    test('브라우저가 거부하는 조합은 왼쪽 위', () {
      final layer = SurfaceImage(
        url: '',
        width: const SurfaceLength(200),
        x: SurfacePosition(SurfaceSide.center, pct(10)),
        y: SurfacePosition(SurfaceSide.end, pct(20)),
      );
      expect(tileOf(layer).topLeft, Offset.zero);
    });

    test('보일 게 없으면 그리지 않는다', () {
      expect(surfacePictureRects(const SurfaceImage(url: '', width: SurfaceLength(0)), card, natural), isNull);
      expect(
        surfacePictureRects(
          SurfaceImage(
            url: '',
            width: const SurfaceLength(10),
            inset: (left: pct(60), top: px(0), right: pct(60), bottom: px(0)),
          ),
          card,
          natural,
        ),
        isNull,
      );
    });
  });

  test('통계 묶음을 순서대로, 가장 긴 열이 짧게 나눈다', () {
    expect(splitEvenly([9, 10, 11, 6, 10, 7, 6], 3), [(start: 0, end: 2), (start: 2, end: 4), (start: 4, end: 7)]);
    expect(splitEvenly([3, 4], 3), [(start: 0, end: 1), (start: 1, end: 2)]);
    expect(splitEvenly([3, 4], 1), [(start: 0, end: 2)]);
    expect(splitEvenly([], 3), isEmpty);
  });

  /// Draws a surface at 100×50 and returns the color at a point.
  Future<Color Function(int x, int y)> draw(WidgetTester tester, Map<String, dynamic> json) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 100,
            height: 50,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: ProfileSurfaceView(surface: ProfileSurface.fromJson(json, stellar: true)!),
            ),
          ),
        ),
      ),
    );
    // Shown once every picture arrived or failed, which takes longer on a busy computer.
    bool shown() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity == 1;
    for (var i = 0; i < 500 && !shown(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(shown(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    final data = (await tester.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      return image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    }))!;
    return (x, y) {
      final at = (y * 100 + x) * 4;
      return Color.fromARGB(data.getUint8(at + 3), data.getUint8(at), data.getUint8(at + 1), data.getUint8(at + 2));
    };
  }

  testWidgets('그라데이션 방향과 섞기', (tester) async {
    final right = await draw(tester, profile([gradient({})]));
    expect(right(1, 25).r, greaterThan(0.95));
    expect(right(98, 25).b, greaterThan(0.95));

    // 0 degrees points up: the first color is at the bottom.
    final up = await draw(
      tester,
      profile([
        gradient({'angleDeg': 0}),
      ]),
    );
    expect(up(50, 48).r, greaterThan(0.95));
    expect(up(50, 1).b, greaterThan(0.95));

    final white = [
      {'color': '#ffffff', 'offsetPercent': 0},
      {'color': '#ffffff', 'offsetPercent': 100},
    ];
    final difference = await draw(
      tester,
      profile([
        gradient({'stops': white}),
        gradient({'blendMode': 'difference'}),
      ]),
    );
    expect(difference(1, 25).r, lessThan(0.05));
    expect(difference(1, 25).g, greaterThan(0.95));
  });

  testWidgets('그림이 다 오면 나타나고, 못 받은 그림은 빠진다', (tester) async {
    final directory = Directory.systemTemp.createTempSync('tufapp_surface');
    final before = ImageCacheStore.instance;
    addTearDown(() {
      ImageCacheStore.instance = before;
      directory.deleteSync(recursive: true);
    });
    final green = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff00ff00), BlendMode.src);
      final image = await recorder.endRecording().toImage(4, 4);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }))!;
    ImageCacheStore.instance = ImageCacheStore.forTesting(
      directory: directory,
      client: MockClient(
        (request) async =>
            request.url.path == '/good.png' ? http.Response.bytes(green, 200) : http.Response('missing', 404),
      ),
    );
    final half = {
      'repeat': 'no-repeat',
      'sizeDimensions': {
        'width': {'value': 50, 'unit': 'percent'},
        'height': {'value': 100, 'unit': 'percent'},
      },
      'position': {'x': axis('left', 0), 'y': axis('top', 0)},
    };
    final color = await draw(
      tester,
      profile(
        [
          gradient({}),
          {'id': 'good', 'kind': 'image'},
          {'id': 'bad', 'kind': 'image'},
        ],
        images: {'good': half, 'bad': half},
      ),
    );
    expect(color(10, 25).g, greaterThan(0.95), reason: '왼쪽 절반은 그림');
    expect(color(90, 25).b, greaterThan(0.85), reason: '오른쪽은 그라데이션 그대로');
  });
}
