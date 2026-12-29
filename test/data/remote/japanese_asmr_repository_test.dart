import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/data/remote/app_http_client.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String _fixture(String name) =>
    File('test/fixtures/japanese_asmr_$name.html').readAsStringSync();

http.Response _html(String body, {int statusCode = 200}) => http.Response.bytes(
  utf8.encode(body),
  statusCode,
  headers: {'content-type': 'text/html'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fetches each public HTML resource without following asset links',
    () async {
      final requests = <Uri>[];
      final repo = JapaneseAsmrRepository(
        client: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.followRedirects, isFalse);
          expect(request.headers['cookie'], isNull);
          expect(request.headers['authorization'], isNull);
          requests.add(request.url);
          return _html(switch (request.url.path) {
            '/' || '/tag/girl/' || '/tag/girl/page/2/' => _fixture('archive'),
            '/153115/' => _fixture('detail_new'),
            '/tags/' => _fixture('tag_directory'),
            _ => throw StateError('Unexpected public path'),
          });
        }),
      );

      final page = await repo.fetchPage(
        pageUri: japaneseAsmrHomeUri.resolve('/tag/girl/'),
      );
      expect(page.items.first.rj, 'RJ01794071');
      await repo.fetchPage(pageUri: page.nextPage);
      await repo.fetchPage(
        pageUri: japaneseAsmrHomeUri.replace(queryParameters: {'s': '耳かき'}),
      );
      final detail = await repo.fetchDetail('153115');
      expect(detail.description, contains('夜の物語。'));
      final tags = await repo.fetchTagDirectory();
      expect(tags.map((tag) => tag.label), contains('全年齢'));

      expect(requests, [
        Uri.parse('https://japaneseasmr.com/tag/girl/'),
        Uri.parse('https://japaneseasmr.com/tag/girl/page/2/'),
        Uri.parse('https://japaneseasmr.com/?s=%E8%80%B3%E3%81%8B%E3%81%8D'),
        Uri.parse('https://japaneseasmr.com/153115/'),
        Uri.parse('https://japaneseasmr.com/tags/'),
      ]);
    },
  );

  test('submits a comment once with the Japanese ASMR form fields', () async {
    final requests = <http.BaseRequest>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return _html(_fixture('detail_new'));
        return http.Response(
          '',
          302,
          headers: {'location': 'https://japaneseasmr.com/153115/#comment-12'},
        );
      }),
    );

    await repo.submitComment(
      postId: '153115',
      author: '留言者 & 朋友',
      comment: '音声がとても良かったです。',
    );

    expect(requests.map((request) => request.method), ['GET', 'POST']);
    final post = requests.last as http.Request;
    expect(
      post.url,
      Uri.parse('https://japaneseasmr.com/wp-comments-post.php'),
    );
    expect(post.followRedirects, isFalse);
    expect(
      post.headers['content-type'],
      contains('application/x-www-form-urlencoded'),
    );
    expect(post.bodyFields, {
      'comment': '音声がとても良かったです。',
      'author': '留言者 & 朋友',
      'comment_post_ID': '153115',
      'comment_parent': '0',
    });
    expect(post.headers['referer'], 'https://japaneseasmr.com/153115/');
  });

  test('does not retry a comment POST when Cloudflare challenges it', () async {
    final requests = <http.BaseRequest>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return _html(_fixture('detail_new'));
        return http.Response(
          'challenge',
          403,
          headers: {'cf-mitigated': 'challenge'},
        );
      }),
      verifyChallenge: (_) async => true,
    );

    await expectLater(
      repo.submitComment(postId: '153115', comment: 'A comment'),
      throwsA(isA<JapaneseAsmrCommentSubmissionException>()),
    );

    expect(requests.map((request) => request.method), ['GET', 'POST']);
  });

  test('rejects an off-site comment redirect without retrying', () async {
    final requests = <http.BaseRequest>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return _html(_fixture('detail_new'));
        return http.Response(
          '',
          302,
          headers: {'location': 'https://attacker.example/153115/#comment-12'},
        );
      }),
    );

    await expectLater(
      repo.submitComment(postId: '153115', comment: 'A comment'),
      throwsA(isA<JapaneseAsmrCommentSubmissionException>()),
    );

    expect(requests.map((request) => request.method), ['GET', 'POST']);
  });

  test('cancels a timed-out comment POST without repeating it', () async {
    final requests = <http.BaseRequest>[];
    var abortTriggered = false;
    final detailHtml = _fixture('detail_new');
    final repo = JapaneseAsmrRepository(
      timeout: const Duration(milliseconds: 100),
      client: MockClient.streaming((request, bodyStream) async {
        requests.add(request);
        await bodyStream.toBytes();
        if (request.method == 'GET') {
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(detailHtml)),
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        final abortable = request as http.AbortableRequest;
        await abortable.abortTrigger;
        abortTriggered = true;
        throw http.RequestAbortedException(request.url);
      }),
    );

    await expectLater(
      repo.submitComment(postId: '153115', comment: 'A comment'),
      throwsA(isA<JapaneseAsmrCommentSubmissionException>()),
    );

    expect(abortTriggered, isTrue);
    expect(requests.map((request) => request.method), ['GET', 'POST']);
  });

  test('rejects invalid comment input before making a request', () async {
    var requests = 0;
    final repo = JapaneseAsmrRepository(
      client: MockClient((_) async {
        requests++;
        return _html(_fixture('detail_new'));
      }),
    );

    await expectLater(
      repo.submitComment(postId: '153115', comment: '   '),
      throwsArgumentError,
    );
    await expectLater(
      repo.submitComment(postId: '../other', comment: 'Valid comment'),
      throwsArgumentError,
    );
    expect(requests, 0);
  });

  test('resolves an HLS master playlist through its media playlist', () async {
    final requests = <http.Request>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request);
        expect(request.followRedirects, isFalse);
        expect(request.headers['referer'], 'https://japaneseasmr.com/');
        return http.Response(
          switch (request.url.path) {
            '/audio/master.m3u8' =>
              '#EXTM3U\n'
                  '#EXT-X-VERSION:3\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=128000\n'
                  'quality/audio.m3u8\n',
            '/audio/quality/audio.m3u8' =>
              '#EXTM3U\n'
                  '#EXT-X-TARGETDURATION:3\n'
                  '#EXTINF:1.25,\n'
                  'segment-1.ts\n'
                  '#EXTINF:2.75,\n'
                  'segment-2.ts\n'
                  '#EXT-X-ENDLIST\n',
            _ => throw StateError('Unexpected playlist URL ${request.url}'),
          },
          200,
          headers: {'content-type': 'application/vnd.apple.mpegurl'},
        );
      }),
    );
    const entry = JapaneseAsmrEntry(
      postId: '153115',
      title: 'HLS work',
      audioUrl: 'https://v.weeab0o.xyz/audio/master.m3u8',
    );

    final duration = await repo.resolveAudioDuration(entry);

    expect(duration, const Duration(seconds: 4));
    expect(requests.map((request) => request.url), [
      Uri.parse('https://v.weeab0o.xyz/audio/master.m3u8'),
      Uri.parse('https://v.weeab0o.xyz/audio/quality/audio.m3u8'),
    ]);
  });

  test('uses the Android Japanese ASMR media verification channel', () async {
    const playlist = '#EXTM3U\n#EXTINF:10.001,\nsegment.ts\n#EXT-X-ENDLIST\n';
    final calls = <MethodCall>[];
    final cancelled = Completer<void>();
    var playlistRead = false;
    Object? nextPlaylistChunk() {
      if (playlistRead) return null;
      playlistRead = true;
      return Uint8List.fromList(utf8.encode(playlist));
    }

    final repo = JapaneseAsmrRepository(
      client: _nativeClient(
        calls,
        (method) => switch (method) {
          'openRequest' => {
            'statusCode': 200,
            'headers': {'content-type': 'application/vnd.apple.mpegurl'},
            'contentLength': utf8.encode(playlist).length,
            'reasonPhrase': 'OK',
            'isRedirect': false,
            'persistentConnection': true,
            'url': 'https://v.weeab0o.xyz/audio/main.m3u8',
          },
          'readNextChunk' => nextPlaylistChunk(),
          'cancelRequest' => null,
          _ => fail('Unexpected HTTP bridge method: $method'),
        },
        cancellation: cancelled,
      ),
    );

    final duration = await repo.resolveAudioDuration(
      const JapaneseAsmrEntry(
        postId: '153115',
        title: 'Native HLS work',
        audioUrl: 'https://v.weeab0o.xyz/audio/main.m3u8',
      ),
    );

    expect(duration, const Duration(milliseconds: 10001));
    final openCall = calls.firstWhere((call) => call.method == 'openRequest');
    final arguments = openCall.arguments! as Map<Object?, Object?>;
    expect(arguments['verifyJapaneseAsmrMedia'], isTrue);
    final headers = arguments['headers'] as Map<Object?, Object?>;
    expect(
      headers.entries.any(
        (entry) =>
            entry.key.toString().toLowerCase() == 'referer' &&
            entry.value == 'https://japaneseasmr.com/',
      ),
      isTrue,
    );
    expect(
      headers.keys.any(
        (key) => key.toString().toLowerCase() == 'verifyjapaneseasmrmedia',
      ),
      isFalse,
    );
  });

  test(
    'cancels a native HLS request when its media deadline expires',
    () async {
      final calls = <MethodCall>[];
      final cancelled = Completer<void>();
      final responseHead = Completer<Object?>();
      final repo = JapaneseAsmrRepository(
        mediaRequestTimeout: const Duration(milliseconds: 20),
        client: _nativeClient(
          calls,
          (method) => switch (method) {
            'openRequest' => responseHead.future,
            'cancelRequest' => _releasePendingBridgeCall(responseHead),
            _ => fail('Unexpected HTTP bridge method: $method'),
          },
          cancellation: cancelled,
        ),
      );

      await expectLater(
        repo.resolveAudioDuration(
          const JapaneseAsmrEntry(
            postId: '153115',
            title: 'Timed HLS work',
            audioUrl: 'https://v.weeab0o.xyz/audio/main.m3u8',
          ),
        ),
        throwsA(
          isA<JapaneseAsmrNetworkException>().having(
            (error) => error.message,
            'message',
            'Audio playlist request timed out',
          ),
        ),
      );

      await cancelled.future.timeout(const Duration(seconds: 1));
      _expectNativeCancellation(calls, after: ['openRequest']);
    },
  );

  test('does not request or guess duration for progressive audio', () async {
    final repo = JapaneseAsmrRepository(
      client: MockClient((_) async => fail('Progressive audio was requested')),
    );

    expect(
      await repo.resolveAudioDuration(
        const JapaneseAsmrEntry(
          postId: '153115',
          title: 'Progressive work',
          audioUrl: 'https://v.weeab0o.xyz/audio/main.mp3',
        ),
      ),
      isNull,
    );
  });

  test(
    'rejects a master playlist that points outside allowed media hosts',
    () async {
      final requests = <Uri>[];
      final repo = JapaneseAsmrRepository(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=128000\n'
            'https://evil.example/audio.m3u8\n',
            200,
            headers: {'content-type': 'application/vnd.apple.mpegurl'},
          );
        }),
      );

      await expectLater(
        repo.resolveAudioDuration(
          const JapaneseAsmrEntry(
            postId: '153115',
            title: 'Unsafe master',
            audioUrl: 'https://v.weeab0o.xyz/audio/master.m3u8',
          ),
        ),
        throwsA(isA<JapaneseAsmrNetworkException>()),
      );
      expect(requests, [Uri.parse('https://v.weeab0o.xyz/audio/master.m3u8')]);
    },
  );

  test('rejects an HLS redirect to a non-media host', () async {
    final requests = <Uri>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example/audio/main.m3u8'},
        );
      }),
    );

    await expectLater(
      repo.resolveAudioDuration(
        const JapaneseAsmrEntry(
          postId: '153115',
          title: 'Redirected HLS work',
          audioUrl: 'https://v.weeab0o.xyz/audio/master.m3u8',
        ),
      ),
      throwsA(isA<JapaneseAsmrNetworkException>()),
    );
    expect(requests, [Uri.parse('https://v.weeab0o.xyz/audio/master.m3u8')]);
  });

  test(
    'rejects off-site, private, and media paths before any request',
    () async {
      final repo = JapaneseAsmrRepository(
        client: MockClient((_) async => fail('Unexpected HTTP request')),
      );

      for (final url in [
        'https://example.test/page/2/',
        'https://japaneseasmr.com.example.test/',
        'http://japaneseasmr.com/',
        'https://japaneseasmr.com:8443/',
        'https://example@japaneseasmr.com/',
        'https://japaneseasmr.com/wp-json/',
        'https://japaneseasmr.com/wp-content/a.mp3',
        'https://japaneseasmr.com/tag/%2F..%2Fwp-content/',
        'https://japaneseasmr.com/?p=153115',
      ]) {
        await expectLater(
          repo.fetchPage(pageUri: Uri.parse(url)),
          throwsA(isA<JapaneseAsmrNetworkException>()),
        );
      }
      await expectLater(
        repo.fetchDetail('../wp-json'),
        throwsA(isA<JapaneseAsmrNetworkException>()),
      );
    },
  );

  test('rejects redirects outside the allowed page paths', () async {
    final requests = <Uri>[];
    final repo = JapaneseAsmrRepository(
      client: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://elsewhere.test/redirect/'},
        );
      }),
    );

    await expectLater(
      repo.fetchPage(),
      throwsA(isA<JapaneseAsmrNetworkException>()),
    );
    expect(requests, [japaneseAsmrHomeUri]);
  });

  for (final (name, head, message) in [
    (
      'redirect',
      {
        'statusCode': 302,
        'headers': {'location': 'https://other.example.test/'},
      },
      'Redirects are not followed',
    ),
    (
      'oversized response',
      {
        'statusCode': 200,
        'headers': {'content-type': 'text/html'},
        'contentLength': 3 * 1024 * 1024,
      },
      'HTML response exceeded the size limit',
    ),
  ]) {
    test('cancels the native $name without reading the body', () async {
      final calls = <MethodCall>[];
      final cancelled = Completer<void>();
      final repo = JapaneseAsmrRepository(
        client: _nativeClient(
          calls,
          (method) => switch (method) {
            'openRequest' => head,
            'cancelRequest' => null,
            _ => fail('Unexpected HTTP bridge method: $method'),
          },
          cancellation: cancelled,
        ),
      );

      await expectLater(
        repo.fetchPage(),
        throwsA(
          isA<JapaneseAsmrNetworkException>().having(
            (error) => error.message,
            'message',
            message,
          ),
        ),
      );
      await cancelled.future.timeout(const Duration(seconds: 1));
      _expectNativeCancellation(calls, after: ['openRequest']);
    });
  }

  for (final waitsForHeaders in [true, false]) {
    test(
      'cancels a native request when the ${waitsForHeaders ? 'headers' : 'body'} '
      'exceed the request deadline',
      () async {
        final calls = <MethodCall>[];
        final cancelled = Completer<void>();
        final head = Completer<Object?>();
        final chunk = Completer<Object?>();
        final repo = JapaneseAsmrRepository(
          timeout: const Duration(milliseconds: 20),
          client: _nativeClient(
            calls,
            (method) => switch (method) {
              'openRequest' =>
                waitsForHeaders
                    ? head.future
                    : {
                        'statusCode': 200,
                        'headers': {'content-type': 'text/html'},
                      },
              'readNextChunk' => chunk.future,
              'cancelRequest' => _releasePendingBridgeCall(
                waitsForHeaders ? head : chunk,
              ),
              _ => fail('Unexpected HTTP bridge method: $method'),
            },
            cancellation: cancelled,
          ),
        );

        await expectLater(
          repo.fetchPage(),
          throwsA(isA<JapaneseAsmrNetworkException>()),
        );

        await cancelled.future.timeout(const Duration(seconds: 1));
        _expectNativeCancellation(
          calls,
          after: ['openRequest', if (!waitsForHeaders) 'readNextChunk'],
        );
      },
    );
  }

  test('challenges have a distinct error and do not retry', () async {
    for (final response in [
      http.Response('restricted', 403, headers: {'cf-mitigated': 'challenge'}),
      _html(
        '<html><head><title>Just a moment...</title></head>'
        '<body><form id="cf-chl-form"></form></body></html>',
      ),
      _html(
        '<html><head><title>Just a moment...</title></head>'
        '<body><script>window._cf_chl_opt = {};</script></body></html>',
        statusCode: 503,
      ),
    ]) {
      var requests = 0;
      final repo = JapaneseAsmrRepository(
        client: MockClient((_) async {
          requests++;
          return response;
        }),
      );

      await expectLater(
        repo.fetchPage(),
        throwsA(isA<JapaneseAsmrChallengeException>()),
      );
      expect(requests, 1);
    }
  });

  test(
    'successful in-app verification retries the challenged page once',
    () async {
      final requests = <http.Request>[];
      final verifiedUris = <Uri>[];
      final repo = JapaneseAsmrRepository(
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length == 1) {
            return http.Response(
              'restricted',
              403,
              headers: {'cf-mitigated': 'challenge'},
            );
          }
          return _html(_fixture('archive'));
        }),
        verifyChallenge: (uri) async {
          verifiedUris.add(uri);
          return true;
        },
      );

      final page = await repo.fetchPage();

      expect(page.items.first.postId, '153271');
      expect(verifiedUris, [Uri.parse('https://japaneseasmr.com/')]);
      expect(requests.map((request) => request.url), [
        Uri.parse('https://japaneseasmr.com/'),
        Uri.parse('https://japaneseasmr.com/'),
      ]);
    },
  );

  test(
    'a challenge header on a redirect verifies before redirect rejection',
    () async {
      final requests = <Uri>[];
      final verifiedUris = <Uri>[];
      final repo = JapaneseAsmrRepository(
        client: MockClient((request) async {
          requests.add(request.url);
          if (requests.length == 1) {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://japaneseasmr.com/cdn-cgi/challenge',
                'cf-mitigated': 'challenge',
              },
            );
          }
          return _html(_fixture('archive'));
        }),
        verifyChallenge: (uri) async {
          verifiedUris.add(uri);
          return true;
        },
      );

      final page = await repo.fetchPage();

      expect(page.items.first.postId, '153271');
      expect(verifiedUris, [Uri.parse('https://japaneseasmr.com/')]);
      expect(requests, [japaneseAsmrHomeUri, japaneseAsmrHomeUri]);
    },
  );

  test(
    'cancelled verification keeps the challenge and does not retry',
    () async {
      var requests = 0;
      var verificationAttempts = 0;
      final repo = JapaneseAsmrRepository(
        client: MockClient((_) async {
          requests++;
          return http.Response(
            'restricted',
            403,
            headers: {'cf-mitigated': 'challenge'},
          );
        }),
        verifyChallenge: (_) async {
          verificationAttempts++;
          return false;
        },
      );

      await expectLater(
        repo.fetchPage(),
        throwsA(isA<JapaneseAsmrChallengeException>()),
      );
      expect(verificationAttempts, 1);
      expect(requests, 1);
    },
  );

  test(
    'verification that never returns is bounded and does not retry',
    () async {
      var requests = 0;
      final verification = Completer<bool>();
      final repo = JapaneseAsmrRepository(
        challengeVerificationTimeout: const Duration(milliseconds: 20),
        client: MockClient((_) async {
          requests++;
          return http.Response(
            'restricted',
            403,
            headers: {'cf-mitigated': 'challenge'},
          );
        }),
        verifyChallenge: (_) => verification.future,
      );

      await expectLater(
        repo.fetchPage(),
        throwsA(isA<JapaneseAsmrChallengeException>()),
      );
      expect(requests, 1);
      expect(verification.isCompleted, isFalse);
    },
  );

  test('a challenge after verification does not reopen verification', () async {
    var requests = 0;
    var verificationAttempts = 0;
    final repo = JapaneseAsmrRepository(
      client: MockClient((_) async {
        requests++;
        return http.Response(
          'restricted',
          403,
          headers: {'cf-mitigated': 'challenge'},
        );
      }),
      verifyChallenge: (_) async {
        verificationAttempts++;
        return true;
      },
    );

    await expectLater(
      repo.fetchPage(),
      throwsA(isA<JapaneseAsmrChallengeException>()),
    );
    expect(verificationAttempts, 1);
    expect(requests, 2);
  });

  test(
    'a tag directory challenge verifies and retries the directory request',
    () async {
      final requests = <String>[];
      var verificationAttempts = 0;
      final repo = JapaneseAsmrRepository(
        client: MockClient((request) async {
          requests.add(request.url.path);
          return requests.length == 1
              ? http.Response(
                  'restricted',
                  403,
                  headers: {'cf-mitigated': 'challenge'},
                )
              : _html(_fixture('tag_directory'));
        }),
        verifyChallenge: (_) async {
          verificationAttempts++;
          return true;
        },
      );

      final tags = await repo.fetchTagDirectory();

      expect(tags, isNotEmpty);
      expect(verificationAttempts, 1);
      expect(requests, ['/tags/', '/tags/']);
    },
  );

  for (final response in [
    _html(
      '<html><title>Attention Required! | Cloudflare</title>'
      '<body>Access denied</body></html>',
      statusCode: 403,
    ),
    http.Response(
      'Too many requests',
      429,
      headers: {'content-type': 'text/plain', 'retry-after': '60'},
    ),
  ]) {
    test(
      'HTTP ${response.statusCode} without a challenge is an HTTP error',
      () async {
        final repo = JapaneseAsmrRepository(
          client: MockClient((_) async => response),
        );

        await expectLater(
          repo.fetchPage(),
          throwsA(
            isA<JapaneseAsmrNetworkException>().having(
              (error) => error.message,
              'HTTP status',
              contains('HTTP ${response.statusCode}'),
            ),
          ),
        );
      },
    );
  }

  test(
    'ordinary HTML with challenge-like text still loads as an archive',
    () async {
      final ordinaryPage = _fixture('archive').replaceFirst(
        '<body class="archive',
        '<head><title>Just a moment...</title>'
            '<script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script>'
            '</head><body class="archive',
      );
      final repo = JapaneseAsmrRepository(
        client: MockClient((_) async => _html(ordinaryPage)),
      );

      final page = await repo.fetchPage();

      expect(page.items.first.postId, '153271');
    },
  );

  test(
    'unknown HTML fails parsing; unapproved response bodies are not data',
    () async {
      final unrecognizable = JapaneseAsmrRepository(
        client: MockClient((_) async => _html('<html>Maintenance</html>')),
      );
      await expectLater(
        unrecognizable.fetchPage(),
        throwsA(isA<JapaneseAsmrParseException>()),
      );

      final binary = JapaneseAsmrRepository(
        client: MockClient(
          (_) async => http.Response(
            'private media URL or content',
            200,
            headers: {'content-type': 'audio/mpeg'},
          ),
        ),
      );
      await expectLater(
        binary.fetchPage(),
        throwsA(
          isA<JapaneseAsmrNetworkException>().having(
            (error) => error.toString(),
            'safe error message',
            isNot(contains('private media URL')),
          ),
        ),
      );
    },
  );

  test(
    'explicit empty search content is an empty result, not a parse error',
    () async {
      final repo = JapaneseAsmrRepository(
        client: MockClient(
          (_) async => _html(
            '<html><main><section class="no-results not-found">'
            '<h1>Nothing Found</h1></section></main></html>',
          ),
        ),
      );
      final page = await repo.fetchPage(
        pageUri: japaneseAsmrHomeUri.replace(queryParameters: {'s': 'missing'}),
      );

      expect(page.items, isEmpty);
      expect(page.nextPage, isNull);
    },
  );

  test('a MIME parameter cannot advertise a non-HTML body as HTML', () async {
    final repo = JapaneseAsmrRepository(
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(_fixture('archive')),
          200,
          headers: {'content-type': 'audio/mpeg; note="text/html"'},
        ),
      ),
    );

    await expectLater(
      repo.fetchPage(),
      throwsA(isA<JapaneseAsmrNetworkException>()),
    );
  });
}

OkHttpHttpClient _nativeClient(
  List<MethodCall> calls,
  FutureOr<Object?> Function(String) respond, {
  required Completer<void> cancellation,
}) {
  const channel = MethodChannel('test.japanese_asmr.okhttp');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final client = OkHttpHttpClient(channel: channel);
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    if (call.method == 'cancelRequest' && !cancellation.isCompleted) {
      cancellation.complete();
    }
    return respond(call.method);
  });
  addTearDown(() {
    client.close();
    messenger.setMockMethodCallHandler(channel, null);
  });
  return client;
}

void _expectNativeCancellation(
  List<MethodCall> calls, {
  required List<String> after,
}) {
  expect(calls.map((call) => call.method), [...after, 'cancelRequest']);
  final open = calls.first.arguments as Map<Object?, Object?>;
  final cancel = calls.last.arguments as Map<Object?, Object?>;
  expect(open['requestId'], isA<String>());
  expect(cancel['requestId'], open['requestId']);
}

void _releasePendingBridgeCall(Completer<Object?> pending) {
  final cancelled = PlatformException(code: 'cancelled');
  if (!pending.isCompleted) pending.completeError(cancelled);
}
