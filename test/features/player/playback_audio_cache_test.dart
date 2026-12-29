// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';

import 'package:asmr_client/features/player/playback_audio_cache.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('asmr-audio-cache-test-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('caches a track and normalizes request header names', () async {
    final cache = PlaybackAudioCache(
      directoryProvider: () async => directory,
      idleTimeout: const Duration(hours: 1),
    );
    final first = await _source(cache, headers: const {'Cookie': 'a'});
    final same = await _source(cache, headers: const {'cookie': 'a'});
    final otherAccount = await _source(cache, headers: const {'COOKIE': 'b'});

    expect(first, isA<ja.LockCachingAudioSource>());
    expect(identical(first, same), isTrue);
    expect(otherAccount, isA<ja.LockCachingAudioSource>());
    expect(identical(first, otherAccount), isFalse);
    final firstFile = await first.cacheFile;
    final otherFile = await otherAccount.cacheFile;
    expect(firstFile.path, isNot(otherFile.path));

    cache.dispose();
  });

  test('clears inactive audio while retaining the active track', () async {
    final cache = PlaybackAudioCache(
      directoryProvider: () async => directory,
      idleTimeout: const Duration(hours: 1),
    );
    final activeUri = Uri.parse('https://media.example/active.mp3');
    final inactiveUri = Uri.parse('https://media.example/inactive.mp3');
    final active = await cache.sourceFor(
      uri: activeUri,
      headers: const {},
    ) as ja.LockCachingAudioSource;
    final inactive = await cache.sourceFor(
      uri: inactiveUri,
      headers: const {},
    ) as ja.LockCachingAudioSource;
    final activeFile = await active.cacheFile;
    final inactiveFile = await inactive.cacheFile;
    await activeFile.parent.create(recursive: true);
    await activeFile.writeAsBytes([1]);
    await inactiveFile.writeAsBytes([2]);
    cache.updatePlayback(uri: activeUri, isPlaying: true);

    expect(await cache.clearIdleAndWait(), 1);
    expect(await activeFile.exists(), isTrue);
    expect(await inactiveFile.exists(), isFalse);
    await cache.setIdleTimeout(const Duration(minutes: 5));
    expect(cache.idleTimeout, const Duration(minutes: 5));
    cache.dispose();
  });

  for (final (sourceKeys, expectedFlags) in [
    (['japanese-asmr', 'eara'], [true, false]),
    (['eara', 'japanese-asmr'], [false, true]),
  ]) {
    test(
      'isolates verification for shared progressive media after ${sourceKeys.first}',
      () async {
        final verificationFlags = <bool>[];
        final cache = PlaybackAudioCache(
          directoryProvider: () async => directory,
          policyHttpRequest:
              (_, {required headers, required verifyJapaneseAsmrMedia}) async {
                verificationFlags.add(verifyJapaneseAsmrMedia);
                return const ja.LockCachingAudioSourceHttpResponse(
                  statusCode: 403,
                  contentLength: 0,
                  contentType: 'text/plain',
                  acceptRanges: null,
                  stream: Stream<List<int>>.empty(),
                );
              },
        );
        addTearDown(cache.dispose);
        final uri = Uri.parse('https://media.example/shared.mp3');
        const headers = {'Referer': 'https://source.example/'};
        final paths = <String>[];

        for (final sourceKey in sourceKeys) {
          final source = await cachedAudioSourceForQueueItem(
            AudioQueueItem(
              uri: uri,
              headers: headers,
              id: '$sourceKey:153431:audio',
              title: 'Track',
              album: 'Work',
            ),
            cache,
          ) as ja.LockCachingAudioSource;
          await expectLater(
            source.request(),
            throwsA(
              isA<Exception>().having(
                (error) => error.toString(),
                'status',
                contains('403'),
              ),
            ),
          );
          paths.add((await source.cacheFile).path);
        }

        expect(verificationFlags, expectedFlags);
        expect(paths.toSet(), hasLength(2));
      },
    );
  }

  test(
    'uses the supplied HTTP session while caching progressive audio',
    () async {
      final requests = <(Uri, Map<String, String>)>[];
      final responseReady = Completer<void>();
      final body = StreamController<List<int>>();
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
        httpRequest: (uri, {required headers}) async {
          requests.add((uri, Map.of(headers)));
          if (headers.containsKey(HttpHeaders.rangeHeader)) {
            return ja.LockCachingAudioSourceHttpResponse(
              statusCode: 206,
              contentLength: 2,
              contentType: 'audio/mpeg',
              acceptRanges: 'bytes',
              stream: Stream.value(<int>[5, 6]),
            );
          }
          responseReady.complete();
          return ja.LockCachingAudioSourceHttpResponse(
            statusCode: 200,
            contentLength: 6,
            contentType: 'audio/mpeg',
            acceptRanges: 'bytes',
            stream: body.stream,
          );
        },
      );
      addTearDown(cache.dispose);
      final uri = Uri.parse('https://v.weeab0o.xyz/track.mp3');
      final headers = const {'Referer': 'https://japaneseasmr.com/'};
      final source = await cache.sourceFor(
        uri: uri,
        headers: headers,
      ) as ja.LockCachingAudioSource;

      final pendingResponse = source.request();
      await responseReady.future;
      final pendingRangeResponse = source.request(4, 6);
      body.add([1, 2, 3]);
      final response = await pendingResponse;
      final pendingBytes = response.stream.expand((chunk) => chunk).toList();
      final rangeResponse = await pendingRangeResponse;
      final rangeBytes = await rangeResponse.stream
          .expand((chunk) => chunk)
          .toList();
      await Future<void>.delayed(Duration.zero);
      body.add([4, 5, 6]);
      await body.close();
      final bytes = await pendingBytes;

      expect(bytes, [1, 2, 3, 4, 5, 6]);
      expect(rangeBytes, [5, 6]);
      expect(requests, hasLength(2));
      expect(requests.every((request) => request.$1 == uri), isTrue);
      expect(requests.first.$2, headers);
      expect(requests.last.$2[HttpHeaders.rangeHeader], 'bytes=4-5');
      final cacheFile = await source.cacheFile;
      final cacheDeadline = Stopwatch()..start();
      while (!await cacheFile.exists() &&
          cacheDeadline.elapsed < const Duration(seconds: 1)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await cacheFile.readAsBytes(), [1, 2, 3, 4, 5, 6]);
    },
  );

  final loaderError = HttpException('synthetic loader error');
  final bodyError = StateError('synthetic body error');
  for (final (failure, firstRequest, error, clearBeforeRetry) in [
    (
      'HTTP 403',
      () => const ja.LockCachingAudioSourceHttpResponse(
        statusCode: 403,
        contentLength: 0,
        contentType: 'text/plain',
        acceptRanges: null,
        stream: Stream<List<int>>.empty(),
      ),
      isA<Exception>().having((e) => e.toString(), 'status', contains('403')),
      true,
    ),
    ('the loader throws', () => throw loaderError, same(loaderError), true),
    (
      'the response stream fails before its first byte',
      () => ja.LockCachingAudioSourceHttpResponse(
        statusCode: 200,
        contentLength: 3,
        contentType: 'audio/mpeg',
        acceptRanges: null,
        stream: Stream<List<int>>.error(bodyError),
      ),
      same(bodyError),
      false,
    ),
  ]) {
    test('can retry progressive audio after $failure', () async {
      var requestCount = 0;
      final retryBody = StreamController<List<int>>();
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
        httpRequest: (uri, {required headers}) async {
          if (++requestCount == 1) return firstRequest();
          return ja.LockCachingAudioSourceHttpResponse(
            statusCode: 200,
            contentLength: 3,
            contentType: 'audio/mpeg',
            acceptRanges: null,
            stream: retryBody.stream,
          );
        },
      );
      addTearDown(cache.dispose);
      final source = await _source(cache);

      await expectLater(source.request(), throwsA(error));
      if (clearBeforeRetry) await source.clearCache();

      retryBody.add([1, 2, 3]);
      final response = await source.request().timeout(
        const Duration(seconds: 2),
      );
      final bytes = await response.stream.expand((chunk) => chunk).toList();
      expect(bytes, [1, 2, 3]);
      await retryBody.close();
      expect(requestCount, 2);

      final cacheFile = await source.cacheFile;
      final cacheDeadline = Stopwatch()..start();
      while (!await cacheFile.exists() &&
          cacheDeadline.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await cacheFile.readAsBytes(), [1, 2, 3]);
    });
  }

  test(
    'keeps cache while playing and removes it after becoming idle',
    () async {
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
        idleTimeout: const Duration(milliseconds: 30),
      );
      final uri = Uri.parse('https://media.example/track.m4a');
      final source = await _source(cache);
      final file = await source.cacheFile;
      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);

      cache.updatePlayback(uri: uri, isPlaying: false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      cache.updatePlayback(uri: uri, isPlaying: true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(await file.exists(), isTrue);

      cache.updatePlayback(uri: uri, isPlaying: false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(await file.exists(), isFalse);
      cache.dispose();
    },
  );

  test(
    'cleans up the inactive variant when shared progressive media is playing',
    () async {
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
      );
      addTearDown(cache.dispose);
      final quiet = await _source(cache);
      final interactive = await _source(cache, verifyJapaneseAsmrMedia: true);
      final quietFile = await quiet.cacheFile;
      final interactiveFile = await interactive.cacheFile;
      await quietFile.writeAsBytes([1]);
      await interactiveFile.writeAsBytes([2]);

      cache.updatePlayback(
        uri: interactive.uri,
        verifyJapaneseAsmrMedia: true,
        isPlaying: true,
      );
      cache.clearIdle();

      final cleanupDeadline = Stopwatch()..start();
      while (await quietFile.exists() &&
          cleanupDeadline.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await quietFile.exists(), isFalse);
      expect(await interactiveFile.readAsBytes(), [2]);
    },
  );

  test('waits for in-flight cleanup before creating a fresh source', () async {
    final cleanupStarted = Completer<void>();
    final allowCleanup = Completer<void>();
    var factoryCalls = 0;
    final cache = PlaybackAudioCache(
      directoryProvider: () async => directory,
      idleTimeout: const Duration(milliseconds: 1),
      sourceFactory:
          ({required uri, required headers, required cacheFile, tag}) {
            factoryCalls++;
            if (factoryCalls == 1) {
              return _ControlledCacheSource(
                uri,
                headers: headers,
                cacheFile: cacheFile,
                cleanupStarted: cleanupStarted,
                allowCleanup: allowCleanup,
              );
            }
            return ja.LockCachingAudioSource(
              uri,
              headers: headers,
              cacheFile: cacheFile,
              tag: tag,
            );
          },
    );
    final uri = Uri.parse('https://media.example/track.m4a');
    final original = await _source(cache);
    final file = await original.cacheFile;
    await file.parent.create(recursive: true);
    await file.writeAsBytes([1, 2, 3]);

    cache.updatePlayback(uri: uri, isPlaying: false);
    await cleanupStarted.future;

    var recoveryCompleted = false;
    final recovery = _source(cache).then((source) {
      recoveryCompleted = true;
      return source;
    });
    await Future<void>.delayed(Duration.zero);
    expect(recoveryCompleted, isFalse);

    allowCleanup.complete();
    final recovered = await recovery;
    expect(identical(recovered, original), isFalse);
    expect(factoryCalls, 2);
    cache.dispose();
  });

  test('retries cleanup when an active download prevents deletion', () async {
    var clearAttempts = 0;
    final logs = DeveloperLogService();
    final cache = PlaybackAudioCache(
      directoryProvider: () async => directory,
      idleTimeout: const Duration(milliseconds: 1),
      cleanupRetryDelay: const Duration(milliseconds: 10),
      developerLogs: logs,
      sourceFactory:
          ({required uri, required headers, required cacheFile, tag}) =>
              _RetryingCacheSource(
                uri,
                headers: headers,
                cacheFile: cacheFile,
                onClear: () => clearAttempts++,
              ),
    );
    final uri = Uri.parse('https://media.example/track.m4a');
    final source = await _source(cache) as _RetryingCacheSource;
    final file = await source.cacheFile;
    await file.parent.create(recursive: true);
    await file.writeAsBytes([1, 2, 3]);
    source.failNextClear = true;

    cache.updatePlayback(uri: uri, isPlaying: false);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(clearAttempts, greaterThanOrEqualTo(2));
    expect(await file.exists(), isFalse);
    expect(
      logs.entries.any((entry) => entry.message.startsWith('音频缓存清理失败')),
      isTrue,
    );
    cache.dispose();
  });

  test('leaves HLS media on the HLS source path', () async {
    final cache = PlaybackAudioCache(directoryProvider: () async => directory);
    final source = await cache.sourceFor(
      uri: Uri.parse('https://media.example/track.m3u8'),
      headers: const {},
    );

    expect(source, isA<ja.HlsAudioSource>());
    cache.dispose();
  });

  test('keeps the active HLS range and clears it after idle timeout', () async {
    final clearedNamespaces = <String>[];
    final activeEvents = <bool>[];
    final cache = PlaybackAudioCache(
      directoryProvider: () async => directory,
      idleTimeout: const Duration(milliseconds: 20),
      hlsNamespaceClearer: ({required cacheNamespace, required headers}) async {
        clearedNamespaces.add(cacheNamespace);
      },
      hlsNamespaceActiveSetter:
          ({required cacheNamespace, required headers, required active}) async {
            activeEvents.add(active);
          },
    );
    final uri = Uri.parse('https://media.example/track.m3u8');
    cache.updatePlayback(
      uri: uri,
      headers: const {'Referer': 'https://media.example/'},
      cacheNamespace: 'work:track-1',
      isPlaying: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(clearedNamespaces, isEmpty);

    cache.updatePlayback(
      uri: uri,
      headers: const {'Referer': 'https://media.example/'},
      cacheNamespace: 'work:track-1',
      isPlaying: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(clearedNamespaces, ['work:track-1']);
    expect(activeEvents, [true, false]);
    cache.dispose();
  });
}

Future<ja.LockCachingAudioSource> _source(
  PlaybackAudioCache cache, {
  Map<String, String> headers = const {},
  bool verifyJapaneseAsmrMedia = false,
}) async => await cache.sourceFor(
  uri: Uri.parse('https://media.example/track.m4a'),
  headers: headers,
  verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
) as ja.LockCachingAudioSource;

class _ControlledCacheSource extends ja.LockCachingAudioSource {
  _ControlledCacheSource(
    super.uri, {
    required super.headers,
    required super.cacheFile,
    required this.cleanupStarted,
    required this.allowCleanup,
  });

  final Completer<void> cleanupStarted;
  final Completer<void> allowCleanup;

  @override
  Future<void> clearCache() async {
    if (!cleanupStarted.isCompleted) cleanupStarted.complete();
    await allowCleanup.future;
    await super.clearCache();
  }
}

class _RetryingCacheSource extends ja.LockCachingAudioSource {
  _RetryingCacheSource(
    super.uri, {
    required super.headers,
    required super.cacheFile,
    required this.onClear,
  });

  final void Function() onClear;
  bool failNextClear = false;

  @override
  Future<void> clearCache() async {
    onClear();
    if (failNextClear) {
      failNextClear = false;
      throw StateError('download is still in progress');
    }
    await super.clearCache();
  }
}
