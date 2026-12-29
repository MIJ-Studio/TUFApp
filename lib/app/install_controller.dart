import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/l10n.dart';
import '../core/level_downloader.dart';
import '../core/level_manager.dart';
import '../core/models/level.dart';
import '../core/tuf_api_client.dart';

enum LevelInstallState { notInstalled, installed, updateAvailable, notDownloadable }
// ───────────────────────── Downloads ─────────────────────────

enum InstallPhase { queued, preparing, downloading, extracting, done, failed, cancelled }

/// Downloading a single level: waiting, running or finished.
class InstallJob extends ChangeNotifier {
  InstallJob(this.level, {this.parentFolder, this.isUpdate = false});

  final Level level;
  final String? parentFolder;

  /// Whether this replaces a level already in the library.
  final bool isUpdate;

  final CancelToken cancelToken = CancelToken();

  int get levelId => level.id;

  InstallPhase phase = InstallPhase.queued;

  /// null when progress is unknown (preparing or extracting).
  double? fraction = 0;

  /// How far it is (0-1), as part of the progress of several downloads. Extracting takes a moment after the whole file
  /// has arrived.
  double get completed => phase == InstallPhase.extracting ? 1 : fraction ?? 0;

  int bytesReceived = 0;
  int? totalBytes;

  /// Bytes per second over about the last second, or null until it is known.
  double? speed;

  /// Why it failed.
  String? error;

  /// Size on disk once downloaded.
  int? installedBytes;

  bool get isCancelling => cancelToken.isCancelled;

  /// Short status for the narrow button, e.g. "42%" or "Extracting".
  String get shortText => isCancelling
      ? l10n.cancelling
      : switch (phase) {
          InstallPhase.queued => l10n.waiting,
          InstallPhase.preparing => l10n.preparing,
          InstallPhase.downloading => switch (fraction) {
            final fraction? => '${(fraction * 100).round()}%',
            null => formatBytes(bytesReceived),
          },
          InstallPhase.extracting => l10n.extracting,
          InstallPhase.done => l10n.done,
          InstallPhase.failed => error ?? '',
          InstallPhase.cancelled => l10n.cancelled,
        };

  final _clock = Stopwatch();
  Duration _sampledAt = Duration.zero;
  int _sampledBytes = 0;
  final Completer<bool> _done = Completer<bool>();

  /// Completes with whether this job succeeded once it finishes.
  Future<bool> get done => _done.future;

  void report(InstallProgress progress) {
    switch (progress.stage) {
      case InstallStage.fetchingInfo:
        phase = InstallPhase.preparing;
        fraction = null;
      case InstallStage.downloading:
        phase = InstallPhase.downloading;
        fraction = progress.download?.fraction;
        bytesReceived = progress.download?.bytesReceived ?? 0;
        totalBytes = progress.download?.totalBytes;
        _measureSpeed();
      case InstallStage.extracting:
        phase = InstallPhase.extracting;
        fraction = null;
        speed = null;
      case InstallStage.completed:
        fraction = 1;
    }
    notifyListeners();
  }

  void _measureSpeed() {
    _clock.start();
    final passed = _clock.elapsed - _sampledAt;
    if (passed < const Duration(seconds: 1)) return;
    final instant = (bytesReceived - _sampledBytes) * Duration.microsecondsPerSecond / passed.inMicroseconds;
    speed = speed == null ? instant : speed! * 0.7 + instant * 0.3;
    _sampledAt = _clock.elapsed;
    _sampledBytes = bytesReceived;
  }

  void _finish(InstallPhase result, {String? error, int? installedBytes}) {
    _clock.stop();
    phase = result;
    this.error = error;
    this.installedBytes = installedBytes;
    if (!_done.isCompleted) _done.complete(result == InstallPhase.done);
    notifyListeners();
  }

  void cancel() {
    cancelToken.cancel();
    notifyListeners();
  }
}

/// Running, waiting and recently finished downloads. A level is never downloaded twice at once, and every page shows
/// the same progress.
class InstallCenter extends ChangeNotifier {
  InstallCenter({required this.onStatus, void Function(String message)? onError, bool Function()? canStart})
    : onError = onError ?? onStatus,
      _canStartCheck = canStart;

  /// Downloads beyond this many wait for their turn.
  static const maxParallel = 3;

  static const _maxRecent = 30;

  final void Function(String message) onStatus;

  /// Failures, shown more prominently than [onStatus].
  final void Function(String message) onError;
  final bool Function()? _canStartCheck;
  LevelManager? manager;

  /// Whether new downloads are allowed right now (false while the app is closing to install an update).
  bool get canStart => _canStartCheck?.call() ?? true;

  final Map<int, InstallJob> _jobs = {};
  final Set<InstallJob> _runningJobs = {};
  final List<InstallJob> _recent = [];
  bool _disposed = false;

  InstallJob? jobFor(int levelId) => _jobs[levelId];

  /// How far the download of a level is (0-1); 0 if it isn't running.
  double fractionOf(int levelId) => _jobs[levelId]?.completed ?? 0;

  /// Running and waiting downloads, in the order they were started.
  Iterable<InstallJob> get jobs => _jobs.values;

  /// Downloads currently holding a slot (at most [maxParallel]).
  Iterable<InstallJob> get runningJobs => _runningJobs;

  /// Downloaded and failed levels of this session, newest first. A level started again leaves this list.
  List<InstallJob> get recent => List.unmodifiable(_recent);

