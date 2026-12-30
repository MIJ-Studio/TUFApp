import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/hover_tip.dart';
import 'package:tufapp/ui/widgets/page_layout.dart';

/// The parts every page is built from look the same on all of them.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 800, child: child),
        ),
      ),
    ),
  );

  testWidgets('띄어쓰기가 있는 제목도 없는 제목과 높이와 글자 위치가 같다', (tester) async {
    // A space comes from Roboto and the letters from the Korean font, which only differ with the real fonts.
    final korean = File('C:/Windows/Fonts/malgun.ttf');
    if (!korean.existsSync()) return markTestSkipped('Malgun Gothic is not installed');
    for (final (family, file) in [('Roboto', File('assets/fonts/Roboto.ttf')), ('Malgun Gothic', korean)]) {
      final data = ByteData.sublistView(file.readAsBytesSync());
      await tester.runAsync(() => (FontLoader(family)..addFont(Future.value(data))).load());
    }

    Future<(double, double)> measure(String title, [String note = '']) async {
      await pump(tester, PageTitle(title: title, note: note));
      await tester.pumpAndSettle();
      final text = tester.renderObject<RenderBox>(find.text(title));
      return (
        tester.getSize(find.byType(PageTitle)).height,
        // ignore: invalid_use_of_protected_member
        text.getDryBaseline(text.constraints, TextBaseline.alphabetic)!,
      );
    }

    final plain = await measure('클리어');
    expect(await measure('레벨 찾기'), plain);
    expect(await measure('레벨 관리', '레벨 3개  ·  12 MB'), plain);
    await pump(
      tester,
      PageTitle(
        title: '클리어',
        trailing: [IconButton(onPressed: () {}, icon: const Icon(Icons.refresh))],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PageTitle)).height, plain.$1);
  });

  testWidgets('진행 막대 끝에 점이 붙지 않는다', (tester) async {
    for (final value in [0.0, 0.06, 0.5, 1.0]) {
      await pump(tester, LinearProgressIndicator(value: value));
      expect(find.byType(LinearProgressIndicator), isNot(paints..circle()), reason: '$value');
    }
  });

  testWidgets('구역 제목은 버튼이 있든 없든 높이가 같다', (tester) async {
    Future<double> height(List<Widget> trailing) async {
      await pump(tester, SectionHeader(title: '점수', subtitle: '3개', trailing: trailing));
      return tester.getSize(find.byType(SectionHeader)).height;
    }

    final plain = await height(const []);
    expect(await height([IconButton(onPressed: () {}, icon: const Icon(Icons.expand_less))]), plain);
    expect(await height([FilterChip(label: const Text('중복 포함'), onSelected: (_) {})]), plain);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('잘린 글의 툴팁은 글이 잘렸을 때만 뜬다', (tester) async {
    const text = 'C:/Users/Player/Documents/ADOFAI/Custom';
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);

    for (final (width, shown) in [(700.0, 1), (120.0, 2)]) {
      await pump(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: const HoverTip.whenCut(
              message: text,
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
      );
      await mouse.moveTo(const Offset(20, 8));
      await tester.pump(HoverTip.delay);
      await tester.pumpAndSettle();
      expect(find.text(text), findsNWidgets(shown));
      await mouse.moveTo(const Offset(700, 500));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('버튼의 툴팁과 다른 곳의 툴팁이 같은 모양으로 같은 때에 뜬다', (tester) async {
    await pump(
      tester,
      Column(
        spacing: 100,
        children: [
          IconButton(tooltip: '버튼', onPressed: () {}, icon: const Icon(Icons.refresh)),
          const HoverTip(message: '라벨', child: SizedBox.square(dimension: 40)),
        ],
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);

    Future<(Decoration?, TextStyle?)> tip(Type owner, String message) async {
      await mouse.moveTo(tester.getCenter(find.byType(owner).first));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(message), findsNothing, reason: '$message: 스치기만 해서는 뜨지 않는다');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      final text = find.text(message);
      final box = find.ancestor(of: text, matching: find.byType(DecoratedBox)).first;
      final look = (
        tester.widget<DecoratedBox>(box).decoration,
        tester.widget<RichText>(find.descendant(of: text, matching: find.byType(RichText))).text.style,
      );
      await mouse.moveTo(const Offset(700, 500));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      return look;
    }

    final (buttonBox, buttonText) = await tip(IconButton, '버튼');
    final (labelBox, labelText) = await tip(HoverTip, '라벨');
    expect(labelBox, buttonBox);
    expect(
      (labelText?.color, labelText?.fontSize, labelText?.fontFamily),
      (buttonText?.color, buttonText?.fontSize, buttonText?.fontFamily),
    );
  });
}
