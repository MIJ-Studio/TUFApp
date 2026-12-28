import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tufapp/core/level_library.dart';
import 'package:tufapp/core/level_manager.dart';
import 'package:tufapp/core/level_sizes.dart';
import 'package:tufapp/core/models/level.dart';
import 'package:tufapp/core/models/search_models.dart';
import 'package:tufapp/core/tuf_api_client.dart';

void main() {
  test('cdnData에서 zip 크기를 읽는다 (originalZip, 없으면 originalArchive)', () {
    expect(
      CdnLevelMetadata.fromJson({
        'originalZip': {'size': 130188836},
        'originalArchive': {'size': 1},
      }).archiveBytes,
      130188836,
    );
    expect(
      CdnLevelMetadata.fromJson({
        'originalArchive': {'size': 42},
      }).archiveBytes,
      42,
    );
    expect(CdnLevelMetadata.fromJson({}).archiveBytes, isNull);
  });

  test('같은 파일은 한 번만 묻고, 동시에 4개까지만 묻는다', () async {
    var running = 0;
    var peak = 0;
    final asked = <String>[];
    final gate = Completer<void>();
    final client = MockClient((request) async {
      asked.add(request.url.path);
      running++;
      peak = running > peak ? running : peak;
      await gate.future;
      running--;
      final id = int.parse(request.url.pathSegments[3]);
      return http.Response(
        jsonEncode({
          'metadata': {
            'originalZip': {'size': id * 1000},
          },
        }),
        200,
      );
    });
    final sizes = LevelSizes(TufApiClient(client: client));
    Level level(int id) => Level(id: id, song: 's', artist: 'a', creator: 'c', fileId: 'f$id');

    final results = [for (var id = 1; id <= 6; id++) sizes.resolve(level(id)), sizes.resolve(level(1))];
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(peak, 4, reason: '한꺼번에 몰리지 않는다');
    gate.complete();

    expect(await Future.wait(results), [1000, 2000, 3000, 4000, 5000, 6000, 1000]);
    expect(asked, hasLength(6), reason: '같은 레벨은 한 번만 묻는다');
    expect(sizes.peek(level(3)), 3000);
    await sizes.resolve(level(3));
    expect(asked, hasLength(6), reason: '알아 둔 크기는 다시 묻지 않는다');
  });

  test('카드가 미리 받은 CDN 메타데이터를 다운로드가 재사용한다', () async {
    var cdnCalls = 0;
    final zip = ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile('other.adofai', 100, List.filled(100, 65)))
        ..addFile(ArchiveFile('target.adofai', 2, utf8.encode('{}'))),
    );
    final api = TufApiClient(
      client: MockClient((request) async {
        if (request.url.host == 'cdn.tuforums.com') return http.Response.bytes(zip, 200);
        if (request.url.path.endsWith('/cdnData')) {
          cdnCalls++;
          return http.Response(
            jsonEncode({
              'metadata': {
                'targetLevelRelativePath': 'wrap/target.adofai',
                'originalZip': {'size': zip.length},
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.close);

    final root = await Directory.systemTemp.createTemp('tufapp_sizes_cache_');
    addTearDown(() => root.delete(recursive: true));
    final sizes = LevelSizes(api);
    const level = Level(id: 9, song: 'S', artist: 'A', fileId: 'f9', dlLink: 'https://cdn.tuforums.com/9.zip');

    expect(await sizes.resolve(level), zip.length);
    expect(sizes.isResolved(level), isTrue);
    expect(cdnCalls, 1);

    final manager = LevelManager(api, await LevelLibrary.open(root.path), metadataCache: sizes);
    final installed = await manager.install(level);
    expect(installed.mainChartPath, 'target.adofai');
    expect(cdnCalls, 1, reason: '이미 받아 둔 메타데이터를 다시 요청하지 않는다');
  });
}
