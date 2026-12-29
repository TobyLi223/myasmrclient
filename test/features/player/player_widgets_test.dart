import 'dart:async';
import 'dart:io';

import 'package:asmr_client/app/main_shell.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/full_player_screen.dart';
import 'package:asmr_client/features/player/mini_player.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/player/player_route.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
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
      workTitle: 'Quiet Work',
      artworkUrl: 'https://japaneseasmr.com/cover.jpg',
      uri: 'https://media.example/1.mp3',
    ),
    AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: '2',
      title: 'Two',
      workTitle: 'Quiet Work',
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
      expect(find.text('Quiet Work'), findsOneWidget);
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
              onOpenPlayer: () async {
                openPlayerCount++;
              },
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

  testWidgets('swiping the mini player up opens the full player', (
    tester,
  ) async {
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    );
    await controller.loadQueue(queue);
    final navigatorKey = GlobalKey<NavigatorState>();
    var openPlayerCount = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: Scaffold(
            body: MiniPlayer(
              controller: controller,
              onOpenPlayer: () async {
                openPlayerCount++;
                await navigatorKey.currentState!.push<void>(
                  buildFullPlayerRoute(
                    (_) => const Scaffold(
                      body: Center(child: Text('full player')),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      final surface = find.byKey(const ValueKey('mini-player-surface'));
      final restingTop = tester.getTopLeft(surface).dy;
      final shortSwipe = await tester.startGesture(tester.getCenter(surface));
      await shortSwipe.moveBy(const Offset(0, -34));
      await tester.pump();
      final draggedTop = tester.getTopLeft(surface).dy;
      expect(draggedTop, lessThan(restingTop - 20));
      expect(openPlayerCount, 0);
      await shortSwipe.cancel();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(surface).dy, closeTo(restingTop, 1));

      await tester.drag(surface, const Offset(0, -72));
      await tester.pumpAndSettle();

      expect(openPlayerCount, 1);
      expect(find.text('full player'), findsOneWidget);
      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(surface).dy, closeTo(restingTop, 1));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player route animates smoothly in both directions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('open-player-route'),
              onPressed: () =>
                  Navigator.of(
                    tester.element(
                      find.byKey(const ValueKey('open-player-route')),
                    ),
                  ).push<void>(
                    buildFullPlayerRoute(
                      (_) => Scaffold(
                        body: Center(
                          child: SizedBox.square(
                            key: const ValueKey('player-route-content'),
                            dimension: 80,
                          ),
                        ),
                      ),
                    ),
                  ),
              child: const Text('Open player'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-player-route')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final enteringTop = tester
        .getTopLeft(find.byKey(const ValueKey('player-route-content')))
        .dy;
    await tester.pumpAndSettle();
    final settledTop = tester
        .getTopLeft(find.byKey(const ValueKey('player-route-content')))
        .dy;
    expect(enteringTop, greaterThan(settledTop));

    final routeContext = tester.element(
      find.byKey(const ValueKey('player-route-content')),
    );
    Navigator.of(routeContext).pop();
    await tester.pump();
    final exitingTop = tester
        .getTopLeft(find.byKey(const ValueKey('player-route-content')))
        .dy;
    await tester.pump(const Duration(milliseconds: 80));
    final laterExitingTop = tester
        .getTopLeft(find.byKey(const ValueKey('player-route-content')))
        .dy;
    expect(laterExitingTop, greaterThan(exitingTop));
    await tester.pumpAndSettle();
  });

  testWidgets('dragging the full player follows the finger before dismissal', (
    tester,
  ) async {
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    );
    await controller.loadQueue(queue, initialIndex: 1);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Home feed')),
        ),
      );
      unawaited(
        navigator.currentState!.push(
          buildFullPlayerRoute((_) => FullPlayerScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      final title = find.byKey(const ValueKey('player-track-title'));
      final restingTop = tester.getTopLeft(title).dy;
      final shortSwipe = await tester.startGesture(tester.getCenter(title));
      await shortSwipe.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(tester.getTopLeft(title).dy, closeTo(restingTop + 40, 4));
      await shortSwipe.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title).dy, closeTo(restingTop, 1));

      final longSwipe = await tester.startGesture(tester.getCenter(title));
      await longSwipe.moveBy(const Offset(0, 150));
      await tester.pump();
      final draggedTop = tester.getTopLeft(title).dy;
      expect(draggedTop, closeTo(restingTop + 150, 4));
      await longSwipe.up();
      await tester.pump();
      expect(tester.getTopLeft(title).dy, closeTo(draggedTop, 4));
      await tester.pumpAndSettle();
      expect(find.byType(FullPlayerScreen), findsNothing);
      expect(find.text('Home feed').hitTestable(), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('rapid opens and a system back leave just one player route', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: MainShell(
          workRepository: FakeWorkRepository(source),
          audioPlaybackService: audio,
        ),
      ),
    );
    final mini = tester.widget<MiniPlayer>(find.byType(MiniPlayer));
    await mini.controller!.loadQueue(queue, initialIndex: 1);
    await tester.pump();

    final open = mini.onOpenPlayer!;
    open();
    open();
    await tester.pumpAndSettle();
    expect(
      find.byType(FullPlayerScreen),
      findsOneWidget,
      reason: 'rapid requests must share one active full-player route',
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    open();
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayerScreen), findsNothing);
    expect(find.byType(MiniPlayer).hitTestable(), findsOneWidget);

    open();
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayerScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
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
      final container = tester.widget<Container>(
        find.byKey(const ValueKey('mini-player-new')),
      );
      expect((container.decoration! as BoxDecoration).border, isNull);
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
              onOpenPlayer: () async {
                await Navigator.of(context, rootNavigator: true).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => FullPlayerScreen(controller: controller),
                  ),
                );
              },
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
        greaterThanOrEqualTo(230),
      );
      expect(
        find.byKey(const ValueKey('player-skip-backward')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-skip-forward')), findsOneWidget);

      expect(
        tester.getSize(find.byKey(const ValueKey('player-artwork'))).width,
        greaterThanOrEqualTo(230),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      settings.dispose();
      await tester.runAsync(database.close);
    }
  });

  testWidgets('full player uses a larger cover and default skip intervals', (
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

      expect(find.byType(AppBar), findsNothing);
      expect(
        find.byKey(const ValueKey('player-dynamic-backdrop')),
        findsOneWidget,
      );
      final artwork = find.byKey(const ValueKey('player-artwork'));
      expect(tester.getSize(artwork).width, greaterThanOrEqualTo(230));
      expect(
        find.byKey(const ValueKey('player-skip-backward')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-skip-forward')), findsOneWidget);
      expect(find.byTooltip('快退 15 秒'), findsOneWidget);
      expect(find.byTooltip('快进 15 秒'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player-skip-forward')));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, const Duration(seconds: 15));

      await tester.tap(find.byKey(const ValueKey('player-skip-backward')));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, Duration.zero);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player reflects configured skip intervals', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(() => settings.setRewindSkipSeconds(10));
    await tester.runAsync(() => settings.setForwardSkipSeconds(60));

    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..queue = queue;
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) =>
              AppSettingsScope(controller: settings, child: child!),
          home: FullPlayerScreen(controller: controller),
        ),
      );

      expect(find.byTooltip('快退 10 秒'), findsOneWidget);
      expect(find.byTooltip('快进 60 秒'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player-skip-forward')));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, const Duration(seconds: 60));

      await tester.tap(find.byKey(const ValueKey('player-skip-backward')));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, const Duration(seconds: 50));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      settings.dispose();
      await tester.runAsync(database.close);
    }
  });

  testWidgets('full player keeps the cover and skip buttons inside a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    )..queue = queue;
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );

      for (final key in const [
        ValueKey('player-artwork'),
        ValueKey('player-skip-backward'),
        ValueKey('player-skip-forward'),
      ]) {
        final rect = tester.getRect(find.byKey(key));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets(
    'full player keeps the timeline and transport fixed below the action row',
    (tester) async {
      tester.view.physicalSize = const Size(393, 873);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final audio = FakeAudioPlaybackService();
      final controller =
          PlaybackController(works: FakeWorkRepository(source), audio: audio)
            ..duration = const Duration(minutes: 5)
            ..position = const Duration(seconds: 20);
      await controller.loadQueue(queue);
      controller.duration = const Duration(minutes: 5);
      controller.position = const Duration(seconds: 20);
      try {
        await tester.pumpWidget(
          MaterialApp(home: FullPlayerScreen(controller: controller)),
        );

        final timeline = find.byKey(const ValueKey('player-timeline'));
        final progress = find.byKey(const ValueKey('player-progress'));
        final currentTime = find.byKey(const ValueKey('player-current-time'));
        final totalTime = find.byKey(const ValueKey('player-total-time'));
        final actions = find.byKey(const ValueKey('player-secondary-actions'));
        final transport = find.byKey(const ValueKey('player-transport'));
        expect(timeline, findsOneWidget);
        expect(progress, findsOneWidget);
        expect(currentTime, findsOneWidget);
        expect(totalTime, findsOneWidget);
        expect(actions, findsOneWidget);
        expect(transport, findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-time-visibility')),
          findsNothing,
        );
        expect(find.text('00:20'), findsOneWidget);
        expect(find.text('05:00'), findsOneWidget);

        final timelineRect = tester.getRect(timeline);
        final sliderRect = tester.getRect(progress);
        expect(tester.getRect(currentTime).center.dy, sliderRect.center.dy);
        expect(tester.getRect(totalTime).center.dy, sliderRect.center.dy);
        expect(tester.getRect(actions).bottom, lessThan(timelineRect.top));
        expect(timelineRect.bottom, lessThan(tester.getRect(transport).top));

        final coverModeTimelineTop = timelineRect.top;
        await tester.tap(find.byKey(const ValueKey('player-lyrics-toggle')));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(timeline).dy,
          closeTo(coverModeTimelineTop, 1),
        );
        expect(
          tester.view.physicalSize.height - tester.getRect(transport).bottom,
          closeTo(16, 1),
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
      }
    },
  );

  testWidgets('full player overlays matching skip controls on a large cover', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    )..queue = queue;
    await controller.loadQueue(queue);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );

      final cover = tester.getRect(
        find.byKey(const ValueKey('player-artwork')),
      );
      final rewind = tester.getRect(
        find.byKey(const ValueKey('player-skip-backward')),
      );
      final forward = tester.getRect(
        find.byKey(const ValueKey('player-skip-forward')),
      );
      expect(cover.width, greaterThan(300));
      expect(cover.width, lessThan(340));
      expect(rewind.center.dx, greaterThan(cover.left));
      expect(rewind.center.dx, lessThan(cover.right));
      expect(forward.center.dx, greaterThan(cover.left));
      expect(forward.center.dx, lessThan(cover.right));
      expect(rewind.center.dy, closeTo(forward.center.dy, 1));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets(
    'player details and queue flank transport with a balanced smaller cover',
    (tester) async {
      tester.view.physicalSize = const Size(393, 873);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = PlaybackController(
        works: FakeWorkRepository(source),
        audio: FakeAudioPlaybackService(),
      )..queue = queue;
      await controller.loadQueue(queue);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: FullPlayerScreen(
              controller: controller,
              onOpenWorkDetails: () {},
            ),
          ),
        );

        final transport = find.byKey(const ValueKey('player-transport'));
        final details = find.byKey(const ValueKey('player-work-details'));
        final previous = find.byKey(const ValueKey('player-previous'));
        final play = find.byKey(const ValueKey('player-play-pause'));
        final next = find.byKey(const ValueKey('player-next'));
        final playlist = find.byKey(const ValueKey('player-queue-toggle'));
        for (final control in [details, previous, play, next, playlist]) {
          expect(
            find.ancestor(of: control, matching: transport),
            findsOneWidget,
          );
        }

        final controls = [
          tester.getRect(details),
          tester.getRect(previous),
          tester.getRect(play),
          tester.getRect(next),
          tester.getRect(playlist),
        ];
        for (var index = 0; index < controls.length - 1; index++) {
          expect(controls[index].right, lessThan(controls[index + 1].left));
          expect(
            controls[index].center.dy,
            closeTo(controls[index + 1].center.dy, 1),
          );
        }
        final playRect = tester.getRect(play);
        final playIconSlot = find.byKey(
          const ValueKey('player-play-pause-icon-slot'),
        );
        expect(playRect.size, const Size(64, 64));
        expect(
          tester.getCenter(playIconSlot).dx,
          closeTo(playRect.center.dx, 0.01),
        );
        expect(
          tester.getCenter(playIconSlot).dy,
          closeTo(playRect.center.dy, 0.01),
        );
        await tester.tap(play);
        await tester.pumpAndSettle();
        expect(find.byTooltip('暂停'), findsOneWidget);
        expect(tester.getRect(play), playRect);
        expect(
          tester.getCenter(playIconSlot).dx,
          closeTo(playRect.center.dx, 0.01),
        );
        expect(
          tester.getCenter(playIconSlot).dy,
          closeTo(playRect.center.dy, 0.01),
        );
        await tester.tap(play);
        await tester.pumpAndSettle();
        expect(find.byTooltip('播放'), findsOneWidget);
        expect(tester.getRect(play), playRect);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('player-secondary-actions')),
            matching: details,
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('player-secondary-actions')),
            matching: playlist,
          ),
          findsNothing,
        );

        final title = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('player-track-title')),
            matching: find.text('One'),
          ),
        );
        expect(title.style?.fontSize, greaterThan(14));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
      }
    },
  );

  testWidgets(
    'full player shows a no-lyrics message instead of loading forever',
    (tester) async {
      final track = AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'japanese-asmr',
        sourceId: 'w1',
        trackKey: 'no-lyrics',
        title: 'No lyrics',
        uri: 'https://media.example/no-lyrics.mp3',
      );
      final controller = PlaybackController(
        works: FakeWorkRepository(source),
        audio: FakeAudioPlaybackService(),
      );
      await controller.loadQueue([track]);
      try {
        await tester.pumpWidget(
          MaterialApp(home: FullPlayerScreen(controller: controller)),
        );

        await tester.tap(find.byKey(const ValueKey('player-lyrics-toggle')));
        await tester.pumpAndSettle();

        expect(find.text('暂无歌词或台词'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-subtitle-loading')),
          findsNothing,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
      }
    },
  );

  testWidgets(
    'full player warms the current subtitle while the cover is open',
    (tester) async {
      final subtitleHeaders = Completer<Map<String, String>>();
      var subtitleRequestStarted = false;
      final track = AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: 'w1',
        trackKey: 'prefetch-subtitle',
        title: 'Subtitle preload',
        subtitleAttachments: const [
          SubtitleAttachment(
            title: 'caption.vtt',
            url: 'https://media.example/caption.vtt',
          ),
        ],
        uri: 'https://media.example/audio.mp3',
      );
      final controller = PlaybackController(
        works: FakeWorkRepository(source),
        audio: FakeAudioPlaybackService(),
        headersForMedia: (sourceKey, uri) {
          if (uri.path == '/caption.vtt') {
            subtitleRequestStarted = true;
            return subtitleHeaders.future;
          }
          return Future.value(const {});
        },
      );
      await controller.loadQueue([track]);
      try {
        await tester.pumpWidget(
          MaterialApp(home: FullPlayerScreen(controller: controller)),
        );
        await tester.pump();

        expect(subtitleRequestStarted, isTrue);
        expect(
          find.byKey(const ValueKey('player-artwork-toggle')),
          findsOneWidget,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
      }
    },
  );

  testWidgets('starting playback delegates opening to the shell callback', (
    tester,
  ) async {
    final playbackFinished = Completer<void>();
    final audio = FakeAudioPlaybackService()
      ..playCompletion = playbackFinished.future;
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
              onOpenPlayer: () async {
                openPlayerCount++;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(controller.isPlaying, isTrue);
      expect(openPlayerCount, 1);
      playbackFinished.complete();
      await tester.pump();
      expect(openPlayerCount, 1);
    } finally {
      if (!playbackFinished.isCompleted) playbackFinished.complete();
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
      final surfaceWidth = tester
          .getSize(find.byKey(const ValueKey('mini-player-new')))
          .width;
      final progressWidth = tester.getSize(progressFinder).width;
      expect(progressWidth, lessThan(surfaceWidth));
      final widths = tester.widgetList<FractionallySizedBox>(
        find.descendant(
          of: progressFinder,
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(widths.map((width) => width.widthFactor), [0.75, 0.25]);
      expect(
        find.byKey(const ValueKey('mini-player-progress-thumb')),
        findsOneWidget,
      );
      final trackColors = tester
          .widgetList<Container>(
            find.descendant(
              of: progressFinder,
              matching: find.byType(Container),
            ),
          )
          .map((container) => container.color)
          .toList();
      final colors = Theme.of(tester.element(progressFinder)).colorScheme;
      expect(trackColors[0], colors.surfaceContainerHighest);
      expect(trackColors[1], colors.outlineVariant);
      final progressTopLeft = tester.getTopLeft(progressFinder);
      await tester.tapAt(progressTopLeft + Offset(progressWidth * 0.5, 4));
      expect(audio.lastSeek, const Duration(seconds: 50));
      expect(find.byType(CachedCoverImage), findsOneWidget);
      expect(find.byKey(const ValueKey('player-loading')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('mini player previews seek drags and commits once on release', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..duration = const Duration(seconds: 100)
          ..position = const Duration(seconds: 20);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiniPlayer(controller: controller)),
        ),
      );
      final seek = find.byKey(const ValueKey('mini-player-seek'));
      final rect = tester.getRect(seek);
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * 0.2, rect.center.dy),
      );
      await gesture.moveTo(
        Offset(rect.left + rect.width * 0.55, rect.center.dy),
      );
      await tester.pump();
      expect(
        tester
            .getCenter(find.byKey(const ValueKey('mini-player-progress-thumb')))
            .dx,
        closeTo(rect.left + rect.width * 0.55, 7),
      );
      await gesture.moveTo(
        Offset(rect.left + rect.width * 0.8, rect.center.dy),
      );
      await tester.pump();
      expect(audio.seekCalls, 0);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(audio.seekCalls, 1);
      expect(audio.lastSeek, const Duration(seconds: 80));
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
      await tester.ensureVisible(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('player-queue-list'))).height,
        greaterThan(200),
      );
      expect(find.text('正在播放 · RJ001234'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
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

  testWidgets(
    'full player exposes details and queue controls beside playback',
    (tester) async {
      final controller = PlaybackController(
        works: FakeWorkRepository(source),
        audio: FakeAudioPlaybackService(),
      )..queue = queue;
      await controller.loadQueue(queue);
      var detailsOpened = 0;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: FullPlayerScreen(
              controller: controller,
              onOpenWorkDetails: () => detailsOpened++,
            ),
          ),
        );

        expect(find.text('播放列表'), findsNothing);
        await tester.ensureVisible(find.byTooltip('作品详情'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('作品详情'));
        await tester.pumpAndSettle();
        expect(detailsOpened, 1);
        await tester.ensureVisible(find.byTooltip('播放列表'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('播放列表'));
        await tester.pumpAndSettle();
        expect(find.text('播放列表'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
      }
    },
  );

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
      expect(sliderTheme.data.secondaryActiveTrackColor, Colors.white60);
      expect(find.byKey(const ValueKey('player-loading')), findsNothing);
      expect(
        find.byKey(const ValueKey('player-playback-loading')),
        findsOneWidget,
      );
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

  testWidgets('tapping artwork opens lyrics without losing seek controls', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final lyricTrack = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'japanese-asmr',
      sourceId: 'w1',
      trackKey: 'lyric',
      title: 'With dialogue',
      artworkUrl: 'https://japaneseasmr.com/cover.jpg',
      lyrics: 'First line\nSecond line',
      uri: 'https://media.example/dialogue.mp3',
    );
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..duration = const Duration(seconds: 100);
    await controller.loadQueue([lyricTrack]);
    controller.duration = const Duration(seconds: 100);
    controller.position = const Duration(seconds: 10);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );

      final coverFinder = find.byKey(
        const ValueKey('player-artwork'),
        skipOffstage: false,
      );
      final coverState = tester.state(coverFinder);
      final lyricsFinder = find.byKey(
        const ValueKey('player-lyrics-state'),
        skipOffstage: false,
      );
      expect(lyricsFinder, findsNothing);
      final sharedActionKeys = const [
        ValueKey('player-work-details'),
        ValueKey('player-favorite-RJ001234'),
        ValueKey('player-playback-mode'),
        ValueKey('player-segment-loop'),
        ValueKey('sleep-timer-button'),
        ValueKey('player-queue-toggle'),
      ];
      final sharedActionRects = {
        for (final key in sharedActionKeys)
          key: tester.getRect(find.byKey(key)),
      };
      final timelineTop = tester
          .getTopLeft(find.byKey(const ValueKey('player-timeline')))
          .dy;

      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await tester.pumpAndSettle();

      expect(find.text('First line\nSecond line'), findsOneWidget);
      expect(find.text('正在播放'), findsNothing);
      expect(find.text('With dialogue'), findsOneWidget);
      expect(find.byKey(const ValueKey('player-cover-return')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-artwork')), findsNothing);
      expect(
        find.byKey(const ValueKey('player-lyrics-text-edge-fade')),
        findsOneWidget,
      );
      expect(identical(coverState, tester.state(coverFinder)), isTrue);
      final lyricsState = tester.state(lyricsFinder);
      expect(identical(lyricsState, tester.state(lyricsFinder)), isTrue);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('player-timeline'))).dy,
        closeTo(timelineTop, 1),
      );
      for (final key in sharedActionKeys) {
        final finder = find.byKey(key);
        expect(finder, findsOneWidget);
        expect(tester.getRect(finder), sharedActionRects[key]);
      }
      await tester.drag(find.byType(Slider), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, isNotNull);
      expect(audio.lastSeek!.inMilliseconds, greaterThan(10000));
      await tester.tap(find.byKey(const ValueKey('player-cover-return')));
      await tester.pumpAndSettle();
      expect(find.text('With dialogue'), findsOneWidget);
      expect(find.text('正在播放'), findsNothing);
      expect(
        find.byKey(const ValueKey('player-artwork-toggle')),
        findsOneWidget,
      );
      expect(identical(coverState, tester.state(coverFinder)), isTrue);
      expect(identical(lyricsState, tester.state(lyricsFinder)), isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('timed lyrics seek by line and use a plain progress slider', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final directory = Directory.systemTemp.createTempSync(
      'asmr-player-timed-lyrics-',
    );
    final subtitle = File(
      '${directory.path}${Platform.pathSeparator}caption.vtt',
    )..writeAsStringSync('WEBVTT\n\n00:00:20.000 --> 00:00:22.000\nTimed line');
    final track = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'w1',
      trackKey: 'timed',
      title: 'Timed work',
      subtitleAttachments: [
        SubtitleAttachment(title: 'caption.vtt', url: subtitle.uri.toString()),
      ],
      uri: 'https://media.example/timed.mp3',
    );
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..duration = const Duration(seconds: 100)
          ..position = const Duration(seconds: 10);
    await controller.loadQueue([track]);
    controller.duration = const Duration(seconds: 100);
    controller.position = const Duration(seconds: 10);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await pumpSubtitleText(tester, 'Timed line');

      expect(find.byKey(const ValueKey('player-lyric-timeline')), findsNothing);
      expect(find.byKey(const ValueKey('player-progress')), findsOneWidget);
      final beforeStartStyle = tester.widget<AnimatedDefaultTextStyle>(
        find.descendant(
          of: find.byKey(const ValueKey('player-lyric-line-0')),
          matching: find.byType(AnimatedDefaultTextStyle),
        ),
      );
      expect(beforeStartStyle.style.fontSize, 20);
      expect(
        beforeStartStyle.style.color,
        Colors.white.withValues(alpha: 0.56),
      );
      await tester.tap(find.byKey(const ValueKey('player-lyric-line-0')));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, const Duration(seconds: 20));
      final activeStyle = tester.widget<AnimatedDefaultTextStyle>(
        find.descendant(
          of: find.byKey(const ValueKey('player-lyric-line-0')),
          matching: find.byType(AnimatedDefaultTextStyle),
        ),
      );
      expect(activeStyle.style.fontWeight, FontWeight.w700);
      expect(
        find.byKey(const ValueKey('player-lyric-active-indicator')),
        findsOneWidget,
      );

      final progress = find.byKey(const ValueKey('player-progress'));
      final progressRect = tester.getRect(progress);
      await tester.tapAt(progressRect.center);
      await tester.pumpAndSettle();
      expect(audio.lastSeek, isNot(const Duration(seconds: 20)));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });

  testWidgets(
    'timed lyrics keep the existing indicator centered with edge fades',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'asmr-player-centered-lyrics-',
      );
      final subtitle =
          File('${directory.path}${Platform.pathSeparator}lyrics.vtt')
            ..writeAsStringSync(
              'WEBVTT\n\n'
              '00:00:00.000 --> 00:00:04.000\nFirst line\n\n'
              '00:00:05.000 --> 00:00:09.000\nSecond line\n\n'
              '00:00:10.000 --> 00:00:14.000\nThird line',
            );
      final track = AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: 'w1',
        trackKey: 'centered-lyrics',
        title: 'Centered lyrics',
        subtitleAttachments: [
          SubtitleAttachment(title: 'lyrics.vtt', url: subtitle.uri.toString()),
        ],
        uri: 'https://media.example/centered.mp3',
      );
      final controller = PlaybackController(
        works: FakeWorkRepository(source),
        audio: FakeAudioPlaybackService(),
      )..position = Duration.zero;
      await controller.loadQueue([track]);
      try {
        await tester.pumpWidget(
          MaterialApp(home: FullPlayerScreen(controller: controller)),
        );
        await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
        await pumpSubtitleText(tester, 'First line');
        await tester.pump();

        final lyrics = find.byKey(const ValueKey('player-timed-lyrics'));
        final indicator = find.byKey(
          const ValueKey('player-lyric-active-indicator'),
        );
        final timeIndicator = find.byKey(
          const ValueKey('player-lyric-time-indicator'),
        );
        final fade = find.byKey(const ValueKey('player-lyrics-edge-fade'));
        expect(fade, findsOneWidget);
        expect(tester.widget<ShaderMask>(fade).blendMode, BlendMode.dstIn);
        expect(indicator, findsOneWidget);
        expect(timeIndicator, findsOneWidget);
        expect(tester.widget<Text>(timeIndicator).data, '00:00');
        expect(
          tester.getCenter(indicator).dy,
          closeTo(tester.getRect(lyrics).center.dy, 1),
        );
        expect(
          tester.getCenter(timeIndicator).dy,
          closeTo(tester.getCenter(indicator).dy, 1),
        );

        controller.position = const Duration(seconds: 10);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(timeIndicator).data, '00:10');
        expect(
          tester
              .widget<AnimatedDefaultTextStyle>(
                find.descendant(
                  of: find.byKey(const ValueKey('player-lyric-line-2')),
                  matching: find.byType(AnimatedDefaultTextStyle),
                ),
              )
              .style
              .fontWeight,
          FontWeight.w700,
        );
        expect(
          tester.getCenter(indicator).dy,
          closeTo(tester.getRect(lyrics).center.dy, 1),
        );
        expect(
          tester.getCenter(timeIndicator).dy,
          closeTo(tester.getCenter(indicator).dy, 1),
        );
        controller.position = const Duration(seconds: 12);
        await tester.pump();
        expect(tester.widget<Text>(timeIndicator).data, '00:12');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(controller.dispose);
        await tester.runAsync(() => directory.delete(recursive: true));
      }
    },
  );

  testWidgets('manual lyric scrolling pauses and resumes automatic following', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'asmr-player-manual-lyrics-',
    );
    final cues = List.generate(20, (index) {
      final start = index * 2;
      final end = start + 2;
      String time(int second) =>
          '00:00:${second.toString().padLeft(2, '0')}.000';
      return '${time(start)} --> ${time(end)}\nLine $index';
    }).join('\n\n');
    final subtitle = File(
      '${directory.path}${Platform.pathSeparator}lyrics.vtt',
    )..writeAsStringSync('WEBVTT\n\n$cues');
    final track = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'w1',
      trackKey: 'manual-lyrics',
      title: 'Manual lyrics',
      subtitleAttachments: [
        SubtitleAttachment(title: 'lyrics.vtt', url: subtitle.uri.toString()),
      ],
      uri: 'https://media.example/manual.mp3',
    );
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    )..position = Duration.zero;
    await controller.loadQueue([track]);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await pumpSubtitleText(tester, 'Line 0');
      final lyrics = find.byKey(const ValueKey('player-timed-lyrics'));
      final scrollable = find
          .descendant(of: lyrics, matching: find.byType(Scrollable))
          .first;
      final scrollState = tester.state<ScrollableState>(scrollable);

      await tester.drag(lyrics, const Offset(0, -180));
      await tester.pumpAndSettle();
      final manuallySelectedOffset = scrollState.position.pixels;
      expect(manuallySelectedOffset, greaterThan(100));

      final timeIndicator = find.byKey(
        const ValueKey('player-lyric-time-indicator'),
      );
      final indicatorY = tester.getCenter(timeIndicator).dy;
      var nearestVisibleCueIndex = -1;
      var nearestDistance = double.infinity;
      for (var index = 0; index < 20; index++) {
        final line = find.byKey(ValueKey('player-lyric-line-$index'));
        if (line.evaluate().isEmpty) continue;
        final distance = (tester.getCenter(line).dy - indicatorY).abs();
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearestVisibleCueIndex = index;
        }
      }
      expect(nearestVisibleCueIndex, greaterThan(0));
      expect(
        tester.widget<Text>(timeIndicator).data,
        '00:${(nearestVisibleCueIndex * 2).toString().padLeft(2, '0')}',
      );

      controller.position = const Duration(seconds: 20);
      await tester.pump(const Duration(milliseconds: 500));
      expect(scrollState.position.pixels, closeTo(manuallySelectedOffset, 1));

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        scrollState.position.pixels,
        isNot(closeTo(manuallySelectedOffset, 1)),
      );
      expect(tester.widget<Text>(timeIndicator).data, '00:20');

      final lyricsRect = tester.getRect(lyrics);
      await tester.tapAt(Offset(lyricsRect.left + 20, lyricsRect.center.dy));
      await tester.pumpAndSettle();
      expect(audio.lastSeek, isNull);
      expect(find.byKey(const ValueKey('player-cover-return')), findsNothing);
      expect(
        find.byKey(const ValueKey('player-lyrics-toggle')),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });

  testWidgets('full player can switch between sibling subtitle files', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'asmr-player-subtitles-',
    );
    final lrc = File('${directory.path}${Platform.pathSeparator}voice.lrc');
    final vtt = File('${directory.path}${Platform.pathSeparator}voice.mp3.vtt');
    lrc.writeAsStringSync('[00:01.20]LRC line');
    vtt.writeAsStringSync('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nVTT line');

    final track = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'w1',
      trackKey: 'with-multiple-subtitles',
      title: 'Voice',
      lyricsUrl: lrc.uri.toString(),
      subtitleAttachments: [
        SubtitleAttachment(title: 'voice.lrc', url: lrc.uri.toString()),
        SubtitleAttachment(title: 'voice.mp3.vtt', url: vtt.uri.toString()),
      ],
      uri: 'https://media.example/dialogue.mp3',
    );
    final audio = FakeAudioPlaybackService();
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue([track]);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await pumpSubtitleText(tester, 'LRC line');

      expect(find.text('LRC line'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-subtitle-select')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('player-subtitle-select')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('voice.mp3.vtt').last);
      await pumpSubtitleText(tester, 'VTT line');

      expect(find.text('VTT line'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      await tester.runAsync(() async {
        for (var attempt = 0; attempt < 10; attempt++) {
          try {
            await directory.delete(recursive: true);
            return;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
      });
    }
  });

  testWidgets('full player requests artwork with source-scoped media headers', (
    tester,
  ) async {
    const artworkTrack = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'work',
      trackKey: 'protected',
      title: 'Protected work',
      artworkUrl: 'https://api.asmr.one/api/cover/work.jpg',
      uri: 'https://api.asmr.one/api/media/stream/audio',
    );
    final audio = FakeAudioPlaybackService();
    var headerCalls = 0;
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
      headersForMedia: (sourceKey, uri) async {
        expect(sourceKey, 'asmr-one');
        headerCalls++;
        return const {'authorization': 'Bearer player-token'};
      },
    );
    await controller.loadQueue([artworkTrack]);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      expect(headerCalls, 2);
      audio.positions.add(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump();
      expect(headerCalls, 2);
      await controller.play();
      await controller.pause();
      await tester.pumpAndSettle();
      expect(headerCalls, 2);
      final artwork = tester.widget<CachedCoverImage>(
        find.byKey(const ValueKey('player-artwork')),
      );
      final headers = await artwork.headersLoader!(
        artwork.sourceKey!,
        Uri.parse(artworkTrack.artworkUrl!),
      );

      expect(headers['authorization'], 'Bearer player-token');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
      await tester.runAsync(audio.dispose);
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
      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('00:01\nHello'), findsOneWidget);
      await tester.tap(find.text('00:01\nHello'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('sleep-timer-button')),
      );
      await tester.pumpAndSettle();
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

  testWidgets('full player keeps time labels visible without a hide control', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..duration = const Duration(minutes: 1, seconds: 40)
          ..position = const Duration(seconds: 10);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );

      expect(find.text('00:10'), findsOneWidget);
      expect(find.text('01:40'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-time-visibility')),
        findsNothing,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player playback mode menu has three non-shuffle modes', (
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

      await tester.tap(find.byKey(const ValueKey('player-playback-mode')));
      await tester.pumpAndSettle();
      expect(find.text('顺序播放'), findsOneWidget);
      expect(find.text('列表循环'), findsOneWidget);
      expect(find.text('单曲循环'), findsOneWidget);
      expect(find.text('随机播放'), findsNothing);

      await tester.tap(find.text('列表循环'));
      await tester.pumpAndSettle();
      expect(controller.playbackMode, PlaybackMode.repeatList);
      expect(audio.playbackMode, PlaybackMode.repeatList);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player commits a progress drag only once on release', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..duration = const Duration(seconds: 100);
    await controller.loadQueue(queue);
    controller.duration = const Duration(seconds: 100);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      final sliderRect = tester.getRect(
        find.byKey(const ValueKey('player-progress')),
      );
      final gesture = await tester.startGesture(
        Offset(sliderRect.left + 8, sliderRect.center.dy),
      );
      await gesture.moveTo(
        Offset(sliderRect.left + sliderRect.width * 0.8, sliderRect.center.dy),
      );
      await tester.pump();
      expect(audio.seekCalls, 0);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(audio.seekCalls, 1);
      expect(audio.lastSeek!.inSeconds, inInclusiveRange(78, 82));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('long player title scrolls across its fixed header on tap', (
    tester,
  ) async {
    const title =
        'A very long audio title that cannot fit in the player header in one line';
    final controller =
        PlaybackController(
            works: FakeWorkRepository(source),
            audio: FakeAudioPlaybackService(),
          )
          ..queue = [
            const AudioTrack(
              rj: 'RJ001234',
              sourceKey: 'asmr-one',
              sourceId: 'w1',
              trackKey: 'long-title',
              title: title,
              uri: 'https://media.example/long-title.mp3',
            ),
          ];
    await controller.loadQueue(controller.queue);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      final scrollable = find.descendant(
        of: find.byKey(const ValueKey('player-track-title')),
        matching: find.byType(Scrollable),
      );
      final state = tester.state<ScrollableState>(scrollable);
      expect(state.position.maxScrollExtent, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('player-track-title-tap')));
      await tester.pumpAndSettle();
      expect(state.position.pixels, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('player-track-title-tap')));
      await tester.pumpAndSettle();
      expect(state.position.pixels, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('player chapter title is not translated from the player', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    const track = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'w1',
      trackKey: 'japanese-title',
      title: '日本語の章タイトル',
      uri: 'https://media.example/japanese-title.mp3',
    );
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue([track]);
    final provider = _PrefixTranslationProvider();
    final translations = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: TranslationServiceScope(
            service: translations,
            child: FullPlayerScreen(controller: controller),
          ),
        ),
      );
      expect(find.text('日本語の章タイトル'), findsOneWidget);
      expect(provider.requests, isEmpty);

      await tester.longPress(
        find.byKey(const ValueKey('player-track-title-tap')),
      );
      await tester.pumpAndSettle();
      expect(find.text('日本語の章タイトル'), findsOneWidget);
      expect(find.text('译：日本語の章タイトル'), findsNothing);
      expect(provider.requests, isEmpty);
      expect(controller.currentTrack?.trackKey, 'japanese-title');
      expect(audio.seekCalls, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('subtitle translation is manual and can return to original', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    const track = AudioTrack(
      rj: 'RJ001234',
      sourceKey: 'asmr-one',
      sourceId: 'w1',
      trackKey: 'japanese-subtitle',
      title: 'Subtitle chapter',
      lyrics: '日本語字幕の内容',
      uri: 'https://media.example/japanese-subtitle.mp3',
    );
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: audio,
    );
    await controller.loadQueue([track]);
    final provider = _PrefixTranslationProvider();
    final translations = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: TranslationServiceScope(
            service: translations,
            child: FullPlayerScreen(controller: controller),
          ),
        ),
      );
      expect(provider.requests, isEmpty);
      await tester.pumpAndSettle();
      final translateButton = find.byKey(
        const ValueKey('player-subtitle-translate'),
      );
      expect(translateButton, findsOneWidget);
      expect(
        find.ancestor(
          of: translateButton,
          matching: find.byKey(const ValueKey('player-secondary-actions')),
        ),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(translateButton).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('player-lyrics-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('日本語字幕の内容'), findsOneWidget);
      expect(translateButton, findsOneWidget);
      expect(
        find.ancestor(
          of: translateButton,
          matching: find.byKey(const ValueKey('player-secondary-actions')),
        ),
        findsOneWidget,
      );
      final progressRect = tester.getRect(
        find.byKey(const ValueKey('player-progress')),
      );
      expect(
        tester.getRect(translateButton).bottom,
        lessThan(progressRect.top),
      );
      expect(provider.requests, isEmpty);

      await tester.tap(translateButton);
      await tester.pumpAndSettle();
      expect(find.text('译：日本語字幕の内容'), findsOneWidget);
      expect(provider.requests, ['日本語字幕の内容']);

      await tester.tap(translateButton);
      await tester.pumpAndSettle();
      expect(find.text('日本語字幕の内容'), findsOneWidget);
      expect(controller.currentTrack?.trackKey, 'japanese-subtitle');
      expect(audio.seekCalls, 0);

      await tester.tap(find.byKey(const ValueKey('player-cover-return')));
      await tester.pumpAndSettle();
      expect(translateButton, findsOneWidget);
      expect(
        find.ancestor(
          of: translateButton,
          matching: find.byKey(const ValueKey('player-secondary-actions')),
        ),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('subtitle translation stays dim and disabled without Japanese', (
    tester,
  ) async {
    final controller = PlaybackController(
      works: FakeWorkRepository(source),
      audio: FakeAudioPlaybackService(),
    );
    await controller.loadQueue([
      const AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: 'w1',
        trackKey: 'chinese-subtitle',
        title: '中文章节',
        lyrics: '这是中文字幕',
        uri: 'https://media.example/chinese-subtitle.mp3',
      ),
    ]);

    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      final translateButton = find.byKey(
        const ValueKey('player-subtitle-translate'),
      );
      expect(translateButton, findsOneWidget);
      expect(tester.widget<IconButton>(translateButton).onPressed, isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('full player marks and clears an A-B repeat segment', (
    tester,
  ) async {
    final audio = FakeAudioPlaybackService();
    final controller =
        PlaybackController(works: FakeWorkRepository(source), audio: audio)
          ..queue = queue
          ..position = const Duration(seconds: 12);
    await controller.loadQueue(queue);
    controller.position = const Duration(seconds: 12);
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      final loopButton = find.byKey(const ValueKey('player-segment-loop'));

      await tester.tap(loopButton);
      await tester.pumpAndSettle();
      expect(controller.segmentLoopStart, const Duration(seconds: 12));
      expect(find.byTooltip('标记 B 点（A 00:12）'), findsOneWidget);

      controller.position = const Duration(seconds: 24);
      controller.notifyListeners();
      await tester.pump();
      await tester.tap(loopButton);
      await tester.pumpAndSettle();
      expect(controller.segmentLoopEnd, const Duration(seconds: 24));
      expect(find.byTooltip('关闭 A-B 循环（A 00:12 · B 00:24）'), findsOneWidget);

      await tester.tap(loopButton);
      await tester.pumpAndSettle();
      expect(controller.segmentLoopStart, isNull);
      expect(controller.segmentLoopEnd, isNull);
    } finally {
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

Future<void> pumpSubtitleText(WidgetTester tester, String expected) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (find.text(expected).evaluate().isNotEmpty) return;
  }
}

class FakeWorkRepository implements WorkRepository {
  FakeWorkRepository(this.source);

  final SourceWork source;
  bool favorite = false;

  @override
  Future<List<Work>> listLibrary() async => const [];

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
  int seekCalls = 0;
  Uri? lastLoadedUri;
  String? loadFailure;
  String? playFailure;
  Future<void>? playCompletion;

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

  PlaybackMode playbackMode = PlaybackMode.sequence;

  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {
    playbackMode = mode;
  }

  @override
  Future<void> play() async {
    if (playFailure != null) throw StateError(playFailure!);
    playing.add(true);
    await playCompletion;
  }

  @override
  Future<void> pause() async {
    playing.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls++;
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

class _PrefixTranslationProvider implements TranslationProvider {
  final List<String> requests = [];

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    requests.add(text);
    return '译：$text';
  }
}
