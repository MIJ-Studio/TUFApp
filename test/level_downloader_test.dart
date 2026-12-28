import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tufapp/core/level_downloader.dart';
import 'package:tufapp/core/tuf_api_client.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tufapp_downloader_test_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('진행률은 0~1 사이로 제한된다', () {
    expect(const DownloadProgress(150, 100).fraction, 1.0);
    expect(const DownloadProgress(0, 100).fraction, 0.0);
    expect(const DownloadProgress(50, null).fraction, isNull);
  });

  test('서버 응답을 기다리는 중에 취소해도 바로 끝나고, 늦게 온 응답은 정리한다', () async {
    final open = Completer<http.StreamedResponse>();
    var drained = false;
    final client = MockClient.streaming((request, body) => open.future);
    final downloader = LevelDownloader(TufApiClient(client: client), retryDelay: Duration.zero);
    final cancel = CancelToken();

    final download = downloader.download(
      'https://cdn.tuforums.com/a.zip',
      p.join(dir.path, 'a.zip'),
      cancelToken: cancel,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    cancel.cancel();

    await expectLater(download.timeout(const Duration(seconds: 2)), throwsA(isA<OperationCancelledException>()));

    final controller = StreamController<List<int>>(onListen: () => drained = true);
    controller.close();
    open.complete(http.StreamedResponse(controller.stream, 200, contentLength: 10));
    await Future<void>.delayed(Duration.zero);
    expect(drained, isTrue);
  });

  test('압축 없이 원본 그대로 요청하고, 일시적 503 오류는 재시도한다', () async {
    var attempts = 0;
    String? acceptEncoding;
    final body = Uint8List.fromList(List.generate(600 * 1024, (i) => i & 0xFF));
    final client = MockClient.streaming((request, _) async {
      attempts++;
      acceptEncoding = request.headers['accept-encoding'];
      if (attempts == 1) return http.StreamedResponse(const Stream.empty(), 503);
      return http.StreamedResponse(
        Stream.fromIterable([body.sublist(0, 300 * 1024), body.sublist(300 * 1024)]),
        200,
        contentLength: body.length,
      );
    });
    final downloader = LevelDownloader(TufApiClient(client: client), retryDelay: Duration.zero);
    final dest = p.join(dir.path, 'big.zip');

    await downloader.download('https://cdn.tuforums.com/big.zip', dest);
    expect(attempts, 2);
    expect(acceptEncoding, 'identity');
    expect(File(dest).readAsBytesSync(), body);
    expect(File('$dest.part').existsSync(), isFalse);
  });

  test('중간에 끊기면 Range 이어받기로 남은 바이트만 이어서 받는다', () async {
    final full = Uint8List.fromList(List.generate(1024, (i) => i & 0xFF));
    final ranges = <String?>[];
    final client = MockClient.streaming((request, _) async {
      ranges.add(request.headers['range']);
      if (ranges.length == 1) {
        return http.StreamedResponse(
          Stream.value(full.sublist(0, 400)),
          200,
          contentLength: full.length,
          headers: {'accept-ranges': 'bytes', 'etag': '"v1"'},
        );
      }
      expect(request.headers['if-range'], '"v1"');
      return http.StreamedResponse(
        Stream.value(full.sublist(400)),
        206,
        contentLength: full.length - 400,
        headers: {'content-range': 'bytes 400-1023/1024'},
      );
    });
    final downloader = LevelDownloader(TufApiClient(client: client), retryDelay: Duration.zero);
    final dest = p.join(dir.path, 'resumed.zip');

    await downloader.download('https://cdn.tuforums.com/resumed.zip', dest);
    expect(ranges, [null, 'bytes=400-']);
    expect(File(dest).readAsBytesSync(), full);
  });

  test('404 같은 클라이언트 오류는 재시도하지 않는다', () async {
    var attempts = 0;
    final client = MockClient((_) async {
      attempts++;
      return http.Response('', 404);
    });
    final downloader = LevelDownloader(TufApiClient(client: client), retryDelay: Duration.zero);

    await expectLater(
      downloader.download('https://cdn.tuforums.com/missing.zip', p.join(dir.path, 'missing.zip')),
      throwsA(isA<TufApiException>().having((e) => e.statusCode, 'statusCode', 404)),
    );
    expect(attempts, 1);
  });
}
