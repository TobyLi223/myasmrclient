import 'package:asmr_client/features/player/subtitle_request_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'reuses a successful subtitle request after the view is reopened',
    () async {
      final cache = SubtitleRequestCache();
      var requests = 0;
      Future<String> load() async {
        requests++;
        return 'subtitle text';
      }

      expect(await cache.load('subtitle-url', load), 'subtitle text');
      expect(await cache.load('subtitle-url', load), 'subtitle text');
      expect(requests, 1);
    },
  );

  test('evicts a failed subtitle request so the user can retry', () async {
    final cache = SubtitleRequestCache();
    var requests = 0;
    Future<String> load() async {
      requests++;
      if (requests == 1) throw StateError('temporary network failure');
      return 'recovered subtitle';
    }

    await expectLater(cache.load('subtitle-url', load), throwsStateError);
    expect(await cache.load('subtitle-url', load), 'recovered subtitle');
    expect(requests, 2);
  });
}
