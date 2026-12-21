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
    await controller.loadQueue(queue);
    expect(controller.currentTrack?.trackKey, '2');
    expect(audio.lastSeek, const Duration(seconds: 42));
    expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
    await controller.dispose();
  });
  test('sleep timer pauses playback when its deadline arrives', () async {
    await seed();
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(works: repository, audio: audio);
    await controller.loadQueue(queue);
    controller.setSleepTimer(const Duration(milliseconds: 30));
    expect(controller.sleepTimerRemaining, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(controller.sleepTimerRemaining, isNull);
    expect(audio.pauseCount, 1);
    await controller.dispose();
  });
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
  test('sends JapaneseASMR Referer only to exact observed media hosts', () {
    expect(streamHeadersFor(Uri.parse('https://japaneseasmr.com/a.mp3')), {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(
      streamHeadersFor(Uri.parse('https://v.weeab0o.xyz/RJ01778894.m3u8')),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(streamHeadersFor(Uri.parse('https://pic.weeabo0.xyz/a.mp3')), {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(
      streamHeadersFor(Uri.parse('https://sub.japaneseasmr.com/a.mp3')),
      isEmpty,
    );
    expect(
      streamHeadersFor(Uri.parse('https://japaneseasmr.com.evil.test/a.mp3')),
      isEmpty,
    );
    expect(streamHeadersFor(Uri.parse('https://media.example/a.mp3')), isEmpty);
  });

  test('adds the verified Referer to an Eara HLS chapter queue item', () async {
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
  FakeAudioPlaybackService({this.subscriptionCleanup, this.audioCleanup});
  final Completer<void>? subscriptionCleanup;
  final Completer<void>? audioCleanup;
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

  int _currentIndex = 0;

  Future<void> systemSkipToNext() async {
    final next = AudioQueuePolicy(automaticNextEnabled: automaticNextEnabled)
        .automaticNextIndex(_currentIndex, loadedItems.length);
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
    isPlaying = true;
    playing.add(true);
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
