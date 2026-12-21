import 'dart:async';

import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/full_player_screen.dart';
import 'package:asmr_client/features/player/mini_player.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/widgets/cached_cover_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  const queue = <AudioTrack>[
    AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: '1',
      title: 'One',
      artworkUrl: 'https://japaneseasmr.com/cover.jpg',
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
  const source = SourceWork(
    sourceKey: 'japanese-asmr',
    sourceId: 'w1',
    rj: 'RJ001234',
    title: 'Quiet Work',
    coverUrl: 'https://media.example/cover.jpg',
  );

  testWidgets('mini player has previous, play/pause, and next controls', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiniPlayer(controller: controller)),
        ),
      );
      expect(find.text('One'), findsOneWidget);
      expect(find.byTooltip('上一首'), findsOneWidget);
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(find.byTooltip('下一首'), findsOneWidget);
      await tester.tap(find.byTooltip('下一首'));
      await tester.pumpAndSettle();
      expect(controller.currentTrack?.trackKey, '2');
      await tester.tap(find.byTooltip('上一首'));
      await tester.pumpAndSettle();
      expect(controller.currentTrack?.trackKey, '1');
      expect(find.byType(MiniPlayer), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini player content taps delegate to the shell callback', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue(queue);
    var openPlayerCount = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiniPlayer(
              controller: controller,
              onOpenPlayer: () => openPlayerCount++,
            ),
          ),
        ),
      );

      await tester.tap(find.text('One').first);
      await tester.pumpAndSettle();

      expect(openPlayerCount, 1);
      expect(find.text('正在播放'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini player surface uses the dock corner radius', (
    tester,
  ) async {
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    );
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiniPlayer(controller: controller)),
        ),
      );

      final surface = tester.widget<ClipRRect>(
        find.byKey(const ValueKey('mini-player-surface')),
      );
      expect(surface.borderRadius, BorderRadius.circular(28));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini-player and full-player use the single remaining layout', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await controller.loadQueue(queue);
    try {
      Widget app() => MaterialApp(
        builder: (context, child) =>
            AppSettingsScope(controller: settings, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: MiniPlayer(
              controller: controller,
              onOpenPlayer: () => unawaited(
                Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FullPlayerScreen(controller: controller),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app());
      expect(find.byKey(const ValueKey('mini-player-new')), findsOneWidget);
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(find.byTooltip('上一首'), findsOneWidget);
      expect(find.byTooltip('下一首'), findsOneWidget);

      await tester.tap(find.text('One').first);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('player-artwork'))).width,
        240,
      );
      await tester.drag(find.byType(ListView).last, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('player-skip-backward')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-skip-forward')), findsOneWidget);

      expect(
        tester.getSize(find.byKey(const ValueKey('player-artwork'))).width,
        240,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      settings.dispose();
      await tester.runAsync(database.close);
    }
  });

  testWidgets('starting playback delegates opening to the shell callback', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue(queue);
    var openPlayerCount = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiniPlayer(
              controller: controller,
              onOpenPlayer: () => openPlayerCount++,
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(controller.isPlaying, isTrue);
      expect(openPlayerCount, 1);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini player shows buffered progress and loading feedback', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..duration = const Duration(seconds: 100)
          ..position = const Duration(seconds: 25);
    audio.bufferedPositions.add(const Duration(seconds: 75));
    audio.loading.add(true);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiniPlayer(controller: controller)),
        ),
      );
      final progressFinder = find.byKey(const ValueKey('mini-player-seek'));
      expect(progressFinder, findsOneWidget);
      final widths = tester.widgetList<FractionallySizedBox>(
        find.descendant(
          of: progressFinder,
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(widths.map((width) => width.widthFactor), [0.75, 0.25]);
      final progressTopLeft = tester.getTopLeft(progressFinder);
      final progressWidth = tester.getSize(progressFinder).width;
      await tester.tapAt(progressTopLeft + Offset(progressWidth * 0.5, 4));
      expect(audio.lastSeek, const Duration(seconds: 50));
      expect(find.byType(CachedCoverImage), findsOneWidget);
      expect(find.byKey(const ValueKey('player-loading')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player lists tracks and can select a queued track', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('播放列表'), findsOneWidget);
      await tester.tap(find.text('Two'));
      await tester.pumpAndSettle();
      expect(controller.currentTrack?.trackKey, '2');
      expect(audio.lastLoadedUri, Uri.parse('https://media.example/2.mp3'));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player distinguishes buffered from played progress', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..duration = const Duration(seconds: 100)
          ..position = const Duration(seconds: 25);
    audio.bufferedPositions.add(const Duration(seconds: 75));
    audio.loading.add(true);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.value, 25000);
      expect(slider.secondaryTrackValue, 75000);
      final sliderTheme = tester.widget<SliderTheme>(
        find
            .ancestor(
              of: find.byType(Slider),
              matching: find.byType(SliderTheme),
            )
            .first,
      );
      expect(sliderTheme.data.trackHeight, 5);
      expect(
        sliderTheme.data.secondaryActiveTrackColor,
        Theme.of(tester.element(find.byType(Slider)))
            .colorScheme
            .secondary
            .withValues(alpha: 0.58),
      );
      expect(find.byKey(const ValueKey('player-loading')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player shows source artwork', (tester) async {
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      expect(find.byKey(const ValueKey('player-artwork')), findsOneWidget);
      final artwork = tester.widget<CachedCoverImage>(
        find.byKey(const ValueKey('player-artwork')),
      );
      expect(artwork.url, queue.first.artworkUrl);
      expect(artwork.sourceKey, queue.first.sourceKey);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player exposes timer and lyrics', (tester) async {
    final audio = FakeAudioPlaybackService();
    final lyricTrack = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: 'lyric',
      title: 'With dialogue',
      lyrics: '00:01\nHello',
      uri: 'https://media.example/dialogue.mp3',
    );
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue([lyricTrack]);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('sleep-timer-button')),
      );
      await tester.tap(find.byKey(const ValueKey('sleep-timer-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 分钟'));
      await tester.pumpAndSettle();
      expect(controller.sleepTimerRemaining, isNotNull);
    } finally {
      controller.setSleepTimer(null);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player favorite button calls its host callback', (
    tester,
  ) async {
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    )..queue = queue;
    var favoriteCalls = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: FullPlayerScreen(
            controller: controller,
            onFavorite: (_) async => favoriteCalls++,
          ),
        ),
      );
      await tester.ensureVisible(find.byIcon(Icons.favorite_border));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pumpAndSettle();
      expect(favoriteCalls, 1);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player can toggle a favorite without a host callback', (
    tester,
  ) async {
    final works = FakeWorkRepository(source);
    final controller = PlaybackController(
      works: works,
      audio: FakeAudioPlaybackService(),
    )..queue = queue;
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(works.favorite, isFalse);
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(works.favorite, isTrue);
      expect(find.byTooltip('取消收藏'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini player surfaces playback errors and offers retry', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService()
      ..playFailure = 'Network unavailable';
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiniPlayer(controller: controller)),
        ),
      );
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network unavailable'), findsOneWidget);
      expect(find.byTooltip('重试'), findsOneWidget);
      await tester.tap(find.byTooltip('重试'));
      await tester.pumpAndSettle();
      expect(audio.lastLoadedUri, Uri.parse('https://media.example/1.mp3'));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player can retry a failed track load', (tester) async {
    final audio = FakeAudioPlaybackService()
      ..loadFailure = 'Network unavailable';
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    try {
      await controller.loadQueue(queue);
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      expect(find.textContaining('Network unavailable'), findsOneWidget);
      audio.loadFailure = null;
      await tester.tap(find.byTooltip('重试'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network unavailable'), findsNothing);
      expect(audio.lastLoadedUri, Uri.parse('https://media.example/1.mp3'));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });
}

