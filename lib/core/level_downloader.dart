import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'l10n.dart';
import 'tuf_api_client.dart';

class DownloadProgress {
  const DownloadProgress(this.bytesReceived, this.totalBytes);

  final int bytesReceived;
  final int? totalBytes;

  double? get fraction => (totalBytes ?? 0) > 0 ? (bytesReceived / totalBytes!).clamp(0.0, 1.0) : null;
}

class OperationCancelledException implements Exception {
  const OperationCancelledException();

  @override
  String toString() => l10n.cancelled;
}

class CancelToken {
  bool _cancelled = false;
  final Completer<void> _whenCancelled = Completer<void>();

  bool get isCancelled => _cancelled;

  /// Completes as soon as the token is cancelled, so even a stalled download can stop right away.
  Future<void> get whenCancelled => _whenCancelled.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _whenCancelled.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const OperationCancelledException();
  }
}

class LevelDownloader {
  LevelDownloader(this._api, {this.retryDelay = const Duration(milliseconds: 500)});

  static const _reportInterval = Duration(milliseconds: 100);

  /// Flushes buffered chunks to disk once this much has accumulated, capping memory per download.
  static const _writeBufferBytes = 256 * 1024;

  static const _maxAttempts = 3;

  /// A download that receives no data for this long is treated as stalled and fails.
  static const idleTimeout = Duration(seconds: 30);

  final TufApiClient _api;
  final Duration retryDelay;

  /// Whether the link is a zip on the TUF CDN. External links (Google Drive etc.) can't be downloaded directly.
  static bool isTufCdnLink(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    return host == 'cdn.tuforums.com' || (host == 'api.tuforums.com' && uri.path.toLowerCase().startsWith('/cdn/'));
  }

