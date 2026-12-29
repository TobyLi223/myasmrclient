import 'dart:io';

import 'package:asmr_client/features/player/player_subtitle_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('rejects a local subtitle larger than the 8 MB limit', () async {
    final directory = await Directory.systemTemp.createTemp(
      'player-subtitle-limit',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}${Platform.pathSeparator}large.txt');
    await file.writeAsBytes(List<int>.filled(8 * 1024 * 1024 + 1, 65));

    await expectLater(
      loadPlayerSubtitle(
        file.uri.toString(),
        sourceKey: 'eara',
        headersForMedia: (sourceKey, uri) async => const {},
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'loads display text and timed cues from the same subtitle response',
    () async {
      var requests = 0;
      final document = await loadPlayerSubtitleDocument(
        'https://media.example/caption',
        sourceKey: 'asmr-one',
        fileName: 'caption.vtt',
        headersForMedia: (sourceKey, uri) async => const {},
        client: MockClient((_) async {
          requests++;
          return http.Response(
            'WEBVTT\n\n00:00:02.250 --> 00:00:04.000\nFirst line',
            200,
            headers: {'content-type': 'text/vtt'},
          );
        }),
      );

      expect(document.text, 'First line');
      expect(document.cues, hasLength(1));
      expect(
        document.cues.single.position,
        const Duration(seconds: 2, milliseconds: 250),
      );
      expect(document.cues.single.text, 'First line');
      expect(requests, 1);
    },
  );

  test(
    'loads an authenticated subtitle using the current source headers',
    () async {
      final requests = <String>[];
      final content = await loadPlayerSubtitle(
        'https://api.asmr.one/api/media/subtitle.lrc',
        sourceKey: 'asmr-one',
        headersForMedia: (sourceKey, uri) async {
          expect(sourceKey, 'asmr-one');
          expect(uri.path, '/api/media/subtitle.lrc');
          return const {'authorization': 'Bearer subtitle-token'};
        },
        client: MockClient((request) async {
          requests.add(request.headers['authorization'] ?? '');
          return http.Response('00:01.000 --> 00:02.000\nHello', 200);
        }),
      );

      expect(requests, ['Bearer subtitle-token']);
      expect(content, '00:01.000 --> 00:02.000\nHello');
    },
  );

  test(
    'uses the network folder filename to decode extensionless subtitle URLs',
    () async {
      final content = await loadPlayerSubtitle(
        'https://api.asmr.one/api/media/stream/caption-hash',
        sourceKey: 'asmr-one',
        fileName: '01 Voice.mp3.vtt',
        headersForMedia: (sourceKey, uri) async => const {},
        client: MockClient(
          (_) async => http.Response(
            'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nCaption text',
            200,
            headers: {'content-type': 'application/octet-stream'},
          ),
        ),
      );

      expect(content, 'Caption text');
    },
  );

  test('does not forward subtitle credentials to another origin', () async {
    final requests = <http.Request>[];
    final content = await loadPlayerSubtitle(
      'https://api.asmr.one/api/media/subtitle.lrc',
      sourceKey: 'asmr-one',
      headersForMedia: (sourceKey, uri) async => uri.host == 'api.asmr.one'
          ? const {'authorization': 'Bearer subtitle-token'}
          : const {},
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'api.asmr.one') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://cdn.example.test/subtitle.lrc'},
          );
        }
        return http.Response('line one', 200);
      }),
    );

    expect(requests, hasLength(2));
    expect(requests.first.headers['authorization'], 'Bearer subtitle-token');
    expect(requests.last.headers.containsKey('authorization'), isFalse);
    expect(content, 'line one');
  });

  test('does not forward source Referer to another subtitle origin', () async {
    final requests = <http.Request>[];
    final content = await loadPlayerSubtitle(
      'https://v.weeab0o.xyz/subtitle.lrc',
      sourceKey: 'japanese-asmr',
      headersForMedia: (sourceKey, uri) async => const {},
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'v.weeab0o.xyz') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://cdn.example.test/subtitle.lrc'},
          );
        }
        return http.Response('line one', 200);
      }),
    );

    expect(requests, hasLength(2));
    expect(requests.first.headers['referer'], 'https://japaneseasmr.com/');
    expect(requests.last.headers.containsKey('referer'), isFalse);
    expect(content, 'line one');
  });
}
