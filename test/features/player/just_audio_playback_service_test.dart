import 'dart:async';
import 'dart:io';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/playback_audio_cache.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:audio_service/audio_service.dart' as svc;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final testPlatform = _TestJustAudioPlatform();
  late AppDatabase database;
  late WorkRepository repository;

  setUpAll(() {
    platform.JustAudioPlatform.instance = testPlatform;
    sqfliteFfiInit();
  });

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    repository = WorkRepository(database: database);
  });

  tearDown(() => database.close());

  test(
    'prepares the requested initial index before playback from idle',
    () async {
      final service = JustAudioPlaybackService(
        ja.AudioPlayer(
          androidApplyAudioAttributes: false,
          handleAudioSessionActivation: false,
          handleInterruptions: false,
        ),
      );
      await service.loadQueue(_items, initialIndex: 1);

      expect(testPlatform.players, hasLength(1));
      final native = testPlatform.latestPlayer!;
      expect(native.loadRequests, hasLength(1));
      expect(native.loadRequests.single.initialIndex, 1);
      expect(native.calls, ['load']);

      await service.play();

      expect(native.calls, ['load', 'play']);
      expect(native.currentIndex, 1);
      await service.dispose();
    },
  );

  test(
    'seeking within the current track does not rebuild the native source',
    () async {
      final service = _service();
      await service.loadQueue(_items, initialIndex: 0);
      final native = testPlatform.latestPlayer!;
      final loadCount = native.loadRequests.length;

      await service.seek(const Duration(seconds: 20));

      expect(native.loadRequests, hasLength(loadCount));
      expect(native.position, const Duration(seconds: 20));
      await service.dispose();
    },
  );

  test(
    'uses cached progressive audio sources when a cache is injected',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'asmr-service-audio-cache-',
      );
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
      );
      final service = JustAudioPlaybackService.withCache(
        player: _player(),
        audioCache: cache,
      );
      try {
        await service.loadQueue(_items, initialIndex: 0);

        final native = testPlatform.latestPlayer!;
        final sources =
            native.loadRequests.single.audioSourceMessage
                as platform.ConcatenatingAudioSourceMessage;
        expect(sources.children, hasLength(2));
        expect(
          sources.children.every(
            (source) => source is platform.ProgressiveAudioSourceMessage,
          ),
          isTrue,
        );
      } finally {
        await service.dispose();
        cache.dispose();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );

  test(
    'rebuilds the source only when resuming after its idle cache was removed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'asmr-service-expired-audio-cache-',
      );
      final cache = PlaybackAudioCache(
        directoryProvider: () async => directory,
        idleTimeout: const Duration(milliseconds: 5),
      );
      final service = JustAudioPlaybackService.withCache(
        player: _player(),
        audioCache: cache,
      );
      try {
        await service.loadQueue([_items.first], initialIndex: 0);
        final native = testPlatform.latestPlayer!;
        final firstLoadCount = native.loadRequests.length;
        await Future<void>.delayed(const Duration(milliseconds: 30));

        await service.play();

        expect(native.loadRequests, hasLength(firstLoadCount + 1));
        expect(native.calls.last, 'play');
      } finally {
        await service.dispose();
        cache.dispose();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );

  test(
    'resuming HLS playback preserves position without rebuilding the source',
    () async {
      final cache = PlaybackAudioCache(
        hlsNamespaceClearer: ({
          required cacheNamespace,
          required headers,
        }) async {},
        hlsNamespaceActiveSetter: ({
          required cacheNamespace,
          required headers,
          required active,
        }) async {},
      );
      final service = JustAudioPlaybackService.withCache(
        player: _player(),
        audioCache: cache,
      );
      try {
        await service.loadQueue([
          AudioQueueItem(
            uri: Uri.parse('https://media.example/track.m3u8'),
            headers: const {},
            id: 'hls-track',
            title: 'HLS Track',
            album: 'Work',
          ),
        ], initialIndex: 0);
        final native = testPlatform.latestPlayer!;

        await service.play();
        await service.seek(const Duration(seconds: 24));
        await service.pause();
        final loadCountBeforeResume = native.loadRequests.length;

        await service.play();

        expect(native.loadRequests, hasLength(loadCountBeforeResume));
        expect(native.position, const Duration(seconds: 24));
      } finally {
        await service.dispose();
        cache.dispose();
      }
    },
  );

  test('publishes playback state for native media controls', () async {
    final service = _service();
    final states = <svc.PlaybackState>[];
    final subscription = service.playbackState.listen(states.add);

    await service.loadQueue(_items, initialIndex: 0);
    await service.play();
    await Future<void>.delayed(Duration.zero);

    expect(states.any((state) => state.playing), isTrue);
    await subscription.cancel();
    await service.dispose();
  });

  test(
    'publishes duration and seek position for the system timeline',
    () async {
      final service = _service();
      await service.loadQueue(_items, initialIndex: 0);

      final currentItem = await service.mediaItem.first;
      expect(currentItem?.duration, const Duration(minutes: 1));
      expect(
        (await service.playbackState.first).systemActions,
        contains(svc.MediaAction.seek),
      );

      await service.play();
      await service.seek(const Duration(seconds: 25));

      expect(
        (await service.playbackState.first).position.inMilliseconds,
        closeTo(25000, 100),
      );
      await service.setPlaybackSpeed(1.5);
      expect((await service.playbackState.first).speed, 1.5);
      await service.dispose();
    },
  );

  test('rebuilds the native queue when automatic next changes', () async {
    final service = _service();

    await service.loadQueue(_items, initialIndex: 1);
    await service.setAutomaticNextEnabled(false);

    final native = testPlatform.latestPlayer!;
    final disabledLoad = native.loadRequests.last;
    final disabledSources =
        disabledLoad.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    expect(disabledSources.children, hasLength(1));
    expect(disabledLoad.initialIndex, 0);
    expect(
      Uri.parse(_sourceUri(disabledSources.children.single)).path,
      '/two.mp3',
    );

    await service.setAutomaticNextEnabled(true);

    final enabledLoad = native.loadRequests.last;
    final enabledSources =
        enabledLoad.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    expect(enabledSources.children, hasLength(2));
    expect(enabledLoad.initialIndex, 1);
    await service.dispose();
  });

  test('playback modes configure list and current-track looping', () async {
    final player = _player();
    final service = JustAudioPlaybackService(player);
    await service.loadQueue(_items, initialIndex: 1);

    await service.setPlaybackMode(PlaybackMode.repeatList);
    expect(player.loopMode, ja.LoopMode.all);
    var sources =
        testPlatform.latestPlayer!.loadRequests.last.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    expect(sources.children, hasLength(2));
    expect(testPlatform.latestPlayer!.loadRequests.last.initialIndex, 1);

    await service.setPlaybackMode(PlaybackMode.repeatOne);
    expect(player.loopMode, ja.LoopMode.one);
    sources =
        testPlatform.latestPlayer!.loadRequests.last.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    expect(sources.children, hasLength(1));
    expect(Uri.parse(_sourceUri(sources.children.single)).path, '/two.mp3');
    expect(testPlatform.latestPlayer!.loadRequests.last.initialIndex, 0);

    await service.dispose();
  });

  test('prepares queue headers concurrently for first playback', () async {
    final release = Completer<Map<String, String>>();
    var started = 0;
    final service = _service();
    final controller = PlaybackController(
      works: repository,
      audio: service,
      headersForTrack: (_) {
        started++;
        return release.future;
      },
    );

    final loading = controller.loadQueue(
      _controllerTracks('RJ000001'),
      restoreSavedPosition: false,
    );
    await Future<void>.delayed(Duration.zero);
    expect(started, 2);
    release.complete(const {});
    expect(await loading, QueueLoadResult.loaded);

    controller.dispose();
    await service.dispose();
  });

  test('coalesces concurrent service loads to the newest queue', () async {
    final service = _service();
    final oldLoad = service.loadQueue([
      AudioQueueItem(
        uri: Uri.parse('https://media.example/old.mp3'),
        headers: const {},
        id: 'old',
        title: 'Old',
        album: 'Work',
      ),
    ], initialIndex: 0);
    final newLoad = service.loadQueue(_items, initialIndex: 1);

    await Future.wait([oldLoad, newLoad]);

    final native = testPlatform.latestPlayer!;
    expect(native.loadRequests, hasLength(1));
    expect(native.loadRequests.single.initialIndex, 1);
    final sources =
        native.loadRequests.single.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    expect(sources.children, hasLength(2));
    expect(Uri.parse(_sourceUri(sources.children[1])).path, '/two.mp3');
    await service.dispose();
  });

  test(
    'coalesces overlapping automatic-next changes to the latest mode',
    () async {
      final service = _service();
      await service.loadQueue(_items, initialIndex: 1);
      final native = testPlatform.latestPlayer!;
      final loadCount = native.loadRequests.length;

      final disable = service.setAutomaticNextEnabled(false);
      final enable = service.setAutomaticNextEnabled(true);
      await Future.wait([disable, enable]);

      expect(native.loadRequests, hasLength(loadCount + 1));
      expect(native.loadRequests.last.initialIndex, 1);
      final sources =
          native.loadRequests.last.audioSourceMessage
              as platform.ConcatenatingAudioSourceMessage;
      expect(sources.children, hasLength(2));
      await service.dispose();
    },
  );

  test(
    'reloads instead of seeking while the native player is loading',
    () async {
      final player = _player();
      final service = JustAudioPlaybackService(player);
      await service.loadQueue(_items, initialIndex: 0);
      final native = testPlatform.latestPlayer!;
      final loadsBeforeSeek = native.loadRequests.length;

      native.emitLoading();
      await Future<void>.delayed(Duration.zero);
      expect(player.processingState, ja.ProcessingState.loading);

      await service.seekToIndex(1);

      expect(native.loadRequests, hasLength(loadsBeforeSeek + 1));
      expect(native.loadRequests.last.initialIndex, 1);
      expect(player.currentIndex, 1);
      await service.dispose();
    },
  );

  test('emits one completion for repeated completed state events', () async {
    final service = _service();
    await service.loadQueue(_items, initialIndex: 0);
    final native = testPlatform.latestPlayer!;
    var completionCount = 0;
    final subscription = service.completionStream.listen((_) {
      completionCount++;
    });

    native.emitCompleted();
    native.emitCompleted();
    await Future<void>.delayed(Duration.zero);

    expect(completionCount, 1);
    await subscription.cancel();
    await service.dispose();
  });

  test(
    'ignores a transient native index while restoring a saved track',
    () async {
      const rj = 'RJ001234';
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'test',
          sourceId: 'work',
          rj: rj,
          title: 'Work',
        ),
      );
      await repository.savePlaybackState(
        PlaybackState(
          rj: rj,
          sourceKey: 'test',
          sourceId: 'work',
          trackKey: 'two',
          position: const Duration(seconds: 42),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final service = _service();
      final controller = PlaybackController(works: repository, audio: service);
      testPlatform.nextTransientLoadIndex = 0;

      await controller.loadQueue([
        const AudioTrack(
          rj: rj,
          sourceKey: 'test',
          sourceId: 'work',
          trackKey: 'one',
          title: 'One',
          uri: 'https://media.example/one.mp3',
        ),
        const AudioTrack(
          rj: rj,
          sourceKey: 'test',
          sourceId: 'work',
          trackKey: 'two',
          title: 'Two',
          uri: 'https://media.example/two.mp3',
        ),
      ]);

      final saved = await repository.getPlaybackState(rj);
      expect(controller.currentTrack?.trackKey, 'two');
      expect(controller.position, const Duration(seconds: 42));
      expect(saved?.trackKey, 'two');
      expect(saved?.position, const Duration(seconds: 42));
      await controller.dispose();
    },
  );

  test(
    'does not persist a transient index during an explicit track change',
    () async {
      const rj = 'RJ001235';
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'test',
          sourceId: 'work',
          rj: rj,
          title: 'Work',
        ),
      );
      await repository.savePlaybackState(
        PlaybackState(
          rj: rj,
          sourceKey: 'test',
          sourceId: 'work',
          trackKey: 'one',
          position: const Duration(seconds: 17),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final service = _service();
      final controller = PlaybackController(works: repository, audio: service);
      await controller.loadQueue(
        _controllerTracks(rj),
        restoreSavedPosition: false,
      );
      testPlatform.latestPlayer!.nextTransientSeekIndex = 0;

      await controller.jumpTo(1);

      final saved = await repository.getPlaybackState(rj);
      expect(controller.currentIndex, 1);
      expect(controller.currentTrack?.trackKey, 'two');
      expect(saved?.trackKey, 'two');
      expect(saved?.position, Duration.zero);
      await controller.dispose();
    },
  );

  test(
    'a stale concurrent loadQueue cannot replace the newest native queue',
    () async {
      final oldHeadersStarted = Completer<void>();
      final releaseOldHeaders = Completer<void>();
      final service = _service();
      final controller = PlaybackController(
        works: repository,
        audio: service,
        headersForTrack: (track) async {
          if (track.trackKey == 'old') {
            oldHeadersStarted.complete();
            await releaseOldHeaders.future;
          }
          return const {};
        },
      );
      const oldTrack = AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'test',
        sourceId: 'old',
        trackKey: 'old',
        title: 'Old',
        uri: 'https://media.example/old.mp3',
      );
      const newTrack = AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'test',
        sourceId: 'new',
        trackKey: 'new',
        title: 'New',
        uri: 'https://media.example/new.mp3',
      );

      final oldRequest = controller.loadQueue([oldTrack]);
      await oldHeadersStarted.future;
      await controller.loadQueue([newTrack]);
      releaseOldHeaders.complete();
      await oldRequest;

      final native = testPlatform.latestPlayer!;
      expect(controller.currentTrack?.trackKey, 'new');
      expect(native.loadRequests, hasLength(1));
      final sources =
          native.loadRequests.single.audioSourceMessage
              as platform.ConcatenatingAudioSourceMessage;
      expect(Uri.parse(_sourceUri(sources.children.single)).path, '/new.mp3');
      await controller.dispose();
    },
  );

  test('reuses queue-scoped headers for tracks on the same origin', () async {
    var headerCalls = 0;
    final service = _service();
    final controller = PlaybackController(
      works: repository,
      audio: service,
      headersForTrack: (_) async {
        headerCalls++;
        return const {'authorization': 'Bearer token'};
      },
    );

    await controller.loadQueue([
      const AudioTrack(
        rj: 'RJ001236',
        sourceKey: 'asmr-one',
        sourceId: 'work',
        trackKey: 'one',
        title: 'One',
        uri: 'https://api.asmr.one/media/one.mp3',
      ),
      const AudioTrack(
        rj: 'RJ001236',
        sourceKey: 'asmr-one',
        sourceId: 'work',
        trackKey: 'two',
        title: 'Two',
        uri: 'https://api.asmr.one/media/two.mp3',
      ),
    ]);

    expect(headerCalls, 1);
    await controller.dispose();
  });
}

