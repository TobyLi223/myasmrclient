import 'dart:io';

import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/data/local/disk_image_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('disk-image-cache-test');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'drops authorization and cookies after a cross-origin redirect',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'api.asmr.one') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://cdn.example.test/cover.jpg'},
          );
        }
        return http.Response.bytes([1, 2, 3], 200);
      });
      final cache = DiskImageCache(
        directory: directory,
        client: client,
        maxBytes: 32,
      );

      await cache.getFile(
        Uri.parse('https://api.asmr.one/cover'),
        sourceKey: 'asmr-one',
        headers: const {
          'authorization': 'Bearer private-token',
          'cookie': 'session=private',
        },
      );

      expect(requests, hasLength(2));
      expect(requests.first.headers['authorization'], 'Bearer private-token');
      expect(requests.last.headers.containsKey('authorization'), isFalse);
      expect(requests.last.headers.containsKey('cookie'), isFalse);
      client.close();
    },
  );

  test('keeps the managed image files under the configured byte cap', () async {
    final client = MockClient(
      (_) async => http.Response.bytes([1, 2, 3, 4], 200),
    );
    final cache = DiskImageCache(
      directory: directory,
      client: client,
      maxBytes: 5,
    );

    await cache.getFile(Uri.parse('https://cdn.example.test/one.jpg'));
    await cache.getFile(Uri.parse('https://cdn.example.test/two.jpg'));

    expect(cache.maxBytes, 5);
    expect(await cache.totalSizeBytes(), lessThanOrEqualTo(5));
    client.close();
  });

  test(
    'clears managed images and applies a smaller limit immediately',
    () async {
      final client = MockClient(
        (_) async => http.Response.bytes([1, 2, 3, 4], 200),
      );
      final cache = DiskImageCache(
        directory: directory,
        client: client,
        maxBytes: 16,
      );
      await cache.getFile(Uri.parse('https://cdn.example.test/one.jpg'));
      await cache.getFile(Uri.parse('https://cdn.example.test/two.jpg'));

      await cache.setMaxBytes(5);
      expect(await cache.totalSizeBytes(), lessThanOrEqualTo(5));
      expect(await cache.clear(), 1);
      expect(await cache.totalSizeBytes(), 0);
      client.close();
    },
  );

  test('does not send credentials for an Eara image URL', () async {
    http.Request? sent;
    final client = MockClient((request) async {
      sent = request;
      return http.Response.bytes([1], 200);
    });
    final cache = DiskImageCache(
      directory: directory,
      client: client,
      maxBytes: 8,
    );

    await cache.getFile(
      Uri.parse('https://eara-cdn.example.test/cover.jpg'),
      sourceKey: 'eara',
      headers: const {'authorization': 'Bearer unrelated'},
    );

    expect(sent!.headers.containsKey('authorization'), isFalse);
    client.close();
  });

  test(
    'sends the source-scoped Referer for an Eara shared CDN image',
    () async {
      http.Request? sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response.bytes([1, 2, 3], 200);
      });
      final cache = DiskImageCache(directory: directory, client: client);

      await cache.getFile(
        Uri.parse('https://pic.weeabo0.xyz/RJ01784736_img_main.jpg'),
        sourceKey: 'eara',
      );

      expect(sent!.headers['referer'], 'https://japaneseasmr.com/');
      client.close();
    },
  );

  test(
    'samples cache hits and records download phases without miss noise',
    () async {
      final client = MockClient(
        (_) async => http.Response.bytes([1, 2, 3, 4], 200),
      );
      final logs = DeveloperLogService();
      final cache = DiskImageCache(directory: directory, client: client)
        ..developerLogs = logs;
      final uri = Uri.parse('https://cdn.example.test/cover.jpg');

      await cache.getFile(uri);
      for (var index = 0; index < 65; index++) {
        await cache.getFile(uri);
      }

      final messages = logs.entries.map((entry) => entry.message).toList();
      final hitSamples = messages
          .where((message) => message.contains('封面缓存命中抽样'))
          .toList();
      final writeMessages = messages
          .where((message) => message.contains('封面缓存写入'))
          .toList();

      expect(hitSamples, hasLength(3));
      expect(
        hitSamples.map(
          (message) => RegExp(r'hitCount=\d+').firstMatch(message)![0],
        ),
        containsAll(['hitCount=1', 'hitCount=32', 'hitCount=64']),
      );
      expect(writeMessages, hasLength(1));
      expect(writeMessages.single, contains('totalElapsedMs='));
      expect(writeMessages.single, contains('responseWaitMs='));
      expect(writeMessages.single, contains('responseStreamMs='));
      expect(writeMessages.single, contains('flushCloseMs='));
      expect(writeMessages.single, contains('finalizeMs='));
      expect(writeMessages.single, contains('trimMs='));
      expect(messages.any((message) => message.contains('封面缓存未命中')), isFalse);
      expect(
        hitSamples.first.split('cacheId=').last.split(' ').first,
        writeMessages.single.split('cacheId=').last.split(' ').first,
      );
      client.close();
    },
  );
}
