@Tags(['network'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tufapp/core/difficulty_frame_art.dart';

/// Finds the frame images on the real tuforums.com. Needs the network; skip with `--exclude-tags network`.
void main() {
  test('tuforums.com에서 난이도 프레임 9장을 찾고, 그림을 받을 수 있다', () async {
    final dir = await Directory.systemTemp.createTemp('tufapp_frames_live_');
    final client = http.Client();
    try {
      final frames = await DifficultyFrameArt.forTesting(client: client, directory: dir).frames();
      expect(frames.keys.toSet(), {'p-wf', 'p-pp', 'p-wfpp', 'g-wf', 'g-pp', 'g-wfpp', 'u-wf', 'u-pp', 'u-wfpp'});
      final response = await client.get(Uri.parse(frames['g-pp']!.url));
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], 'image/png');
    } finally {
      client.close();
      await dir.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