ja.AudioPlayer _player() => ja.AudioPlayer(
  androidApplyAudioAttributes: false,
  handleAudioSessionActivation: false,
  handleInterruptions: false,
  useProxyForRequestHeaders: false,
);

JustAudioPlaybackService _service() => JustAudioPlaybackService(_player());

String _sourceUri(platform.AudioSourceMessage source) {
  if (source is platform.ClippingAudioSourceMessage) {
    return source.child.uri;
  }
  return (source as platform.UriAudioSourceMessage).uri;
}

final _items = [
  AudioQueueItem(
    uri: Uri.parse('https://media.example/one.mp3'),
    headers: {},
    id: 'one',
    title: 'One',
    album: 'Work',
  ),
  AudioQueueItem(
    uri: Uri.parse('https://media.example/two.mp3'),
    headers: {},
    id: 'two',
    title: 'Two',
    album: 'Work',
  ),
];

class _TestJustAudioPlatform extends platform.JustAudioPlatform {
  final players = <String, _TestAudioPlayer>{};
  _TestAudioPlayer? latestPlayer;
  int? nextTransientLoadIndex;

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async {
    final player = _TestAudioPlayer(request.id);
    player.nextTransientLoadIndex = nextTransientLoadIndex;
    nextTransientLoadIndex = null;
    players[request.id] = player;
    latestPlayer = player;
    return player;
  }

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async {
    await players.remove(request.id)?.close();
    return platform.DisposePlayerResponse();
  }
}

