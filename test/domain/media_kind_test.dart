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

  test('attaches the JapaneseASMR Referer to verified source media hosts', () {
    expect(mediaRequestHeaders(Uri.parse('https://japaneseasmr.com/a')), {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(mediaRequestHeaders(Uri.parse('https://weeab0o.xyz/a')), {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(mediaRequestHeaders(Uri.parse('https://v.weeab0o.xyz/a.m3u8')), {
      'Referer': 'https://japaneseasmr.com/',
    });
    expect(mediaRequestHeaders(Uri.parse('https://pic.weeabo0.xyz/a')), {
      'Referer': 'https://japaneseasmr.com/',
    });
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
}
