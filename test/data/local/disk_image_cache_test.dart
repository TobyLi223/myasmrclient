import 'dart:io';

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
}
