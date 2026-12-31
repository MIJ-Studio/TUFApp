import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/core/models/pass.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/labels.dart';
import 'package:tufapp/ui/widgets/pass_badges.dart';

/// Labels share one size and shape wherever they are placed.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: SizedBox(width: 600, child: child)),
    ),
  );

  testWidgets('칩은 줄 안에서도, 넓은 Wrap 안에서도 내용만큼의 크기에 높이 20이다', (tester) async {
    await pump(
      tester,
      Column(
        children: [
          const Row(children: [PassFlagChip(label: 'WF', color: SignalColors.gold)]),
          const Wrap(children: [PassFlagChip(label: 'v2')]),
          Wrap(
            children: [InfoChip(label: '+11.97', color: Colors.green)],
          ),
        ],
      ),
    );
    for (final text in ['WF', 'v2', '+11.97']) {
      final chip = tester.getSize(find.ancestor(of: find.text(text), matching: find.byType(InfoChip)));
      expect(chip.height, InfoChip.height, reason: text);
      expect(chip.width, lessThan(100), reason: '$text: 줄 전체로 늘어나지 않는다');
    }
  });

  test('웹사이트 기준 WF와 WF PP만 금색으로 강조되고 나머지 클리어 태그는 기본색이다', () {
    final pass = LevelPass.fromJson({
      'id': 1,
      'playerId': 1,
      'isWorldsFirst': true,
      'isWorldsFirstPP': true,
      'submissionSource': 'auto_submission',
      'keyCount': 16,
      'isNoHoldTap': true,
      'adofaiVersion': 1,
      'isXPerfectMode': true,
    });
    final flags = passFlags(pass);
    expect(flags.where((f) => f.color == SignalColors.gold).map((f) => f.label), ['WF', 'WF PP']);
    expect(flags.where((f) => f.color != null).length, 2);
  });
}
