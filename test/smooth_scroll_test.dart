import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/widgets/corner_button.dart';
import 'package:tufapp/ui/widgets/smooth_scroll.dart';

/// Wheel scrolling glides instead of jumping and continues smoothly across repeated ticks.
void main() {
  late SmoothScrollController controller;
  int? tapped;

  Future<void> pump(WidgetTester tester, {bool toTopButton = false, CornerAction? cornerAction}) async {
    controller = SmoothScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SmoothScrollbar(
          controller: controller,
          toTopButton: toTopButton,
          cornerAction: cornerAction,
          builder: (context, behavior) => ScrollConfiguration(
            behavior: behavior,
            child: ListView.builder(
              controller: controller,
              itemCount: 200,
              itemBuilder: (context, index) => SizedBox(
                height: 50,
                child: GestureDetector(onTap: () => tapped = index, child: Text('$index')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> wheel(WidgetTester tester, double dy) async {
    final center = tester.getCenter(find.byType(ListView));
    tester.binding.handlePointerEvent(PointerScrollEvent(position: center, scrollDelta: Offset(0, dy)));
  }

  testWidgets('한 번 굴리면 부드럽게 가서 멈춘다', (tester) async {
    await pump(tester);
    await wheel(tester, 100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final early = controller.offset;
    expect(early, greaterThan(0));
    expect(early, lessThan(100), reason: '한 번에 뛰지 않는다');

    await tester.pumpAndSettle();
    expect(controller.offset, 100);
  });

  testWidgets('연달아 굴리면 속도가 끊기지 않고 목표가 더해진다', (tester) async {
    await pump(tester);
    var last = 0.0;
    for (var i = 0; i < 5; i++) {
      await wheel(tester, 100);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(controller.offset, greaterThanOrEqualTo(last), reason: '뒤로 가거나 멈칫하지 않는다');
        last = controller.offset;
      }
    }
    await tester.pumpAndSettle();
    expect(controller.offset, 500);
  });

  testWidgets('끝을 넘어가지 않는다', (tester) async {
    await pump(tester);
    await wheel(tester, -300);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
  });

  group('휠 버튼 스크롤', () {
    const center = Offset(400, 300);
    final marker = find.byIcon(Icons.unfold_more);

    Future<TestPointer> press(WidgetTester tester) async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse, null, kMiddleMouseButton);
      tester.binding.handlePointerEvent(mouse.hover(center));
      tester.binding.handlePointerEvent(mouse.down(center));
      await tester.pump();
      expect(marker, findsOneWidget);
      return mouse;
    }

    Future<double> distanceIn(WidgetTester tester, int frames) async {
      final from = controller.offset;
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      return controller.offset - from;
    }

    testWidgets('클릭하면 포인터가 멀수록 빠르게 움직이고 다음 클릭에 멈춘다', (tester) async {
      await pump(tester);
      tapped = null;
      final mouse = await press(tester);
      tester.binding.handlePointerEvent(mouse.up());
      expect(await distanceIn(tester, 10), 0, reason: '누른 자리에서는 움직이지 않는다');

      tester.binding.handlePointerEvent(mouse.hover(center + const Offset(0, 100)));
      final near = await distanceIn(tester, 10);
      tester.binding.handlePointerEvent(mouse.hover(center + const Offset(0, 250)));
      final far = await distanceIn(tester, 10);
      expect(near, greaterThan(0));
      expect(far, greaterThan(near * 3));

      tester.binding.handlePointerEvent(mouse.hover(center - const Offset(0, 200)));
      expect(await distanceIn(tester, 10), lessThan(0), reason: '위로도 움직인다');

      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(marker, findsNothing);
      expect(tapped, isNull, reason: '멈추는 클릭은 아래 항목을 누르지 않는다');
      expect(await distanceIn(tester, 5), 0);
    });

    testWidgets('누른 채 움직이면 놓을 때 멈춘다', (tester) async {
      await pump(tester);
      final mouse = await press(tester);
      tester.binding.handlePointerEvent(mouse.move(center + const Offset(0, 150)));
      expect(await distanceIn(tester, 10), greaterThan(0));
      tester.binding.handlePointerEvent(mouse.up());
      await tester.pumpAndSettle();
      expect(marker, findsNothing);
      expect(await distanceIn(tester, 5), 0);
    });

    testWidgets('Esc나 휠로 멈추고, 끝을 넘지 않으며, 목록이 사라져도 괜찮다', (tester) async {
      await pump(tester);
      var mouse = await press(tester);
      tester.binding.handlePointerEvent(mouse.up());
      tester.binding.handlePointerEvent(mouse.hover(center - const Offset(0, 200)));
      await distanceIn(tester, 10);
      expect(controller.offset, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(marker, findsNothing);

      mouse = await press(tester);
      tester.binding.handlePointerEvent(mouse.up());
      controller.glideBy(100);
      await tester.pumpAndSettle();
      expect(marker, findsNothing);
      expect(controller.offset, 100);

      await press(tester);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(marker, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('한 화면 넘게 내려가면 맨 위로 버튼이 나온다', (tester) async {
    await pump(tester, toTopButton: true);
    final button = find.byType(FloatingActionButton);
    controller.jumpTo(500);
    await tester.pumpAndSettle();
    expect(button, findsNothing);

    controller.jumpTo(5000);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(button, findsNothing);
  });

  testWidgets('페이지 버튼이 있으면 맨 위로 버튼이 그 왼쪽에 붙어 열린다', (tester) async {
    var opened = 0;
    await pump(
      tester,
      toTopButton: true,
      cornerAction: (icon: Icons.play_arrow, label: 'open', onPressed: () => opened++),
    );
    final pill = find.byType(CornerButton);
    final arrow = find.byIcon(Icons.arrow_upward);
    final (closed, label) = (tester.getRect(pill), tester.getRect(find.text('open')));
    expect(arrow, findsNothing);

    controller.jumpTo(5000);
    await tester.pumpAndSettle();
    final open = tester.getRect(pill);
    expect(open.right, closed.right);
    expect(open.width, greaterThan(closed.width));
    expect(tester.getRect(find.text('open')), label, reason: '원래 버튼은 움직이지 않는다');
    expect(find.byType(FloatingActionButton), findsNothing);
    for (final part in tester.widgetList(find.descendant(of: pill, matching: find.byType(InkWell)))) {
      expect(tester.getSize(find.byWidget(part)).height, open.height, reason: '눌리는 곳은 버튼 높이 전체다');
    }
    await tester.tap(find.text('open'));
    expect((opened, controller.offset), (1, 5000));

    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect((opened, controller.offset), (1, 0));
    expect(arrow, findsNothing);
    expect(tester.getRect(pill), closed);
  });
}
