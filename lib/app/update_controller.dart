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

  bool isChecking = false;

  /// Whether the last check found nothing newer.
  bool isUpToDate = false;

  /// Why the last check failed.
  String? checkError;

  /// Progress (0-1) while downloading, otherwise null.
  double? progress;

  CancelToken? _token;
  bool _disposed = false;

  /// Otherwise the user has to download the new version from its page.
  bool get canInstall => release?.installer != null && _updater.isInstalled;

  bool get isRunning =>
      phase == UpdatePhase.downloading || phase == UpdatePhase.waiting || phase == UpdatePhase.installing;

  Future<void> loadVersion() async {
    currentVersion = await _updater.currentVersion();
    if (currentVersion case final version?) TufApiClient.setAppVersion(version);
    _notify();
  }

  /// Looks for a newer version. If that fails there is only [checkError]: at startup it isn't what the user opened
  /// the app for.
  Future<void> check() async {
    if (isChecking || release != null) return;
    isChecking = true;
    isUpToDate = false;
    checkError = null;
    _notify();
    try {
      await loadVersion();
      if (currentVersion case final current?) {
        release = await _updater.findNewer(current);
        isUpToDate = release == null;
      }
    } on Object catch (e) {
      checkError = TufApiException.messageOf(e);
    }
    isChecking = false;
    release == null ? _notify() : _show(UpdatePhase.available);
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
          final total = download.totalBytes ?? (installer.bytes > 0 ? installer.bytes : null);
          progress = total != null && total > 0 ? (download.bytesReceived / total).clamp(0.0, 1.0) : null;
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
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token?.cancel();
    super.dispose();
  }
}
