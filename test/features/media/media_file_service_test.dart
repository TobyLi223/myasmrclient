import 'dart:io';

import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/features/media/media_file_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'forwards JapaneseASMR Referer to document downloads for that source',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('', 403);
      });

      await expectLater(
        downloadMediaFile(_track, sourceKey: 'japanese-asmr', client: client),
        throwsA(isA<HttpException>()),
      );

      expect(requests, hasLength(1));
      expect(requests.single.headers['referer'], 'https://japaneseasmr.com/');
      client.close();
    },
  );

  test(
    'does not send JapaneseASMR Referer to Eara document downloads',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('', 403);
      });

      await expectLater(
        downloadMediaFile(_track, sourceKey: 'eara', client: client),
        throwsA(isA<HttpException>()),
      );

      expect(requests, hasLength(1));
      expect(requests.single.headers.containsKey('referer'), isFalse);
      client.close();
    },
  );
}

const _track = TrackNode(
  trackKey: 'document',
  parentKey: null,
  title: 'readme.txt',
  type: 'text/plain',
  streamUrl: 'https://v.weeab0o.xyz/readme.txt',
  sortOrder: 0,
);
