import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/connected_buttons.dart';
import 'package:tufapp/ui/widgets/motion.dart';

/// The Material 3 Expressive parts made here because material_ui has none.
void main() {
  Widget app(Widget child) => MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: Center(child: child)),
  );

  BorderRadius corners(WidgetTester tester, String label) {
    final material = tester.widget<Material>(
      find.ancestor(of: find.text(label), matching: find.byType(Material)).first,
    );
    return (material.shape! as RoundedRectangleBorder).borderRadius as BorderRadius;
  }

  group('이어진 버튼', () {
    const choices = [ConnectedChoice(1, label: '하나'), ConnectedChoice(2, label: '둘'), ConnectedChoice(3, label: '셋')];

    testWidgets('고른 버튼만 둥글고, 이미 고른 것을 누르면 아무 일도 없다', (tester) async {
      final picked = <int>[];
      var selected = 2;
      await tester.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, setState) => ConnectedButtons(
              choices: choices,
              selected: selected,
              onChanged: (value) => setState(() => picked.add(selected = value)),
            ),
          ),
        ),
      );
      // Ends are always round; between neighbors only the selected one is.
      expect(
        corners(tester, '하나'),
        const BorderRadius.horizontal(left: Radius.circular(20), right: Radius.circular(8)),
      );
      expect(corners(tester, '둘'), const BorderRadius.all(Radius.circular(20)));

      await tester.tap(find.text('둘'));
      expect(picked, isEmpty);

      await tester.tap(find.text('셋'));
      await tester.pumpAndSettle();
      expect(picked, [3]);
      expect(corners(tester, '둘'), const BorderRadius.all(Radius.circular(8)));
      expect(corners(tester, '셋'), const BorderRadius.all(Radius.circular(20)));
    });

    testWidgets('화면 읽기 프로그램에 하나만 고르는 묶음으로 알린다', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(app(ConnectedButtons(choices: choices, selected: 1, onChanged: (_) {})));
      expect(
        tester.getSemantics(find.text('하나')),
        isSemantics(
          label: '하나',
          isButton: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('넓게 펼치면 폭이 같고, 좁아도 넘치지 않는다', (tester) async {
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 150,
            child: ConnectedButtons(
              expand: true,
              choices: const [
                ConnectedChoice(1, label: '둘 중 하나라도'),
                ConnectedChoice(2, label: '둘'),
              ],
              selected: 1,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final widths = {for (final e in find.byType(FilledButton).evaluate()) e.size!.width};
      expect(widths, {74.0});
    });
  });

  test('스프링은 조금 지나쳤다가 끝에 딱 멈춘다', () {
    for (final spring in [Motion.spring, Motion.slowSpring]) {
      final values = [for (var i = 0; i <= 100; i++) spring.transform(i / 100)];
      expect(values.first, 0);
      expect(values.last, 1);
      expect(values.reduce((a, b) => a > b ? a : b), inExclusiveRange(1.0, 1.15));
      // No visible jump at the end.
      expect(values[99], closeTo(1, 0.01));
      expect(spring.duration.inMilliseconds, inInclusiveRange(200, 600));
    }
  });
}
