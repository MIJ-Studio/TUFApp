import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/connected_buttons.dart';
import 'package:tufapp/ui/widgets/menu.dart';
import 'package:tufapp/ui/widgets/select_menu.dart';

/// How menus open and close, and the effects of the buttons that open them.
void main() {
  const frame = Duration(milliseconds: 16);

  Future<void> pump(WidgetTester tester, Widget child, {Alignment at = Alignment.topLeft}) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(alignment: at, child: child),
      ),
    ),
  );

  Widget sortMenu(ValueNotifier<int> selected, {int count = 5, List<int>? log}) => ValueListenableBuilder(
    valueListenable: selected,
    builder: (context, value, _) => SelectMenu<int>(
      label: '정렬',
      width: 180,
      choices: [for (var i = 0; i < count; i++) (i, '순서 $i')],
      selected: value,
      onChanged: (value) {
        log?.add(value);
        selected.value = value;
      },
    ),
  );

  Finder row(String label) => find.widgetWithText(MenuRow, label);

  group('메뉴', () {
    testWidgets('고르면 서서히 닫히고, 표시는 언제나 한 줄에만 있다', (tester) async {
      final selected = ValueNotifier(0);
      final log = <int>[];
      addTearDown(selected.dispose);
      await pump(tester, sortMenu(selected, log: log));
      await tester.tap(find.byType(SelectMenu<int>));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.descendant(of: row('순서 0'), matching: find.byIcon(Icons.check)), findsOneWidget);

      await tester.tap(row('순서 2'));
      await tester.pump(frame);
      await tester.pump(frame);
      expect(log, [2]);
      expect(row('순서 2'), findsOneWidget, reason: '바로 사라지지 않는다');
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.descendant(of: row('순서 2'), matching: find.byIcon(Icons.check)), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNothing);
      expect(log, [2]);
    });

    testWidgets('닫히는 동안에는 아래에 있는 것이 눌린다', (tester) async {
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      var below = 0;
      await pump(
        tester,
        Column(
          children: [
            sortMenu(selected),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => below++,
              child: const SizedBox(width: 180, height: 300),
            ),
          ],
        ),
      );
      await tester.tap(find.byType(SelectMenu<int>));
      await tester.pumpAndSettle();
      final at = tester.getCenter(row('순서 3'));
      await tester.tap(row('순서 1'));
      await tester.pump(frame);
      await tester.pump(frame);
      expect(find.byType(MenuRow), findsWidgets);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(below, 1);
      expect(selected.value, 1);
    });

    testWidgets('닫히는 중에 버튼을 다시 누르면 다시 열린다', (tester) async {
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      await pump(tester, sortMenu(selected));
      final field = find.byType(SelectMenu<int>);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pump(frame);
      await tester.pump(frame);
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNWidgets(5));

      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNothing);
    });

    testWidgets('바깥을 누르거나 Esc를 누르면 닫힌다', (tester) async {
      final selected = ValueNotifier(0);
      final log = <int>[];
      addTearDown(selected.dispose);
      await pump(tester, sortMenu(selected, log: log));
      for (final close in [
        () => tester.tapAt(const Offset(600, 500)),
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      ]) {
        await tester.tap(find.byType(SelectMenu<int>));
        await tester.pumpAndSettle();
        expect(find.byType(MenuRow), findsNWidgets(5));
        await close();
        await tester.pumpAndSettle();
        expect(find.byType(MenuRow), findsNothing);
      }
      expect(log, isEmpty);
    });

    testWidgets('키보드만으로 열고 고른다', (tester) async {
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      await pump(tester, sortMenu(selected));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNWidgets(5));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNothing);
      expect(selected.value, 1);

      // The field has the focus again.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(MenuRow), findsNWidgets(5));
    });

    testWidgets('자리가 없으면 위로, 왼쪽으로 열린다', (tester) async {
      await pump(
        tester,
        PopupAnchor(
          children: [for (var i = 0; i < 4; i++) MenuRow(label: '아주 긴 메뉴 항목의 이름 $i', onSelected: () {})],
          builder: (context, open, toggle) => TextButton(onPressed: toggle, child: const Text('열기')),
        ),
        at: Alignment.bottomRight,
      );
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      final button = tester.getRect(find.byType(TextButton));
      final menu = tester.getRect(find.byType(MenuList));
      expect(menu.bottom, lessThanOrEqualTo(button.top));
      expect(menu.width, greaterThan(button.width));
      expect(menu.left, greaterThanOrEqualTo(8));
      expect(menu.right, lessThanOrEqualTo(800 - 8 + 0.01));
    });

    for (final back in [false, true]) {
      testWidgets('${back ? '뒤로 가면' : '다른 화면을 열면'} 화면이 바뀌는 동안 메뉴가 닫힌다', (tester) async {
        final selected = ValueNotifier(0);
        addTearDown(selected.dispose);
        final page = Scaffold(
          body: Align(alignment: Alignment.topLeft, child: sortMenu(selected)),
        );
        const plain = Scaffold(body: Text('다른 화면'));
        await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: back ? plain : page));
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        void push(Widget page) => navigator.push(MaterialPageRoute<void>(builder: (context) => page)).ignore();
        if (back) push(page);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SelectMenu<int>));
        await tester.pumpAndSettle();
        expect(find.byType(MenuRow), findsNWidgets(5));

        // With the keyboard or the back button of the mouse, so nothing outside the menu was clicked.
        back ? navigator.pop() : push(plain);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 180));
        expect(tester.hasRunningAnimations, isTrue, reason: '화면이 아직 바뀌는 중이다');
        expect(find.byType(MenuRow), findsNothing);
        await tester.pumpAndSettle();
        expect(find.text('다른 화면'), findsOneWidget);
        expect(find.byType(MenuRow, skipOffstage: false), findsNothing);
      });
    }

    testWidgets('긴 메뉴는 고른 줄이 보이게 열린다', (tester) async {
      final selected = ValueNotifier(35);
      addTearDown(selected.dispose);
      await pump(tester, sortMenu(selected, count: 40));
      await tester.tap(find.byType(SelectMenu<int>));
      await tester.pumpAndSettle();
      expect(row('순서 35').hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byType(MenuList)).height, lessThanOrEqualTo(480));
    });
  });

  group('버튼 효과', () {
    /// The colors of the screen at this moment.
    Future<Color Function(Offset)> look(WidgetTester tester) async {
      final view = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('screen')));
      late ByteData data;
      late int width;
      await tester.runAsync(() async {
        final image = await view.toImage();
        data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        width = image.width;
        image.dispose();
      });
      return (at) {
        final i = (at.dy.floor() * width + at.dx.floor()) * 4;
        return Color.fromARGB(255, data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
      };
    }

    Future<TestGesture> mouse(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 500));
      addTearDown(mouse.removePointer);
      return mouse;
    }

    Widget screen(Widget child) => RepaintBoundary(
      key: const ValueKey('screen'),
      child: SizedBox.expand(
        child: Align(
          alignment: Alignment.topLeft,
          child: Padding(padding: const EdgeInsets.all(20), child: child),
        ),
      ),
    );

    for (final (name, button) in [
      ('아이콘 버튼', IconButton.filledTonal(onPressed: () {}, icon: const Icon(Icons.arrow_upward))),
      ('채운 버튼', FilledButton(onPressed: () {}, child: const Text('확인'))),
      ('외곽선 버튼', OutlinedButton(onPressed: () {}, child: const Text('확인'))),
      ('글자 버튼', TextButton(onPressed: () {}, child: const Text('확인'))),
    ]) {
      testWidgets('$name: 효과가 바뀌는 모양을 그대로 따라간다', (tester) async {
        await pump(tester, screen(button));
        final outline = tester.renderObject<RenderPhysicalShape>(
          find.descendant(of: find.byWidget(button), matching: find.byType(PhysicalShape)).first,
        );
        final origin = outline.localToGlobal(Offset.zero);
        final edge = origin + Offset(3, outline.size.height / 2);
        final center = origin + outline.size.center(Offset.zero);
        final background = (await look(tester))(const Offset(5, 5));
        final idle = (await look(tester))(edge);

        /// Compares the diagonal at the top left corner, up to the icon, with the outline of the button in this frame.
        Future<({int outside, int inside})> check(String when, {bool filled = false}) async {
          final colorAt = await look(tester);
          final path = outline.clipper!.getClip(outline.size);
          var (outside, inside) = (0, 0);
          for (var d = 0.5; d < 8; d++) {
            final at = Offset(d, d);
            if (!path.contains(at + const Offset(1.5, 1.5))) {
              outside++;
              expect(colorAt(origin + at), background, reason: '$when: 모양 밖 $d');
            } else if (filled && path.contains(at - const Offset(2.5, 2.5))) {
              inside++;
              final (a, b) = (colorAt(origin + at), colorAt(edge));
              expect(
                (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs(),
                lessThan(0.03),
                reason: '$when: 모양 안 $d',
              );
            }
          }
          return (outside: outside, inside: inside);
        }

        final pointer = await mouse(tester);
        await pointer.moveTo(center);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await check('올렸을 때 ${i * 25}');
        }
        await tester.pumpAndSettle();
        final round = await check('올렸을 때', filled: true);
        expect((await look(tester))(edge), isNot(idle), reason: '효과가 있다');

        await pointer.down(center);
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          await check('누를 때 ${i * 16}');
        }
        // The ripple has reached the edges.
        await tester.pump(const Duration(seconds: 2));
        final square = await check('누르고 있을 때', filled: true);
        expect(square.outside, lessThan(round.outside), reason: '누르면 모양이 바뀐다');

        await pointer.up();
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          await check('뗄 때 ${i * 16}', filled: true);
        }
        await pointer.moveTo(const Offset(700, 500));
        await tester.pumpAndSettle();
        expect((await look(tester))(edge), idle, reason: '흔적이 남지 않는다');
      });
    }

    testWidgets('연결된 버튼: 고르는 동안 모서리가 깨끗하다', (tester) async {
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      await pump(
        tester,
        screen(
          ValueListenableBuilder(
            valueListenable: selected,
            builder: (context, value, _) => ConnectedButtons<int>(
              choices: const [
                ConnectedChoice(0, label: '레벨'),
                ConnectedChoice(1, label: '팩'),
                ConnectedChoice(2, label: '배지'),
              ],
              selected: value,
              onChanged: (value) => selected.value = value,
            ),
          ),
        ),
      );
      final background = (await look(tester))(const Offset(5, 5));
      final rect = tester.getRect(find.ancestor(of: find.text('팩'), matching: find.byType(Material)).first);
      final pointer = await mouse(tester);
      await pointer.moveTo(rect.center);
      await tester.pumpAndSettle();
      await pointer.down(rect.center);
      await tester.pump(const Duration(milliseconds: 120));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(selected.value, 1);
      expect((await look(tester))(rect.topLeft + const Offset(0.5, 0.5)), background);
    });

    testWidgets('필터 칩: 체크가 생겨 넓어져도 물결이 끝까지 간다', (tester) async {
      var chosen = false;
      await pump(
        tester,
        screen(
          StatefulBuilder(
            builder: (context, setState) => FilterChip(
              label: const Text('재클리어 숨기기'),
              selected: chosen,
              onSelected: (value) => setState(() => chosen = value),
            ),
          ),
        ),
      );
      final pointer = await mouse(tester);
      await pointer.moveTo(tester.getCenter(find.byType(FilterChip)));
      await pointer.down(tester.getCenter(find.byType(FilterChip)));
      await tester.pump(const Duration(milliseconds: 120));
      await pointer.up();
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        if (i < 6) continue;
        final chip = tester.getRect(find.ancestor(of: find.byType(InkWell), matching: find.byType(Material)).first);
        final colorAt = await look(tester);
        final middle = colorAt(Offset(chip.center.dx, chip.top + 4));
        expect(colorAt(chip.centerRight - const Offset(4, 0)), middle, reason: '$i');
        expect(colorAt(chip.centerLeft + const Offset(4, 0)), middle, reason: '$i');
      }
    });
  });
}