class FakeWorkRepository implements WorkRepository {
  FakeWorkRepository(this.source);

  final SourceWork source;
  bool favorite = false;

  @override
  Future<PlaybackState?> getPlaybackState(String rj) async => null;

  @override
  Future<void> savePlaybackState(PlaybackState state) async {}

  @override
  Future<Work?> getWork(String rj) async => Work(
    rj: source.rj,
    title: source.title,
    sourceWorks: [source],
    isFavorite: favorite,
  );

  @override
  Future<void> setFavorite(
    String rj,
    bool isFavorite, {
    String sourceKey = 'local',
  }) async {
    favorite = isFavorite;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeAudioPlaybackService implements AudioPlaybackService {
  final positions = StreamController<Duration>.broadcast();
  final durations = StreamController<Duration?>.broadcast();
  final completions = StreamController<void>.broadcast();
  final playing = StreamController<bool>.broadcast();
  final bufferedPositions = StreamController<Duration>.broadcast();
  final loading = StreamController<bool>.broadcast();
  final errors = StreamController<String>.broadcast();
  final indices = StreamController<int?>.broadcast();
  List<AudioQueueItem> loadedItems = const [];
  bool automaticNextEnabled = true;
  Duration? lastSeek;
  Uri? lastLoadedUri;
  String? loadFailure;
  String? playFailure;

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
    indices.add(initialIndex);
  }

  @override
  Future<void> seekToIndex(int index) async {
    if (index >= 0 && index < loadedItems.length) {
      lastLoadedUri = loadedItems[index].uri;
    }
    indices.add(index);
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {
    automaticNextEnabled = enabled;
  }

  @override
  Future<void> play() async {
    if (playFailure != null) throw StateError(playFailure!);
    playing.add(true);
  }

  @override
  Future<void> pause() async {
    playing.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
  }

  @override
  Future<void> dispose() async {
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
