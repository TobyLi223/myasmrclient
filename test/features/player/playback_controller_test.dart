import 'dart:async';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => sqfliteFfiInit());
  late AppDatabase database;
  late WorkRepository repository;
  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    repository = WorkRepository(database: database);
  });
  tearDown(() => database.close());
  const queue = <AudioTrack>[
    AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: '1',
      title: 'One',
      uri: 'https://media.example/1.mp3',
    ),
    AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: '2',
      title: 'Two',
      uri: 'https://media.example/2.mp3',
    ),
  ];
  final audioItems = <AudioQueueItem>[
    AudioQueueItem(
      uri: Uri.parse('https://media.example/1.mp3'),
      headers: {},
      id: '1',
      title: 'One',
      album: 'Work',
    ),
    AudioQueueItem(
      uri: Uri.parse('https://media.example/2.mp3'),
      headers: {},
      id: '2',
      title: 'Two',
      album: 'Work',
    ),
  ];
  Future<void> seed() => repository.upsertSourceWork(
    SourceWork(
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      rj: 'RJ001234',
      title: 'Work',
      coverUrl: 'https://media.example/cover.jpg',
    ),
  );
  test('disabled service policy loads only the active native source', () {
    const policy = AudioQueuePolicy(automaticNextEnabled: false);
    final items = [
      AudioQueueItem(
        uri: Uri.parse('https://media.example/1.mp3'),
        headers: const {},
        id: '1',
        title: 'One',
        album: 'Album',
      ),
      AudioQueueItem(
        uri: Uri.parse('https://media.example/2.mp3'),
        headers: const {},
        id: '2',
        title: 'Two',
        album: 'Album',
      ),
    ];
    expect(policy.nativeItems(items, currentIndex: 1).map((item) => item.id), [
      '2',
    ]);
    expect(policy.automaticNextIndex(0, 2), 1);
    expect(policy.completionAction(0, 2), AudioQueueCompletionAction.stop);
  });
  test('enabled service policy retains native advancement and final stop', () {
    const policy = AudioQueuePolicy(automaticNextEnabled: true);
    expect(policy.nativeItems(const [], currentIndex: 0), isEmpty);
    expect(policy.automaticNextIndex(0, 2), 1);
    expect(policy.completionAction(0, 2), AudioQueueCompletionAction.advance);
    expect(policy.completionAction(1, 2), AudioQueueCompletionAction.stop);
  });
  test('repeat-list mode wraps to the first track at queue completion', () {
    const policy = AudioQueuePolicy(
      automaticNextEnabled: false,
      playbackMode: PlaybackMode.repeatList,
    );

    expect(policy.nativeItems(audioItems, currentIndex: 1), audioItems);
    expect(policy.automaticNextIndex(1, 2), 0);
    expect(policy.completionAction(1, 2), AudioQueueCompletionAction.advance);
  });
  test('repeat-one mode loads and repeats only the active native source', () {
    const policy = AudioQueuePolicy(
      automaticNextEnabled: true,
      playbackMode: PlaybackMode.repeatOne,
    );

    expect(policy.nativeItems(audioItems, currentIndex: 1), [audioItems[1]]);
    expect(
      policy.completionAction(1, 2),
      AudioQueueCompletionAction.repeatCurrent,
    );
  });
  test('restores saved track and position before starting playback', () async {
    await seed();
    await repository.savePlaybackState(
      PlaybackState(
        rj: 'RJ001234',
        sourceKey: 'japanese-asmr',
        sourceId: 'w1',
        trackKey: '2',
        position: const Duration(seconds: 42),
        updatedAt: DateTime.utc(2026),
      ),
    );
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue, initialIndex: 1);
    expect(controller.currentTrack?.trackKey, '2');
    expect(audio.lastSeek, const Duration(seconds: 42));
    expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
    await controller.dispose();
  });
  test('an unlinked source can seek and play without an RJ record', () async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    addTearDown(controller.dispose);

    await controller.playQueue(
      const [
        AudioTrack(
          rj: '',
          sourceKey: 'japanese-asmr',
          sourceId: '42',
          trackKey: 'main-audio',
          title: 'Unlinked audio',
          uri: 'https://v.weeab0o.xyz/fixture-track.m3u8',
        ),
      ],
      restoreSavedPosition: true,
      initialPosition: const Duration(seconds: 325),
    );
    expect(audio.events, containsAllInOrder(['load:0', 'seek:325', 'play']));
    expect(controller.errorMessage, isNull);
    expect(await controller.favoriteStatusFor(''), isFalse);
    expect(await controller.toggleFavorite(''), isFalse);
  });
  test('playQueueWhenReady returns while native playback continues', () async {
    await seed();
    final playCompletion = Completer<void>();
    final audio = FakeAudioPlaybackService(playCompletion: playCompletion);
    final controller = PlaybackController(works: repository, audio: audio);
    addTearDown(() async {
      playCompletion.complete();
      await controller.dispose();
    });

    final result = await controller.playQueueWhenReady(queue);
    expect(result, QueueLoadResult.loaded);
    expect(audio.events, ['load:0', 'play']);
    expect(controller.currentTrack?.trackKey, '1');
  });
  test(
    'playQueue applies an explicit position before playback starts',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);

      await controller.playQueue(
        queue,
        initialIndex: 1,
        initialPosition: const Duration(seconds: 17),
      );

      expect(audio.events, ['load:1', 'seek:17', 'play']);
      expect(controller.position, const Duration(seconds: 17));
      await controller.dispose();
    },
  );
  test('explicit zero position overrides saved playback progress', () async {
    await seed();
    await repository.savePlaybackState(
      PlaybackState(
        rj: 'RJ001234',
        sourceKey: 'japanese-asmr',
        sourceId: 'w1',
        trackKey: '2',
        position: const Duration(seconds: 42),
        updatedAt: DateTime.utc(2026),
      ),
    );
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);

    await controller.playQueue(
      queue,
      initialIndex: 1,
      restoreSavedPosition: true,
      initialPosition: Duration.zero,
    );

    expect(controller.position, Duration.zero);
    expect(audio.events, ['load:1', 'play']);
    await controller.dispose();
  });
  test('negative explicit position is clamped to zero', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);

    await controller.playQueue(
      queue,
      initialPosition: const Duration(seconds: -7),
    );

    expect(controller.position, Duration.zero);
    expect(audio.events, ['load:0', 'play']);
    await controller.dispose();
  });
  test('a superseded queue request cannot seek or start playback', () async {
    await seed();
    final firstHeadersLoaded = Completer<void>();
    var headerCallCount = 0;
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: repository,
      audio: audio,
      headersForTrack: (_) async {
        if (headerCallCount++ == 0) await firstHeadersLoaded.future;
        return const {};
      },
    );

    final staleRequest = controller.playQueue(
      queue,
      initialPosition: const Duration(seconds: 10),
    );
    await Future<void>.delayed(Duration.zero);
    final currentRequest = controller.playQueue(
      queue,
      initialIndex: 1,
      initialPosition: const Duration(seconds: 20),
    );
    await currentRequest;
    firstHeadersLoaded.complete();
    await staleRequest;

    expect(audio.events, ['load:1', 'seek:20', 'play']);
    await controller.dispose();
  });
  test('sleep timer pauses playback when its deadline arrives', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue, initialIndex: 1);
    controller.setSleepTimer(const Duration(milliseconds: 30));
    expect(controller.sleepTimerRemaining, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(controller.sleepTimerRemaining, isNull);
    expect(audio.pauseCount, 1);
    await controller.dispose();
  });
  test(
    'notifies when playback crosses the previous-track seek threshold',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);
      await controller.loadQueue(queue, initialIndex: 0);
      var controllerNotificationCount = 0;
      controller.addListener(() => controllerNotificationCount++);

      audio.positions.add(const Duration(seconds: 4));
      await Future<void>.delayed(Duration.zero);
      expect(controller.canPrevious, isTrue);
      expect(controllerNotificationCount, 1);

      audio.positions.add(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      expect(controllerNotificationCount, 1);
      await controller.dispose();
    },
  );
  test('persists position updates for the active track', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    audio.positions.add(const Duration(seconds: 17));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final saved = await repository.getPlaybackState('RJ001234');
    expect(saved?.trackKey, '1');
    expect(saved?.position, const Duration(seconds: 17));
    await controller.dispose();
  });
  test('position ticks update the position listenable without notifying controller listeners', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue, initialIndex: 1);
    var controllerNotificationCount = 0;
    final observedPositions = <Duration>[];
    controller.addListener(() => controllerNotificationCount++);
    controller.positionListenable.addListener(
      () => observedPositions.add(controller.positionListenable.value),
    );

    audio.positions.add(const Duration(seconds: 17));
    await Future<void>.delayed(Duration.zero);
    audio.bufferedPositions.add(const Duration(seconds: 32));
    await Future<void>.delayed(Duration.zero);

    expect(controller.positionListenable.value, const Duration(seconds: 17));
    expect(
      controller.bufferedPositionListenable.value,
      const Duration(seconds: 32),
    );
    expect(observedPositions, [const Duration(seconds: 17)]);
    expect(controllerNotificationCount, 0);

    await controller.seek(const Duration(seconds: 25));
    final notificationsAfterSeek = controllerNotificationCount;
    expect(notificationsAfterSeek, greaterThan(0));

    await controller.loadQueue(
      queue,
      initialIndex: 1,
      restoreSavedPosition: false,
    );
    expect(controllerNotificationCount, greaterThan(notificationsAfterSeek));
    await controller.dispose();
  });
  test(
    'coalesces position writes and flushes the latest value on pause',
    () async {
      await seed();
      await database.database.execute(
        'CREATE TABLE playback_write_count (count INTEGER NOT NULL)',
      );
      await database.database.insert('playback_write_count', {'count': 0});
      await database.database.execute('''
      CREATE TRIGGER count_playback_writes AFTER INSERT ON playback_state
      BEGIN
        UPDATE playback_write_count SET count = count + 1;
      END
    ''');
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);
      await controller.loadQueue(queue, restoreSavedPosition: false);

      for (var second = 1; second <= 10; second++) {
        audio.positions.add(Duration(seconds: second));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await controller.pause();

      final writeCount =
          (await database.database.query('playback_write_count'))
                  .single['count']
              as int;
      final saved = await repository.getPlaybackState('RJ001234');
      expect(writeCount, lessThanOrEqualTo(2));
      expect(saved?.position, const Duration(seconds: 10));
      await controller.dispose();
    },
  );
  test('loads notification metadata for the active source track', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue([
      const AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'japanese-asmr',
        sourceId: 'w1',
        trackKey: '1',
        title: 'Rain on a tin roof',
        album: 'Quiet Work',
        artworkUrl: 'https://media.example/cover.jpg',
        uri: 'https://media.example/1.mp3',
      ),
    ]);
    expect(audio.lastMetadataTitle, 'Rain on a tin roof');
    expect(audio.lastMetadataAlbum, 'Quiet Work');
    expect(audio.lastMetadataArtworkUrl, 'https://media.example/cover.jpg');
    await controller.dispose();
  });
  test('play action loads the selected queue and starts audio', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.playQueue(queue, initialIndex: 1);
    expect(controller.currentTrack?.trackKey, '2');
    expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
    expect(audio.playCount, 1);
    await controller.dispose();
  });
  test(
    'ASMR.ONE track selection keeps the tapped index and starts at zero',
    () async {
      const asmrTracks = [
        AudioTrack(
          rj: 'RJ001234',
          sourceKey: 'asmr-one',
          sourceId: 'one',
          trackKey: '1',
          title: 'One',
          uri: 'https://media.example/1.mp3',
        ),
        AudioTrack(
          rj: 'RJ001234',
          sourceKey: 'asmr-one',
          sourceId: 'one',
          trackKey: '2',
          title: 'Two',
          uri: 'https://media.example/2.mp3',
        ),
      ];
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'one',
          rj: 'RJ001234',
          title: 'Work',
          coverUrl: 'https://media.example/cover.jpg',
        ),
      );
      await repository.savePlaybackState(
        PlaybackState(
          rj: 'RJ001234',
          sourceKey: 'asmr-one',
          sourceId: 'one',
          trackKey: '1',
          position: const Duration(seconds: 42),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);

      await controller.playQueue(asmrTracks, initialIndex: 1);

      expect(controller.currentIndex, 1);
      expect(controller.currentTrack?.trackKey, '2');
      expect(controller.position, Duration.zero);
      expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
      expect(audio.lastSeek, isNull);
      expect(audio.playCount, 1);
      await controller.dispose();
    },
  );
  test('does not play or clear the error when queue loading throws', () async {
    await seed();
    final audio = FakeAudioPlaybackService()..loadFailure = 'queue load failed';
    final controller = PlaybackController(works: repository, audio: audio);

    await controller.playQueue(queue);

    expect(audio.playCount, 0);
    expect(controller.errorMessage, 'queue load failed');
    await controller.dispose();
  });

  test('clears the loading indicator when playback starts', () async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    try {
      audio.loading.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.isLoading, isTrue);

      audio.playing.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.isLoading, isFalse);
    } finally {
      await controller.dispose();
    }
  });
  test('play and pause avoid a transient loading state', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    var notifications = 0;
    controller.addListener(() => notifications++);

    await controller.play();
    await Future<void>.delayed(Duration.zero);
    expect(controller.isPlaying, isTrue);
    expect(controller.isLoading, isFalse);
    expect(notifications, 1);

    await controller.pause();
    await Future<void>.delayed(Duration.zero);
    expect(controller.isPlaying, isFalse);
    expect(controller.isLoading, isFalse);
    expect(notifications, 2);
    await controller.dispose();
  });
  test('passes a 403 source error to the playback UI', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);

    audio.errors.add('Response code: 403');
    await Future<void>.delayed(Duration.zero);

    expect(controller.errorMessage, contains('403'));
    await controller.dispose();
  });
  test('does not start playback for an empty queue', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);

    await controller.playQueue(const []);

    expect(audio.playCount, 0);
    expect(controller.errorMessage, isNull);
    await controller.dispose();
  });
  test(
    'does not clear an asynchronous source error emitted while loading',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService()
        ..loadErrorMessage = 'source error during load';
      final controller = PlaybackController(works: repository, audio: audio);

      await controller.playQueue(queue);

      expect(audio.playCount, 0);
      expect(controller.errorMessage, 'source error during load');
      await controller.dispose();
    },
  );
  test('seeks past one hour when track duration allows it', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    audio.durations.add(const Duration(hours: 2));
    await Future<void>.delayed(Duration.zero);
    expect(controller.duration, const Duration(hours: 2));
    await controller.seek(const Duration(hours: 1, minutes: 30));
    expect(audio.lastSeek, const Duration(hours: 1, minutes: 30));
    await controller.dispose();
  });
  test('keeps the known track duration when the duration stream temporarily emits null', () async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue, restoreSavedPosition: false);

    audio.durations.add(const Duration(minutes: 2));
    await Future<void>.delayed(Duration.zero);
    audio.durations.add(null);
    await Future<void>.delayed(Duration.zero);

    expect(controller.duration, const Duration(minutes: 2));
    await controller.dispose();
  });
  test(
    'clears the known track duration when selecting another track',
    () async {
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);
      await controller.loadQueue(queue, restoreSavedPosition: false);
      audio.durations.add(const Duration(minutes: 2));
      await Future<void>.delayed(Duration.zero);
      expect(controller.duration, const Duration(minutes: 2));

      await controller.jumpTo(1);

      expect(controller.duration, isNull);
      await controller.dispose();
    },
  );
  test('advances to the next queued track when playback completes', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    expect(audio.loadedItems, hasLength(2));
    audio.completions.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.currentTrack?.trackKey, '2');
    expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
    await controller.dispose();
  });
  test(
    'repeat-list mode advances from the final queued track to the first',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(works: repository, audio: audio);
      await controller.loadQueue(queue, initialIndex: 1);

      await controller.setPlaybackMode(PlaybackMode.repeatList);
      audio.completions.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.currentTrack?.trackKey, '1');
      expect(audio.playCount, 1);
      await controller.dispose();
    },
  );
  test('repeat-one completion restarts the current queued track', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    await controller.setPlaybackMode(PlaybackMode.repeatOne);

    audio.completions.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(controller.currentTrack?.trackKey, '1');
    expect(audio.lastSeek, Duration.zero);
    expect(audio.playCount, 1);
    await controller.dispose();
  });
  test('A-B repeat seeks back to A after playback reaches B', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    audio.positions.add(const Duration(seconds: 12));
    await Future<void>.delayed(Duration.zero);
    controller.markSegmentLoopStart();
    audio.positions.add(const Duration(seconds: 24));
    await Future<void>.delayed(Duration.zero);
    controller.markSegmentLoopEnd();
    audio.lastSeek = null;

    audio.positions.add(const Duration(seconds: 25));
    await Future<void>.delayed(Duration.zero);

    expect(controller.segmentLoopStart, const Duration(seconds: 12));
    expect(controller.segmentLoopEnd, const Duration(seconds: 24));
    expect(audio.lastSeek, const Duration(seconds: 12));
    await controller.loadQueue(queue, restoreSavedPosition: false);
    expect(controller.segmentLoopStart, isNull);
    expect(controller.segmentLoopEnd, isNull);
    await controller.dispose();
  });
  test('tracks queue changes initiated by the system media controls', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    audio.indices.add(1);
    await Future<void>.delayed(Duration.zero);
    expect(controller.currentIndex, 1);
    expect(controller.currentTrack?.trackKey, '2');
    await controller.dispose();
  });
  test('stops at completion when automatic next is disabled', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: repository,
      audio: audio,
      autoNext: () => false,
    );
    await controller.loadQueue(queue);
    expect(audio.loadedItems, hasLength(2));
    audio.completions.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.currentTrack?.trackKey, '1');
    expect(audio.lastLoadedUri, Uri.parse('https://media.example/1.mp3'));
    expect(audio.pauseCount, 1);
    await controller.dispose();
  });
  test('configures native looping when automatic next is disabled', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: repository,
      audio: audio,
      autoNext: () => false,
    );
    await controller.loadQueue(queue);
    expect(audio.automaticNextEnabled, isFalse);
    await controller.dispose();
  });
  test(
    'system skip remains available when automatic next is disabled',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(
        works: repository,
        audio: audio,
        autoNext: () => false,
      );
      await controller.loadQueue(queue);
      await controller.play();
      await audio.systemSkipToNext();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.currentIndex, 1);
      expect(audio.pauseCount, 0);
      expect(audio.isPlaying, isTrue);
      await audio.systemSkipToPrevious();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.currentIndex, 0);
      expect(audio.pauseCount, 0);
      expect(audio.isPlaying, isTrue);
      await controller.dispose();
    },
  );
  test(
    'manual jump remains available when automatic next is disabled',
    () async {
      await seed();
      final audio = FakeAudioPlaybackService();
      final controller = PlaybackController(
        works: repository,
        audio: audio,
        autoNext: () => false,
      );
      await controller.loadQueue(queue);
      await controller.jumpTo(1);
      expect(controller.currentIndex, 1);
      expect(controller.currentTrack?.trackKey, '2');
      expect(audio.loadedItems, hasLength(2));
      await controller.dispose();
    },
  );
  test('scopes JapaneseASMR Referer headers to trusted source media', () {
    expect(
      streamHeadersFor(
        Uri.parse('https://japaneseasmr.com/a.mp3'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      streamHeadersFor(
        Uri.parse('https://v.weeab0o.xyz/RJ01778894.m3u8'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      streamHeadersFor(
        Uri.parse('https://pic.weeabo0.xyz/a.mp3'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      streamHeadersFor(
        Uri.parse('https://v.weeab0o.xyz/RJ01778894.m3u8'),
        sourceKey: 'eara',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      streamHeadersFor(Uri.parse('https://japaneseasmr.com.evil.test/a.mp3')),
      isEmpty,
    );
    expect(streamHeadersFor(Uri.parse('https://media.example/a.mp3')), isEmpty);
  });

  test('adds the shared CDN Referer to an Eara HLS queue item', () async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    try {
      await controller.loadQueue([
        const AudioTrack(
          rj: 'RJ01778894',
          sourceKey: 'eara',
          sourceId: '153256',
          trackKey: 'chapter-2',
          title: 'Chapter 2',
          uri:
              'https://v.weeab0o.xyz/RJ01778894.m3u8'
              '#eara-chapter=190000,1355000&file=02.m4a',
        ),
      ]);

      expect(audio.loadedItems.single.headers, {
        'Referer': 'https://japaneseasmr.com/',
      });
    } finally {
      await controller.dispose();
    }
  });

  test('adds the source-scoped Referer to a JapaneseASMR queue item', () async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    try {
      await controller.loadQueue([
        const AudioTrack(
          rj: '',
          sourceKey: 'japanese-asmr',
          sourceId: '141052',
          trackKey: 'main-audio',
          title: '主音轨',
          uri: 'https://v.weeab0o.xyz/RJ01778894.m3u8',
        ),
      ]);

      expect(audio.loadedItems.single.headers, {
        'Referer': 'https://japaneseasmr.com/',
      });
    } finally {
      await controller.dispose();
    }
  });

  test(
    'waits for subscriptions and audio service to finish disposing',
    () async {
      final subscriptionCleanup = Completer<void>();
      final audioCleanup = Completer<void>();
      final audio = FakeAudioPlaybackService(
        subscriptionCleanup: subscriptionCleanup,
        audioCleanup: audioCleanup,
      );
      final controller = PlaybackController(works: repository, audio: audio);
      var completed = false;
      final cleanup = controller.dispose().then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      subscriptionCleanup.complete();
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      audioCleanup.complete();
      await cleanup;
      expect(completed, isTrue);
    },
  );
}

class FakeAudioPlaybackService implements AudioPlaybackService {
  FakeAudioPlaybackService({
    this.subscriptionCleanup,
    this.audioCleanup,
    this.playCompletion,
  });
  final Completer<void>? subscriptionCleanup;
  final Completer<void>? audioCleanup;
  final Completer<void>? playCompletion;
  late final positions = StreamController<Duration>.broadcast(
    onCancel: subscriptionCleanup == null
        ? null
        : () => subscriptionCleanup!.future,
  );
  late final durations = StreamController<Duration?>.broadcast(
    onCancel: subscriptionCleanup == null
        ? null
        : () => subscriptionCleanup!.future,
  );
  late final completions = StreamController<void>.broadcast(
    onCancel: subscriptionCleanup == null
        ? null
        : () => subscriptionCleanup!.future,
  );
  late final playing = StreamController<bool>.broadcast(
    onCancel: subscriptionCleanup == null
        ? null
        : () => subscriptionCleanup!.future,
  );
  late final bufferedPositions = StreamController<Duration>.broadcast();
  late final loading = StreamController<bool>.broadcast();
  late final errors = StreamController<String>.broadcast();
  late final indices = StreamController<int?>.broadcast();
  Uri? lastLoadedUri;
  String? lastMetadataTitle;
  String? lastMetadataAlbum;
  String? lastMetadataArtworkUrl;
  final events = <String>[];
  List<AudioQueueItem> loadedItems = const [];
  bool automaticNextEnabled = true;
  int playCount = 0;
  int pauseCount = 0;
  bool isPlaying = false;
  Duration? lastSeek;
  String? playFailure;
  String? loadFailure;
  String? loadErrorMessage;
  @override
  Stream<Duration?> get durationStream => durations.stream;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<void> get completionStream => completions.stream;
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<Duration> get bufferedPositionStream => bufferedPositions.stream;
  @override
  Stream<bool> get loadingStream => loading.stream;
  @override
  Stream<String> get errorStream => errors.stream;
  @override
  Stream<int?> get currentIndexStream => indices.stream;
  @override
  Future<void> loadQueue(
    List<AudioQueueItem> items, {
    required int initialIndex,
  }) async {
    if (loadFailure != null) throw StateError(loadFailure!);
    loadedItems = items;
    final item = items[initialIndex];
    lastLoadedUri = item.uri;
    events.add('load:$initialIndex');
    lastMetadataTitle = item.title;
    lastMetadataAlbum = item.album;
    lastMetadataArtworkUrl = item.artworkUrl;
    _currentIndex = initialIndex;
    indices.add(initialIndex);
    if (loadErrorMessage != null) {
      errors.add(loadErrorMessage!);
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<void> seekToIndex(int index) async {
    lastSeek = Duration.zero;
    if (index >= 0 && index < loadedItems.length) {
      _currentIndex = index;
      lastLoadedUri = loadedItems[index].uri;
      lastMetadataTitle = loadedItems[index].title;
      lastMetadataAlbum = loadedItems[index].album;
      lastMetadataArtworkUrl = loadedItems[index].artworkUrl;
    }
    indices.add(index);
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {
    automaticNextEnabled = enabled;
  }

  PlaybackMode playbackMode = PlaybackMode.sequence;

  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {
    playbackMode = mode;
  }

  int _currentIndex = 0;

  Future<void> systemSkipToNext() async {
    final next = AudioQueuePolicy(
      automaticNextEnabled: automaticNextEnabled,
      playbackMode: playbackMode,
    ).automaticNextIndex(_currentIndex, loadedItems.length);
    if (next == null) return;
    _currentIndex = next;
    indices.add(next);
  }

  Future<void> systemSkipToPrevious() async {
    if (_currentIndex == 0) return;
    _currentIndex--;
    indices.add(_currentIndex);
  }

  @override
  Future<void> play() async {
    if (playFailure != null) throw StateError(playFailure!);
    playCount++;
    events.add('play');
    isPlaying = true;
    playing.add(true);
    if (playCompletion != null) await playCompletion!.future;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    isPlaying = false;
    playing.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    events.add('seek:${position.inSeconds}');
  }

  @override
  Future<void> dispose() async {
    if (audioCleanup != null) await audioCleanup!.future;
    await positions.close();
    await durations.close();
    await completions.close();
    await playing.close();
    await bufferedPositions.close();
    await loading.close();
    await errors.close();
    await indices.close();
  }
}