  /// Downloads [url] to [destinationPath]. Writes to a ".part" file first and moves it into place only when complete.
  Future<void> download(
    String url,
    String destinationPath, {
    void Function(DownloadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();

    final partFile = File('$destinationPath.part');
    var received = 0;
    int? total;
    String? resumeValidator;
    var canResume = false;
    var completed = false;

    try {
      for (var attempt = 0; attempt < _maxAttempts; attempt++) {
        cancelToken?.throwIfCancelled();
        final resuming = received > 0 && canResume && resumeValidator != null;
        final headers = <String, String>{
          // Ask for raw bytes so proxies don't recompress zips/exes and strip Content-Length.
          'Accept-Encoding': 'identity',
          if (resuming) ...{'Range': 'bytes=$received-', 'If-Range': resumeValidator},
        };

        try {
          final response = await _openCancellable(url, headers, cancelToken);
          final isPartial = resuming && response.statusCode == 206;
          if (isPartial) {
            total ??=
                _totalFromContentRange(response.headers['content-range']) ??
                (response.contentLength != null ? received + response.contentLength! : null);
          } else {
            received = 0;
            total = response.contentLength;
            final acceptRanges = response.headers['accept-ranges']?.toLowerCase() ?? '';
            resumeValidator = response.headers['etag'] ?? response.headers['last-modified'];
            canResume = acceptRanges.contains('bytes') && resumeValidator != null;
          }

          onProgress?.call(DownloadProgress(received, total));
          received = await _writeStream(
            response.stream,
            partFile,
            append: isPartial,
            initialReceived: received,
            total: total,
            onProgress: onProgress,
            cancelToken: cancelToken,
          );

          if (total != null && received != total) {
            throw TufApiException(l10n.theDownloadWasInterruptedBytes(received, total));
          }

          onProgress?.call(DownloadProgress(received, total));
          await partFile.rename(destinationPath);
          completed = true;
          return;
        } on TufApiException catch (e) {
          if (e.statusCode == 416 && resuming) {
            // Range no longer valid (file changed or partial file out of bounds); restart from byte 0.
            received = 0;
            total = null;
            canResume = false;
            resumeValidator = null;
            if (attempt + 1 < _maxAttempts) continue;
          }
          if (!_isRetryable(e) || attempt + 1 >= _maxAttempts) rethrow;
          await _waitRetry(retryDelay * (attempt + 1), cancelToken);
        }
      }
    } finally {
      if (!completed) {
        try {
          await partFile.delete();
        } on FileSystemException {
          // Already gone.
        }
      }
    }
  }

  /// Opens the HTTP response while reacting to [cancelToken] immediately and draining late responses.
  Future<http.StreamedResponse> _openCancellable(
    String url,
    Map<String, String> headers,
    CancelToken? cancelToken,
  ) async {
    final request = _api.openDownload(url, headers: headers);
    if (cancelToken == null) return request;

    var abandoned = false;
    unawaited(
      request.then((response) {
        if (abandoned) unawaited(response.stream.drain<void>().catchError((Object _) {}));
      }, onError: (Object _) {}),
    );

    try {
      return await Future.any([
        request,
        cancelToken.whenCancelled.then<http.StreamedResponse>((_) => throw const OperationCancelledException()),
      ]);
    } catch (_) {
      abandoned = true;
      rethrow;
    }
  }

  /// Streams [stream] into [partFile] with bounded memory backpressure.
  Future<int> _writeStream(
    Stream<List<int>> stream,
    File partFile, {
    required bool append,
    required int initialReceived,
    required int? total,
    required void Function(DownloadProgress progress)? onProgress,
    required CancelToken? cancelToken,
  }) async {
    final raf = await partFile.open(mode: append ? FileMode.writeOnlyAppend : FileMode.write);
    final buffer = BytesBuilder(copy: false);
    var received = initialReceived;
    var lastReport = DateTime.now();
    Future<void>? flushing;
    final finished = Completer<void>();

    late final StreamSubscription<List<int>> subscription;

    void flush() {
      final data = buffer.takeBytes();
      if (data.isEmpty) {
        subscription.resume();
        return;
      }
      flushing = raf
          .writeFrom(data)
          .then(
            (_) {
              flushing = null;
              if (!finished.isCompleted) subscription.resume();
            },
            onError: (Object error, StackTrace stack) {
              flushing = null;
              if (!finished.isCompleted) finished.completeError(error, stack);
            },
          );
    }

    // Read while data arrives; pause the stream while flushing so memory stays bounded even on slow disks,
    // and cancel the subscription on cancel or after a quiet period.
    subscription = stream
        .timeout(idleTimeout)
        .listen(
          (chunk) {
            buffer.add(chunk);
            received += chunk.length;
            final now = DateTime.now();
            if (now.difference(lastReport) >= _reportInterval) {
              lastReport = now;
              onProgress?.call(DownloadProgress(received, total));
            }
            if (buffer.length >= _writeBufferBytes && flushing == null) {
              subscription.pause();
              flush();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!finished.isCompleted) finished.completeError(error, stack);
          },
          onDone: () async {
            try {
              await flushing;
              final tail = buffer.takeBytes();
              if (tail.isNotEmpty) await raf.writeFrom(tail);
              if (!finished.isCompleted) finished.complete();
            } catch (error, stack) {
              if (!finished.isCompleted) finished.completeError(error, stack);
            }
          },
          cancelOnError: true,
        );

    unawaited(
      cancelToken?.whenCancelled.then((_) {
        if (!finished.isCompleted) finished.completeError(const OperationCancelledException());
      }),
    );

    try {
      await finished.future;
      return received;
    } on TimeoutException {
      throw TufApiException(l10n.theDownloadStalledFor(idleTimeout.inSeconds));
    } on http.ClientException catch (e) {
      throw TufApiException(l10n.theDownloadWasInterrupted(e.message));
    } finally {
      await subscription.cancel();
      try {
        await flushing;
      } catch (_) {
        // Error was already reported or superseded by cancellation.
      }
      try {
        await raf.close();
      } on FileSystemException {
        // Ensure cleanup of the .part file still runs.
      }
    }
  }

  static bool _isRetryable(TufApiException error) {
    final code = error.statusCode;
    return code == null || code == 408 || code == 429 || (code >= 500 && code < 600);
  }

  static int? _totalFromContentRange(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  static Future<void> _waitRetry(Duration delay, CancelToken? cancelToken) async {
    if (cancelToken == null) {
      await Future<void>.delayed(delay);
      return;
    }
    await Future.any([
      Future<void>.delayed(delay),
      cancelToken.whenCancelled.then<void>((_) => throw const OperationCancelledException()),
    ]);
    cancelToken.throwIfCancelled();
  }
}
