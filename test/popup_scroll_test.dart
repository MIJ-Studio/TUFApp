import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/models/browse.dart';
import 'package:tufapp/ui/pages/browse_page.dart';
import 'package:tufapp/ui/pages/library_page.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/context_menu.dart';
import 'package:tufapp/ui/widgets/level_popups.dart';

/// The wheel glides in menus, popups and dialogs too, not only on pages.
void main() {
  Future<void> pump(WidgetTester tester, Widget child, {double height = 600}) async {
    // Popups read the window's height, which setSurfaceSize leaves alone.
    tester.view
      ..physicalSize = Size(800, height)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    );
  }

  ScrollPosition listOf(WidgetTester tester, Finder item) =>
      tester.state<ScrollableState>(find.ancestor(of: item, matching: find.byType(Scrollable)).first).position;

  void wheel(WidgetTester tester, Offset at, double dy) =>
      tester.binding.handlePointerEvent(PointerScrollEvent(position: at, scrollDelta: Offset(0, dy)));

  /// Two ticks, the second one while the first still glides: never jumps, never turns back, and both count.
  Future<void> expectGlide(WidgetTester tester, ScrollPosition list, Offset at) async {
    expect(list.maxScrollExtent, greaterThan(60), reason: '스크롤할 것이 있다');
    var last = list.pixels;
    expect(last, 0);
    for (var tick = 0; tick < 2; tick++) {
      wheel(tester, at, 30);
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(list.pixels, inInclusiveRange(last, last + 25), reason: '한 번에 뛰지 않는다');
        last = list.pixels;
      }
      expect(last, greaterThan(0));
    }
    await tester.pumpAndSettle();
    expect(list.pixels, 60);
  }

  testWidgets('정렬 메뉴', (tester) async {
    await pump(
      tester,
      SortMenu<LeaderboardSort>(
        values: LeaderboardSort.values,
        labelOf: (sort) => sort.name,
        selected: LeaderboardSort.rankedScore,
        onChanged: (_) {},
        width: 220,
      ),
    );
    await tester.tap(find.byType(DropdownMenu<LeaderboardSort>));
    await tester.pumpAndSettle();
    final item = find.widgetWithText(MenuItemButton, LeaderboardSort.wfScore.name).last;
    final list = listOf(tester, item);
    // Next to the text, where only the item itself is.
    final at = tester.getRect(item).centerRight - const Offset(6, 0);
    await expectGlide(tester, list, at);

    // Up past the start.
    wheel(tester, at, -500);
    await tester.pumpAndSettle();
    expect(list.pixels, 0);

    // Ctrl+wheel only zooms the UI.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    wheel(tester, at, 30);
    await tester.pumpAndSettle();
    expect(list.pixels, 0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });

  testWidgets('배너에서 여는 목록은 창보다 길어지지 않고 스크롤된다', (tester) async {
    await pump(
      tester,
      PopupAnchor(
        children: [
          PopupContent(
            title: '목록',
            child: Column(children: [for (var i = 0; i < 30; i++) SizedBox(height: 30, child: Text('줄 $i'))]),
          ),
          MenuItemButton(onPressed: () {}, child: const Text('끝')),
        ],
        builder: (context, open, toggle) => TextButton(onPressed: toggle, child: const Text('열기')),
      ),
      height: 360,
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    final list = listOf(tester, find.text('줄 1'));
    expect(list.viewportDimension, lessThanOrEqualTo(360 - 16));
    // The menu around it has nothing left to scroll, or there would be two scrollbars.
    final outer = find.ancestor(of: find.text('줄 1'), matching: find.byType(Scrollable)).at(1);
    expect(tester.state<ScrollableState>(outer).position.maxScrollExtent, 0);
    await expectGlide(tester, list, tester.getCenter(find.text('줄 1')));
  });

  testWidgets('낮은 창의 우클릭 메뉴', (tester) async {
    await pump(tester, const ContextMenuHost(child: SizedBox.expand()), height: 200);
    tester.state<ContextMenuHostState>(find.byType(ContextMenuHost)).show(const Offset(20, 20), [
      for (var i = 0; i < 12; i++) ContextMenuAction(icon: Icons.add, label: '항목 $i', onSelected: () {}),
    ]);
    await tester.pumpAndSettle();
    await expectGlide(tester, listOf(tester, find.text('항목 1')), tester.getCenter(find.text('항목 1')));
  });

  testWidgets('이동할 폴더 목록', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final root = (await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('tufapp_move_');
      for (var i = 10; i < 30; i++) {
        await Directory('${root.path}/폴더 $i').create();
      }
      return root;
    }))!;
    addTearDown(() => root.delete(recursive: true));
    final app = AppController();
    addTearDown(app.dispose);
    await tester.runAsync(() => app.library.open(root.path));
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(body: ContextMenuHost(child: LibraryPage())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('폴더 10'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('폴더로 이동'));
    final row = find.descendant(of: find.byType(AlertDialog), matching: find.text('폴더 12'));
    // The folders are read from the disk one by one.
    for (var i = 0; i < 200 && row.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await expectGlide(tester, listOf(tester, row), tester.getCenter(row));
  });
}
