import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/theme.dart';
import 'package:tufapp/ui/widgets/context_menu.dart';

/// Pages in the background keep their state, but their animations stand still.
void main() {
  for (final (how, wait) in [('닫히는 중에', 32), ('열리는 중에', null), ('다 열린 뒤에', 0)]) {
    testWidgets('$how 다른 탭으로 가면 우클릭 메뉴가 남지 않는다', (tester) async {
      final front = ValueNotifier(true);
      addTearDown(front.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: ValueListenableBuilder(
            valueListenable: front,
            builder: (context, value, child) => TickerMode(enabled: value, child: child!),
            child: const ContextMenuHost(child: SizedBox.expand()),
          ),
        ),
      );
      final host = tester.state<ContextMenuHostState>(find.byType(ContextMenuHost));
      void show() =>
          host.show(const Offset(100, 100), [ContextMenuAction(icon: Icons.add, label: '새 폴더', onSelected: () {})]);
      show();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      if (wait != null) await tester.pumpAndSettle();
      expect(find.text('새 폴더'), findsOneWidget);

      if (wait != null && wait > 0) {
        await tester.tapAt(const Offset(600, 500));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(Duration(milliseconds: wait - 16));
        expect(find.text('새 폴더'), findsOneWidget);
      }
      front.value = false;
      await tester.pumpAndSettle();
      expect(find.text('새 폴더'), findsNothing);

      // It works again on the way back.
      front.value = true;
      await tester.pumpAndSettle();
      expect(find.text('새 폴더'), findsNothing);
      show();
      await tester.pumpAndSettle();
      expect(find.text('새 폴더').hitTestable(), findsOneWidget);
    });
  }
}
