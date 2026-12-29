import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tufapp/ui/widgets/embedded_page.dart';

/// Stands in for the web view plugin and notes what it is asked to do.
class _Plugin {
  _Plugin(this.tester) {
    _answer('io.jns.webview.win', (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getWebViewVersion':
          return '1.0';
        case 'initialize':
          await created?.future;
          _answer('io.jns.webview.win/7', (call) async {
            viewCalls.add(call.method);
            if (call.method == 'loadUrl') loadedUrls.add(call.arguments as String);
            return null;
          });
          _answer('io.jns.webview.win/7/events', (_) async => null);
          return {'textureId': 7};
        case 'dispose':
          closed.add(call.arguments as int);
          await closing?.future;
      }
      return null;
    });
  }

  final WidgetTester tester;
  final calls = <String>[];
  final viewCalls = <String>[];
  final loadedUrls = <String>[];
  final closed = <int>[];

  /// Creating or closing a web view waits for these.
  Completer<void>? created, closing;

  void _answer(String channel, Future<Object?> Function(MethodCall call) handler) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), handler);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), null));
  }
}

void main() {
  /// Lets the messages to and from the plugin through. The page's progress circle never settles, and the plugin waits
  /// for a stream to be cancelled, which the test's own clock doesn't cover.
  Future<void> pumpMessages(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedPage(url: 'https://example.com', onUnavailable: () => fail('web view unavailable')),
      ),
    );
    await pumpMessages(tester);
  }

  /// Asks to close the app like Windows does; the answer is in the returned list once there is one.
  List<AppExitResponse> requestExit(WidgetTester tester) {
    final answers = <AppExitResponse>[];
    tester.binding.handleRequestAppExit().then(answers.add);
    return answers;
  }

  testWidgets('앱을 닫으면 열려 있는 웹뷰부터 닫는다', (tester) async {
    final plugin = _Plugin(tester)..closing = Completer();
    await open(tester);
    expect(plugin.closed, isEmpty);

    final answers = requestExit(tester);
    await pumpMessages(tester);
    expect(plugin.closed, [7]);
    expect(answers, isEmpty, reason: '웹뷰가 닫힐 때까지 창이 남아 있어야 한다');

    plugin.closing!.complete();
    await pumpMessages(tester);
    expect(answers, [AppExitResponse.exit]);

    await tester.pumpWidget(const SizedBox());
    await pumpMessages(tester);
    expect(plugin.closed, [7], reason: '두 번 닫지 않는다');
  });

  testWidgets('페이지를 떠났어도 만들어지는 중인 웹뷰는 기다렸다가 닫는다', (tester) async {
    final plugin = _Plugin(tester)..created = Completer();
    await open(tester);
    await tester.pumpWidget(const SizedBox());

    final answers = requestExit(tester);
    await pumpMessages(tester);
    expect(plugin.closed, isEmpty);
    expect(answers, isEmpty);

    plugin.created!.complete();
    await pumpMessages(tester);
    expect(plugin.closed, [7]);
    expect(answers, [AppExitResponse.exit]);
  });

  testWidgets('웹뷰가 답하지 않아도 앱은 닫힌다', (tester) async {
    final plugin = _Plugin(tester)..closing = Completer();
    await open(tester);
    final answers = requestExit(tester);
    await pumpMessages(tester);
    expect(plugin.closed, [7]);
    await tester.pump(const Duration(seconds: 2));
    expect(answers, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(answers, [AppExitResponse.exit]);

    plugin.closing!.complete();
    await pumpMessages(tester);
  });

  testWidgets('페이지를 떠나면 웹뷰를 닫고, 앱을 닫을 때 다시 닫지 않는다', (tester) async {
    final plugin = _Plugin(tester);
    await open(tester);
    await tester.pumpWidget(const SizedBox());
    await pumpMessages(tester);
    expect(plugin.closed, [7]);

    final answers = requestExit(tester);
    await pumpMessages(tester);
    expect(plugin.closed, [7]);
    expect(answers, [AppExitResponse.exit]);
  });

  testWidgets('다른 페이지가 위에 열리면 재생을 멈추고 일시 정지했다가, 돌아오면 재개한다', (tester) async {
    final plugin = _Plugin(tester);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [EmbeddedPage.routeObserver],
        home: EmbeddedPage(url: 'https://example.com', onUnavailable: () => fail('web view unavailable')),
      ),
    );
    await pumpMessages(tester);
    plugin.viewCalls.clear();

    // Opening a dialog (PopupRoute) does not suspend the video.
    showDialog<void>(context: navigatorKey.currentContext!, builder: (_) => const AlertDialog(title: Text('info')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(plugin.viewCalls, isNot(contains('suspend')));
    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Pushing another PageRoute pauses media and suspends the web view.
    navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('pass'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(plugin.viewCalls, contains('executeScript'));
    expect(plugin.viewCalls, contains('suspend'));

    plugin.viewCalls.clear();
    navigatorKey.currentState!.pop();
    await tester.pump();
    await pumpMessages(tester);
    expect(plugin.viewCalls, contains('resume'));
  });

  testWidgets('주소가 바뀌면 같은 웹뷰에서 새 주소를 다시 불러온다', (tester) async {
    final plugin = _Plugin(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedPage(url: 'https://example.com/one', onUnavailable: () => fail('web view unavailable')),
      ),
    );
    await pumpMessages(tester);
    expect(plugin.loadedUrls, ['https://example.com/one']);

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedPage(url: 'https://example.com/two', onUnavailable: () => fail('web view unavailable')),
      ),
    );
    await pumpMessages(tester);
    expect(plugin.loadedUrls, ['https://example.com/one', 'https://example.com/two']);
  });
}
