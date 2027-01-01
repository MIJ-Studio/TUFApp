import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/l10n.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/models/difficulty.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/pass.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/labels.dart';
import 'package:tufapp/ui/widgets/level_card.dart';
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

  testWidgets('영어 레벨 카드의 Downloaded 버튼은 한 줄로 표시된다', (tester) async {
    appLanguage = AppLanguage.en;
    addTearDown(() => appLanguage = AppLanguage.ko);
    await tester.binding.setSurfaceSize(const Size(944, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = ByteData.sublistView(File('assets/fonts/Roboto.ttf').readAsBytesSync());
    await tester.runAsync(() => (FontLoader('Roboto')..addFont(Future.value(data))).load());

    final dir = Directory.systemTemp.createTempSync('tufapp_en_btn_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory(p.join(dir.path, '#102 Song')).createSync();
    File(p.join(dir.path, LevelLibrary.indexFileName)).writeAsStringSync(
      jsonEncode([
        InstalledLevel(
          levelId: 102,
          song: 'Song',
          artist: 'Artist',
          fileId: 'f',
          folderName: '#102 Song',
          installedAt: DateTime(2026),
        ).toJson(),
      ]),
    );

    final app = AppController();
    addTearDown(app.dispose);
    app.library.settings = AppSettings(libraryPath: dir.path);
    await tester.runAsync(() => app.library.open(dir.path));

    const level = Level(
      id: 102,
      song: 'Song',
      artist: 'Artist',
      diffId: 1,
      difficulty: Difficulty(id: 1, name: 'U14', type: 'PGU'),
      dlLink: 'https://cdn.tuforums.com/zips/102',
      downloadCount: 868,
    );

    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(
            body: Column(
              children: [
                LevelCard(level: level, compact: false),
                LevelCard(level: level, compact: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final texts = find.text('Downloaded').evaluate().toList();
    expect(texts, hasLength(2));
    for (final element in texts) {
      final ro = element.renderObject! as RenderParagraph;
      final boxes = ro.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 10));
      final lines = {for (final box in boxes) (box.top / 4).round()};
      expect(lines.length, 1, reason: 'Downloaded should stay on a single line');
    }
  });
}
