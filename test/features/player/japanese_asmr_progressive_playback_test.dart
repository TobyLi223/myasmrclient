import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;

import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';

void main() {
  test(
    'Japanese ASMR progressive tracks opt into interactive verification',
    () {
      final source = audioSourceForQueueItem(
      AudioQueueItem(
          uri: Uri.parse('https://v.weeab0o.xyz/fixture/track.m4a'),
          headers: {'Referer': 'https://japaneseasmr.com/'},
          id: '$japaneseAsmrSourceKey:153271:main',
          title: 'fixture',
          album: 'fixture',
        ),
      );

      expect(source, isA<ja.ProgressiveAudioSource>());
      expect(
        (source as ja.ProgressiveAudioSource).allowInteractiveVerification,
        isTrue,
      );
    },
  );

  test('ordinary progressive tracks keep the normal request path', () {
    final source = audioSourceForQueueItem(
      AudioQueueItem(
        uri: Uri.parse('https://example.com/fixture/track.m4a'),
        headers: {},
        id: 'eara:fixture:main',
        title: 'fixture',
        album: 'fixture',
      ),
    );

    expect(source, isA<ja.ProgressiveAudioSource>());
    expect(
      (source as ja.ProgressiveAudioSource).allowInteractiveVerification,
      isFalse,
    );
  });
}