  int get activeCount => _jobs.length;

  int get failedCount => _recent.where((job) => job.phase == InstallPhase.failed).length;

  /// Goes up whenever a download ends, so listeners can tell finished files from other changes.
  int finishedCount = 0;

  /// Goes up only when a download succeeds and writes into the library.
  int completedCount = 0;

  /// Downloads started since nothing was running, for the overall [progress].
  int _batchTotal = 0;

  /// Overall progress (0-1) of everything started since nothing was running.
  double get progress {
    if (_jobs.isEmpty || _batchTotal <= 0) return 1;
    final running = _jobs.values.fold(0.0, (sum, job) => sum + job.completed);
    return ((_batchTotal - _jobs.length + running) / _batchTotal).clamp(0.0, 1.0);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void clearRecent() {
    _recent.clear();
    _notify();
  }

  void cancelAll() {
    for (final job in _jobs.values.toList()) {
      job.cancel();
    }
  }

  int _running = 0;
  final _waiting = Queue<Completer<void>>();

  /// Waits until fewer than [maxParallel] downloads run. Every return needs a [_releaseSlot].
  Future<void> _takeSlot(CancelToken token) async {
    if (_running < maxParallel) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await Future.any([turn.future, token.whenCancelled]);
    if (token.isCancelled) {
      // Not in the queue anymore: the turn came at the same moment, so hand it on.
      if (!_waiting.remove(turn)) _releaseSlot();
      throw const OperationCancelledException();
    }
  }

  void _releaseSlot() => _waiting.isEmpty ? _running-- : _waiting.removeFirst().complete();

  /// Redraws download buttons after the library changes (delete, folder change).
  void refresh() => _notify();

  LevelInstallState stateOf(Level level) {
    final installed = manager?.library.get(level.id);
    if (installed != null) {
      final remoteFileId = level.fileId;
      final isLatest = remoteFileId == null || remoteFileId.toLowerCase() == installed.fileId.toLowerCase();
      return isLatest ? LevelInstallState.installed : LevelInstallState.updateAvailable;
    }
    return LevelDownloader.isTufCdnLink(level.dlLink)
        ? LevelInstallState.notInstalled
        : LevelInstallState.notDownloadable;
  }

  /// Downloads a level, into [parentFolder] of the library if given ('/'-separated).
  /// Returns true on success.
  /// With [quiet], a failure is only a status message (the caller sums up several downloads).
  Future<bool> install(Level level, {String? parentFolder, bool quiet = false}) async {
    final current = manager;
    if (_disposed || current == null || !canStart || _jobs.containsKey(level.id)) return false;

    final job = InstallJob(level, parentFolder: parentFolder, isUpdate: current.library.get(level.id) != null);
    if (_jobs.isEmpty) _batchTotal = 0;
    _batchTotal++;
    _jobs[level.id] = job;
    _recent.removeWhere((old) => old.levelId == level.id);
    _notify();

    void fail(String reason, String status) {
      job._finish(InstallPhase.failed, error: reason);
      if (!_disposed) (quiet ? onStatus : onError)(status);
    }

    try {
      await _takeSlot(job.cancelToken);
      _runningJobs.add(job);
      _notify();
      try {
        final installed = await current.install(
          level,
          onProgress: job.report,
          cancelToken: job.cancelToken,
          parentFolder: parentFolder,
        );
        job._finish(InstallPhase.done, installedBytes: installed.sizeBytes);
      } finally {
        _runningJobs.remove(job);
        _releaseSlot();
      }
      if (!_disposed) onStatus(l10n.downloadedSong(level.song));
      return true;
    } on OperationCancelledException {
      job._finish(InstallPhase.cancelled);
      if (!_disposed) onStatus(l10n.downloadCancelled(level.song));
    } on LevelNotDownloadableException catch (e) {
      final link = e.alternativeLink;
      final text = link == null ? e.toString() : l10n.tryThisLinkInstead(e, link);
      fail(text, text);
    } on TufApiException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on FileSystemException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on FormatException catch (e) {
      fail(e.message, l10n.downloadFailed(level.song, e.message));
    } on Object catch (e) {
      // Anything else (a broken zip, ...) must show up as a failed download too, not just disappear.
      fail('$e', l10n.downloadFailed(level.song, '$e'));
    } finally {
      _jobs.remove(level.id);
      finishedCount++;
      if (job.phase == InstallPhase.done) {
        completedCount++;
      } else if (job.phase == InstallPhase.cancelled && _batchTotal > 0) {
        // Cancelled jobs must not count as 100% completed in the batch progress.
        _batchTotal--;
      }
      // The user knows about downloads they cancelled.
      if (job.phase != InstallPhase.cancelled) {
        _recent.insert(0, job);
        if (_recent.length > _maxRecent) _recent.removeLast();
      }
      _notify();
    }
    return false;
  }

  /// Starts a failed download again, into the same folder.
  Future<bool> retry(InstallJob job) => install(job.level, parentFolder: job.parentFolder);

  /// Retries every failed download in [recent].
  Future<void> retryFailed() async {
    final failed = _recent.where((job) => job.phase == InstallPhase.failed).toList();
    if (failed.isEmpty) return;
    final several = failed.length > 1;
    await Future.wait([for (final job in failed) install(job.level, parentFolder: job.parentFolder, quiet: several)]);
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAll();
    super.dispose();
  }
}

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}