class _TestAudioPlayer extends platform.AudioPlayerPlatform {
  _TestAudioPlayer(super.id);

  final _events = StreamController<platform.PlaybackEventMessage>.broadcast();
  final _data = StreamController<platform.PlayerDataMessage>.broadcast();
  final calls = <String>[];
  final loadRequests = <platform.LoadRequest>[];
  int? nextTransientLoadIndex;
  int? nextTransientSeekIndex;
  int currentIndex = 0;
  Duration position = Duration.zero;

  @override
  Stream<platform.PlaybackEventMessage> get playbackEventMessageStream =>
      _events.stream;

  @override
  Stream<platform.PlayerDataMessage> get playerDataMessageStream =>
      _data.stream;

  void _emit(platform.ProcessingStateMessage state) {
    _events.add(
      platform.PlaybackEventMessage(
        processingState: state,
        updateTime: DateTime.now(),
        updatePosition: position,
        bufferedPosition: position,
        duration: const Duration(minutes: 1),
        icyMetadata: null,
        currentIndex: currentIndex,
        androidAudioSessionId: null,
      ),
    );
  }

  void emitLoading() => _emit(platform.ProcessingStateMessage.loading);
  void emitCompleted() => _emit(platform.ProcessingStateMessage.completed);

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) async {
    calls.add('load');
    loadRequests.add(request);
    final transientIndex = nextTransientLoadIndex;
    nextTransientLoadIndex = null;
    if (transientIndex != null) {
      currentIndex = transientIndex;
      position = Duration.zero;
      _emit(platform.ProcessingStateMessage.loading);
    }
    currentIndex = request.initialIndex ?? 0;
    position = request.initialPosition ?? Duration.zero;
    _emit(platform.ProcessingStateMessage.loading);
    _emit(platform.ProcessingStateMessage.ready);
    return platform.LoadResponse(duration: const Duration(minutes: 1));
  }

  @override
  Future<platform.PlayResponse> play(platform.PlayRequest request) async {
    calls.add('play');
    _data.add(platform.PlayerDataMessage(playing: true));
    return platform.PlayResponse();
  }

  @override
  Future<platform.PauseResponse> pause(platform.PauseRequest request) async {
    _data.add(platform.PlayerDataMessage(playing: false));
    return platform.PauseResponse();
  }

  @override
  Future<platform.SeekResponse> seek(platform.SeekRequest request) async {
    final transientIndex = nextTransientSeekIndex;
    nextTransientSeekIndex = null;
    if (transientIndex != null) {
      currentIndex = transientIndex;
      position = Duration.zero;
      _emit(platform.ProcessingStateMessage.ready);
    }
    currentIndex = request.index ?? currentIndex;
    position = request.position ?? Duration.zero;
    _emit(platform.ProcessingStateMessage.ready);
    return platform.SeekResponse();
  }

  @override
  Future<platform.SetVolumeResponse> setVolume(
    platform.SetVolumeRequest request,
  ) async => platform.SetVolumeResponse();

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();

  @override
  Future<platform.SetPitchResponse> setPitch(
    platform.SetPitchRequest request,
  ) async => platform.SetPitchResponse();

  @override
  Future<platform.SetSkipSilenceResponse> setSkipSilence(
    platform.SetSkipSilenceRequest request,
  ) async => platform.SetSkipSilenceResponse();

  @override
  Future<platform.SetLoopModeResponse> setLoopMode(
    platform.SetLoopModeRequest request,
  ) async => platform.SetLoopModeResponse();

  @override
  Future<platform.SetShuffleModeResponse> setShuffleMode(
    platform.SetShuffleModeRequest request,
  ) async => platform.SetShuffleModeResponse();

  Future<void> close() async {
    await _events.close();
    await _data.close();
  }
}

List<AudioTrack> _controllerTracks(String rj) => [
  AudioTrack(
    rj: rj,
    sourceKey: 'test',
    sourceId: 'work',
    trackKey: 'one',
    title: 'One',
    uri: 'https://media.example/one.mp3',
  ),
  AudioTrack(
    rj: rj,
    sourceKey: 'test',
    sourceId: 'work',
    trackKey: 'two',
    title: 'Two',
    uri: 'https://media.example/two.mp3',
  ),
];
