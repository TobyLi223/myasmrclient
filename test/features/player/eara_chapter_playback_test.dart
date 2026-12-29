import 'package:asmr_client/domain/eara_chapter_reference.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;

void main() {
  test('Eara chapter media strips the fragment and clips the HLS item', () {
    final source = audioSourceForQueueItem(
      AudioQueueItem(
        uri: Uri.parse(
          'https://v.weeab0o.xyz/RJ01778894.m3u8'
          '#eara-chapter=190000,1355000&file=02.m4a',
        ),
        headers: const {'Referer': 'https://japaneseasmr.com/'},
        id: 'eara:153256:chapter-2',
        title: '02.m4a',
        album: 'Eara work',
      ),
    );

    expect(source, isA<ja.ClippingAudioSource>());
    final clipping = source as ja.ClippingAudioSource;
    expect(clipping.start, const Duration(milliseconds: 190000));
    expect(clipping.end, const Duration(milliseconds: 1355000));
    expect(clipping.child, isA<ja.HlsAudioSource>());
    expect((clipping.child as ja.HlsAudioSource).headers, {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(clipping.child.uri.host, 'v.weeab0o.xyz');
    expect(clipping.child.uri.path, '/RJ01778894.m3u8');
    expect(clipping.child.uri.hasFragment, isFalse);
    expect(
      (clipping.child as ja.HlsAudioSource).cacheNamespace,
      'eara:153256:chapter-2',
    );
  });

  test('ordinary media URLs remain unclipped and unchanged', () {
    final source = audioSourceForQueueItem(
      AudioQueueItem(
        uri: Uri.parse('https://media.example/track.mp3'),
        headers: {},
        id: 'eara:1:track',
        title: 'Track',
        album: 'Work',
      ),
    );

    expect(source, isA<ja.UriAudioSource>());
    expect((source as ja.UriAudioSource).uri.host, 'media.example');
  });

  test('Japanese ASMR HLS playback opts into media verification', () {
    final source = audioSourceForQueueItem(
      AudioQueueItem(
        uri: Uri.parse('https://v.weeab0o.xyz/track.m3u8'),
        headers: const {'Referer': 'https://japaneseasmr.com/'},
        id: 'japanese-asmr:153431:audio',
        title: 'Track',
        album: 'Work',
      ),
    );

    expect(source, isA<ja.HlsAudioSource>());
    expect((source as ja.HlsAudioSource).allowInteractiveVerification, isTrue);
  });

  test('Eara final chapter keeps its open-ended range', () {
    final source = audioSourceForQueueItem(
      AudioQueueItem(
        uri: Uri.parse(
          'https://v.weeab0o.xyz/RJ01707048.m3u8'
          '#eara-chapter=106000,&file=02.m4a',
        ),
        headers: const {'Referer': 'https://japaneseasmr.com/'},
        id: 'eara:150867:chapter-2',
        title: '02.m4a',
        album: 'Eara work',
      ),
    );

    expect(source, isA<ja.ClippingAudioSource>());
    final clipping = source as ja.ClippingAudioSource;
    expect(clipping.start, const Duration(milliseconds: 106000));
    expect(clipping.end, isNull);
    expect(clipping.child.uri.hasFragment, isFalse);
  });

  test('invalid chapter ranges are not interpreted as clipping metadata', () {
    expect(
      EaraChapterReference.parse(
        Uri.parse('https://v.weeab0o.xyz/a.m3u8#eara-chapter=20,10'),
      ),
      isNull,
    );
    expect(
      EaraChapterReference.parse(
        Uri.parse('https://v.weeab0o.xyz/a.m3u8#eara-chapter=bad,'),
      ),
      isNull,
    );
  });
}
