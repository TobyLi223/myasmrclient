import 'package:asmr_client/domain/media_kind.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:flutter_test/flutter_test.dart';

TrackNode node({String type = 'unknown', String? url, String? mime}) =>
    TrackNode(
      trackKey: '1',
      parentKey: null,
      title: 'sample',
      type: type,
      streamUrl: url,
      mimeType: mime,
      sortOrder: 0,
    );

void main() {
  test('compacts persisted track metadata to consumed fields', () {
    final compact = compactTrackExtraJson({
      'stream_url': 'https://cdn.test/full.mp3',
      'stream_low_quality_url': 'https://cdn.test/low.mp3',
      'lyrics': 'line one',
      'unused_nested_payload': {'large': List.filled(20, 'x')},
    });

    expect(compact, isNotNull);
    expect(compact, contains('stream_low_quality_url'));
    expect(compact, contains('lyrics'));
    expect(compact, isNot(contains('unused_nested_payload')));
  });

  test('classifies explicit source node kinds and keeps unknown visible', () {
    expect(classifyMedia(node(type: 'audio')), MediaKind.audio);
    expect(classifyMedia(node(type: 'video')), MediaKind.video);
    expect(classifyMedia(node(type: 'image')), MediaKind.image);
    expect(classifyMedia(node(type: 'folder')), MediaKind.folder);
    expect(classifyMedia(node(type: 'future_kind')), MediaKind.unknown);
  });

  test('classifies MIME aliases preserved in raw track metadata', () {
    expect(classifyMedia(node(type: 'future_kind')), MediaKind.unknown);
    final image = TrackNode(
      trackKey: '2',
      parentKey: null,
      title: 'scan',
      type: 'file',
      sortOrder: 0,
      extraJson: '{"mime_type":"image/webp"}',
    );
    final audio = TrackNode(
      trackKey: '3',
      parentKey: null,
      title: 'voice',
      type: 'file',
      sortOrder: 0,
      mimeType: 'audio/mpeg',
    );
    expect(classifyMedia(image), MediaKind.image);
    expect(classifyMedia(audio), MediaKind.audio);
  });

  test('classifies common URL extensions while ignoring query parameters', () {
    expect(
      classifyMedia(node(url: 'https://cdn.test/a.mp4?token=x')),
      MediaKind.video,
    );
    expect(
      classifyMedia(node(url: 'https://cdn.test/a.webp?token=x')),
      MediaKind.image,
    );
    expect(
      classifyMedia(node(url: 'https://cdn.test/a.mp3?token=x')),
      MediaKind.audio,
    );
    expect(
      classifyMedia(node(url: 'https://cdn.test/playlist.m3u8')),
      MediaKind.unknown,
    );
  });

  test('attaches the JapaneseASMR Referer to trusted audio media', () {
    expect(
      mediaRequestHeaders(
        Uri.parse('https://japaneseasmr.com/a'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://weeab0o.xyz/a'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://v.weeab0o.xyz/a.m3u8'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://pic.weeabo0.xyz/a'),
        sourceKey: 'japanese-asmr',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://v.weeab0o.xyz/a.m3u8'),
        sourceKey: 'eara',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://v.weeab0o.xyz/a.m4a'),
        sourceKey: 'eara',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://v.weeab0o.xyz/readme.txt'),
        sourceKey: 'eara',
      ),
      isEmpty,
    );
    expect(
      mediaRequestHeaders(Uri.parse('https://v.weeab0o.xyz/a.m3u8')),
      isEmpty,
    );
    expect(
      mediaRequestHeaders(Uri.parse('https://pic.weeabo0.xyz.evil/a')),
      isEmpty,
    );
    expect(
      mediaRequestHeaders(Uri.parse('https://x.pic.weeabo0.xyz/a')),
      isEmpty,
    );
    expect(
      mediaRequestHeaders(Uri.parse('https://weeab0o.xyz.evil/a')),
      isEmpty,
    );
    expect(mediaRequestHeaders(Uri.parse('https://xweeab0o.xyz/a')), isEmpty);
    expect(
      mediaRequestHeaders(Uri.parse('https://japaneseasmr.com.evil/a')),
      isEmpty,
    );
  });

  test('attaches the Eara Referer to shared CDN images only', () {
    expect(
      mediaRequestHeaders(
        Uri.parse('https://pic.weeabo0.xyz/RJ01784736_img_main.jpg?size=large'),
        sourceKey: 'eara',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://pic.weeabo0.xyz/RJ01784736_img_main.WEBP'),
        sourceKey: 'eara',
      ),
      {'Referer': 'https://japaneseasmr.com/'},
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://cdn.example.test/RJ01784736_img_main.jpg'),
        sourceKey: 'eara',
      ),
      isEmpty,
    );
    expect(
      mediaRequestHeaders(
        Uri.parse('https://pic.weeabo0.xyz/RJ01784736_img_main.jpg'),
        sourceKey: 'other-source',
      ),
      isEmpty,
    );
  });
}
