import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_update.dart';
import '../core/l10n.dart';
import '../core/level_downloader.dart';
import '../core/tuf_api_client.dart';

enum UpdatePhase {
  /// No newer version is known.
  none,
  available,
  downloading,

  /// Downloaded; other work has to end first, because installing closes the app.
  waiting,
  installing,
  failed,
}

/// Updating the app itself. Nothing is downloaded or installed until the user asks for it.
class UpdateController extends ChangeNotifier {
  /// [work] tells when [isBusy] may have changed.
  UpdateController(this._updater, {required this.isBusy, required this.work});

  final AppUpdater _updater;
  final bool Function() isBusy;
  final Listenable work;

  UpdatePhase phase = UpdatePhase.none;

  /// The newer version, unless there is [UpdatePhase.none].
  AppRelease? release;
  String? currentVersion;

  /// Why it failed.
  String? error;

  /// Progress (0-1) while downloading, otherwise null.
  double? progress;

  CancelToken? _token;
  bool _disposed = false;

  /// Otherwise the user has to download the new version from its page.
  bool get canInstall => release?.installer != null && _updater.isInstalled;

  bool get isRunning =>
      phase == UpdatePhase.downloading || phase == UpdatePhase.waiting || phase == UpdatePhase.installing;

  /// Looks for a newer version. Says nothing if that fails: it isn't what the user opened the app for.
  Future<void> check() async {
    try {
      final current = currentVersion = await _updater.currentVersion();
      if (current == null) return;
      release = await _updater.findNewer(current);
    } on Object {
      return;
    }
    if (release != null) _show(UpdatePhase.available);
  }

  Future<void> install() async {
    final installer = release?.installer;
    if (installer == null || !canInstall || isRunning) return;

    final token = _token = CancelToken();
    error = null;
    progress = 0;
    _show(UpdatePhase.downloading);
    try {
      final file = await _updater.download(
        installer,
        onProgress: (download) {
          progress = download.fraction;
          _show(UpdatePhase.downloading);
        },
        cancelToken: token,
      );
      progress = null;
      await _untilIdle(token);
      _show(UpdatePhase.installing);
      await _updater.install(file);
      // The app would have been closed by now.
      _fail(l10n.appUpdateNotInstalled);
    } on OperationCancelledException {
      progress = null;
      _show(UpdatePhase.available);
    } on Object catch (e) {
      _fail(TufApiException.messageOf(e));
    }
  }

  void cancel() => _token?.cancel();

  Future<void> _untilIdle(CancelToken token) async {
    while (isBusy()) {
      _show(UpdatePhase.waiting);
      final changed = Completer<void>();
      void onChange() {
        if (!changed.isCompleted) changed.complete();
      }

      work.addListener(onChange);
      await Future.any([changed.future, token.whenCancelled]);
      work.removeListener(onChange);
      token.throwIfCancelled();
    }
  }

  void _fail(String message) {
    error = message;
    progress = null;
    _show(UpdatePhase.failed);
  }

  void _show(UpdatePhase value) {
    phase = value;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token?.cancel();
    super.dispose();
  }
}
