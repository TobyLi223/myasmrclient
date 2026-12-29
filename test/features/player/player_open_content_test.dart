import 'dart:io';

import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/player/full_player_screen.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/widgets/cached_cover_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'player_widgets_test.dart'
    show FakeAudioPlaybackService, FakeWorkRepository;

const _source = SourceWork(
  sourceKey: 'asmr-one',
  sourceId: 'w1',
  rj: 'RJ001234',
  title: 'Work',
);

void main() {
  testWidgets('inactive player panes wait until the listener opens them', (
    tester,
  ) async {
    final controller = _controller(
      const AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: 'w1',
        trackKey: '1',
        title: 'Track one',
        lyrics: 'First line\nSecond line',
        uri: 'https://media.example/1.mp3',
      ),
    );
    try {
      await tester.pumpWidget(
        MaterialApp(home: FullPlayerScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      final lyrics = find.text('First line\nSecond line', skipOffstage: false);
      final queue = find.byKey(
        const ValueKey('player-queue-list'),
        skipOffstage: false,
      );
      expect(lyrics, findsNothing);
      expect(queue, findsNothing);

      await tester.tap(find.byKey(const ValueKey('player-artwork-toggle')));
      await tester.pumpAndSettle();
      final lyricsElement = tester.element(lyrics);
      await tester.tap(find.byKey(const ValueKey('player-cover-return')));
      await tester.pumpAndSettle();
      expect(tester.element(lyrics), same(lyricsElement));

      final queueButton = find.byKey(const ValueKey('player-queue-toggle'));
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      final queueElement = tester.element(queue);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(tester.element(queue), same(queueElement));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });

  testWidgets('cover loads while opening but the blur waits for the route', (
    tester,
  ) async {
    final controller = _controller(
      const AudioTrack(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: 'w1',
        trackKey: '1',
        title: 'Track one',
        artworkUrl: 'https://media.example/cover.jpg',
        uri: 'https://media.example/1.mp3',
      ),
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  PageRouteBuilder<void>(
                    transitionDuration: const Duration(milliseconds: 300),
                    pageBuilder: (_, _, _) =>
                        FullPlayerScreen(controller: controller),
                  ),
                ),
                child: const Text('Open player'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open player'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final cover = tester.widget<CachedCoverImage>(
        find.byKey(const ValueKey('player-artwork')),
      );
      cover.onFileLoaded!(File('assets/cover_placeholder_thumb.jpg'));
      await tester.pump();
      final blur = find.descendant(
        of: find.byKey(const ValueKey('player-dynamic-backdrop')),
        matching: find.byType(ImageFiltered),
      );
      expect(blur, findsNothing);

      await tester.pumpAndSettle();
      expect(blur, findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.dispose);
    }
  });
}

PlaybackController _controller(AudioTrack track) => PlaybackController(
  works: FakeWorkRepository(_source),
  audio: FakeAudioPlaybackService(),
)..queue = [track];
