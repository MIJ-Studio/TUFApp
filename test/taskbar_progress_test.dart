import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tufapp/app/controllers.dart';
import 'package:tufapp/core/level_downloader.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/tuf_api_client.dart';
import 'package:tufapp/ui/taskbar_progress.dart';

class _EmptyLibrary extends Fake implements LevelLibrary {
  @override
  InstalledLevel? get(int levelId) => null;

  @override
  Future<List<InstalledLevel>> pruneMissing({bool Function(int levelId)? isBusy}) async => const [];
}

/// Downloads and update checks go on when the test says so.
class _FakeManager extends Fake implements LevelManager {
  @override
  final LevelLibrary library = _EmptyLibrary();

  final _reports = <int, void Function(InstallProgress progress)>{};
  final _ends = <int, Completer<void>>{};

  void report(int id, InstallStage stage, [int percent = 0]) =>
      _reports[id]!(InstallProgress(id, stage, DownloadProgress(percent, 100)));

  void finish(int id) => _ends[id]!.complete();

  @override
  Future<InstalledLevel> install(
    Level level, {
    void Function(InstallProgress progress)? onProgress,
    CancelToken? cancelToken,
    String? parentFolder,
  }) async {
    _reports[level.id] = onProgress!;
    await (_ends[level.id] = Completer<void>()).future;
    return InstalledLevel(
      levelId: level.id,
      song: level.song,
      artist: level.artist,
      fileId: '',
      folderName: 'level${level.id}',
      installedAt: DateTime(2026),
    );
  }

  void Function(int done, int total)? reportCheck;
  final checked = Completer<void>();

  @override
  Future<LevelUpdateCheck> checkUpdates({
    void Function(int done, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    reportCheck = onProgress;
    await checked.future;
    return const LevelUpdateCheck(updates: [], total: 4);
  }
}

Level _level(int id) => Level(id: id, song: 'Song $id', artist: 'Artist');

void main() {
  late AppController app;
  late _FakeManager manager;
  late TaskbarProgress taskbar;

  /// What the taskbar button was told to show; -1 is no bar.
  late List<Object?> shown;

  void start(WidgetTester tester) {
    shown = [];
    const channel = MethodChannel('tufapp/window');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setProgress') shown.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    app = AppController(api: TufApiClient(client: MockClient((_) async => http.Response('{}', 404))));
    addTearDown(app.dispose);
    app.installs.manager = manager = _FakeManager();
    taskbar = TaskbarProgress(app);
    addTearDown(taskbar.dispose);
  }

  /// Longer than the bar waits between two changes.
  Future<void> pump(WidgetTester tester) => tester.pump(const Duration(milliseconds: 300));

  testWidgets('레벨을 받는 동안 작업 표시줄에 진행률이 나오고, 끝나면 사라진다', (tester) async {
    start(tester);
    unawaited(app.installs.install(_level(1)));
    await pump(tester);
    expect(shown, [0]);

    for (final percent in [40, 41, 42]) {
      manager.report(1, InstallStage.downloading, percent);
    }
    await pump(tester);
    expect(shown, [0, 42], reason: '자주 바뀌어도 가끔만 알린다');

    manager.report(1, InstallStage.extracting);
    await pump(tester);
    expect(shown.last, 100);

    manager.finish(1);
    await pump(tester);
    expect(shown, [0, 42, 100, -1]);
  });

  testWidgets('여러 레벨은 합쳐서 보여준다', (tester) async {
    start(tester);
    unawaited(app.installs.install(_level(1)));
    unawaited(app.installs.install(_level(2)));
    await pump(tester);
    manager.report(1, InstallStage.downloading, 50);
    await pump(tester);
    expect(shown.last, 25);

    manager.finish(1);
    await pump(tester);
    expect(shown.last, 50);

    manager.finish(2);
    await pump(tester);
    expect(shown.last, -1);
  });

  testWidgets('팩은 압축을 푸는 동안 진행률이 뒤로 가지 않는다', (tester) async {
    start(tester);
    unawaited(
      app.packs.startDownload('pack', 'Pack', [
        for (final id in [1, 2, 3, 4]) (level: _level(id), folder: 'Pack'),
      ]),
    );
    await pump(tester);
    manager.report(1, InstallStage.downloading, 100);
    await pump(tester);
    expect(shown.last, 25);

    manager.report(1, InstallStage.extracting);
    await pump(tester);
    expect(shown.last, 25);

    manager.finish(1);
    await pump(tester);
    expect(shown.last, 25);
    for (final id in [2, 3, 4]) {
      manager.finish(id);
    }
    await pump(tester);
    expect(shown, [0, 25, -1]);
  });

  testWidgets('업데이트 확인은 직접 눌렀을 때만 보여준다', (tester) async {
    start(tester);
    unawaited(app.library.checkUpdates());
    await pump(tester);
    manager.reportCheck!(3, 4);
    await pump(tester);
    expect(shown, [0, 75]);
    manager.checked.complete();
    await pump(tester);
    expect(shown, [0, 75, -1]);
  });

  testWidgets('저절로 하는 업데이트 확인은 보여주지 않는다', (tester) async {
    start(tester);
    unawaited(app.library.checkUpdates(quiet: true));
    await pump(tester);
    manager.reportCheck!(3, 4);
    await pump(tester);
    manager.checked.complete();
    await pump(tester);
    expect(shown, isEmpty);
  });
}
