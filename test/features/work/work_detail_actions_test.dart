import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:asmr_client/data/local/local_subtitle_library.dart';
import 'package:asmr_client/data/remote/eara_parser.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/features/media/media_file_service.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'uses an imported local subtitle for its matching audio track',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'work-detail-subtitles',
      );
      try {
        final archive = Archive()
          ..addFile(
            ArchiveFile.string(
              'RJ009876/01 Whisper.lrc',
              '[00:00.00]Imported line',
            ),
          );
        final subtitles = LocalSubtitleLibrary(storageDirectory: directory);
        await subtitles.importZip(
          Uint8List.fromList(ZipEncoder().encode(archive)),
        );
        const source = SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '9876',
          rj: 'RJ009876',
          title: 'Whisper work',
          tracks: [
            TrackNode(
              trackKey: 'audio',
              parentKey: null,
              title: '01 Whisper.mp3',
              type: 'audio',
              streamUrl: 'https://api.asmr.one/api/media/stream/hash',
              sortOrder: 0,
            ),
          ],
        );

        final queue = audioTracksForSource(source, subtitleLibrary: subtitles);

        expect(queue.single.lyrics, '[00:00.00]Imported line');
        expect(queue.single.lyricsUrl, isNull);
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  test('work detail audio action queues only playable audio nodes', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '1',
      rj: 'RJ001234',
      title: 'Rain Work',
      tracks: [
        TrackNode(
          trackKey: 'a',
          parentKey: null,
          title: 'Voice',
          type: 'audio',
          streamUrl: 'https://cdn.test/track/a.mp3',
          extraJson: '{"lyrics":"line one\\nline two"}',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'lyric',
          parentKey: null,
          title: 'a.lrc',
          type: 'text/plain',
          streamUrl: 'https://cdn.test/track/a.lrc',
          sortOrder: 5,
        ),
        TrackNode(
          trackKey: 'v',
          parentKey: null,
          title: 'Clip',
          type: 'video',
          streamUrl: 'https://cdn.test/a.mp4',
          sortOrder: 1,
        ),
        TrackNode(
          trackKey: 'i',
          parentKey: null,
          title: 'Cover',
          type: 'image',
          streamUrl: 'https://cdn.test/a.jpg',
          sortOrder: 2,
        ),
        TrackNode(
          trackKey: 'f',
          parentKey: null,
          title: 'Folder',
          type: 'folder',
          streamUrl: 'https://cdn.test/a.mp3',
          sortOrder: 3,
        ),
        TrackNode(
          trackKey: 'u',
          parentKey: null,
          title: 'Unknown',
          type: 'future_kind',
          streamUrl: 'https://cdn.test/a.zzz',
          sortOrder: 4,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(queue.single.trackKey, 'a');
    expect(queue.single.album, 'Rain Work');
    expect(queue.single.lyrics, 'line one\nline two');
    expect(queue.single.lyricsUrl, 'https://cdn.test/track/a.lrc');
  });

  test(
    'Eara playback prefers its media download URL except for chapter URLs',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-1',
        rj: 'RJ001235',
        title: 'Eara work',
        tracks: [
          TrackNode(
            trackKey: 'regular',
            parentKey: null,
            title: 'Regular.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream/regular.mp3',
            downloadUrl: 'https://media.earaasmr.com/download/regular.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'chapter',
            parentKey: null,
            title: 'Chapter.mp3',
            type: 'audio',
            streamUrl:
                'https://media.earaasmr.com/stream/chapter.mp3#eara-chapter=1',
            downloadUrl: 'https://media.earaasmr.com/download/chapter.mp3',
            sortOrder: 1,
          ),
          TrackNode(
            trackKey: 'fallback',
            parentKey: null,
            title: 'Fallback.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream/fallback.mp3',
            sortOrder: 2,
          ),
        ],
      );

      expect(audioTracksForSource(source).map((track) => track.uri).toList(), [
        'https://media.earaasmr.com/download/regular.mp3',
        'https://media.earaasmr.com/stream/chapter.mp3#eara-chapter=1',
        'https://media.earaasmr.com/stream/fallback.mp3',
      ]);
    },
  );

  test('Eara playback selects the download candidate from parsed fields', () {
    final track = const EaraParser().parseTracks('''
          [{
            "id":"regular",
            "type":"audio",
            "title":"Regular.mp3",
            "streamUrl":"https://media.test/stream.mp3",
            "mediaUrl":"https://media.test/download.mp3"
          }]
        ''').single;

    expect(
      playbackUrlForTrack(track, sourceKey: 'eara'),
      'https://media.test/download.mp3',
    );
  });

  test('Eara chapters keep the verified v.weeab0o.xyz playback URL', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '153256',
      rj: 'RJ01778894',
      title: 'Eara work',
      tracks: [
        TrackNode(
          trackKey: 'chapter-1',
          parentKey: 'folder',
          title: '01_施術をはじめます.m4a',
          type: 'audio',
          streamUrl: 'https://v.weeab0o.xyz/RJ01778894.m3u8#eara-chapter=0,190000&file=01.m4a',
          sortOrder: 0,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(Uri.parse(queue.single.uri).host, 'v.weeab0o.xyz');
    expect(queue.single.uri, contains('#eara-chapter=0,190000'));
  });

  test('Eara M4A chapters backed by HLS playlists enter the audio queue', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '153256',
      rj: 'RJ01778894',
      title: 'Eara work',
      tracks: [
        TrackNode(
          trackKey: 'chapter-2',
          parentKey: 'folder',
          title: 'Chapter 2',
          type: 'file',
          mimeType: 'application/x-mpegURL',
          streamUrl:
              'https://v.weeab0o.xyz/RJ01778894.m3u8'
              '#eara-chapter=190000,1355000&file=02.m4a',
          sortOrder: 0,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(queue.single.trackKey, 'chapter-2');
    expect(queue.single.uri, contains('.m3u8#eara-chapter=190000,1355000'));
  });

  test('Eara playback refuses JapaneseASMR page URLs as media targets', () {
    const track = TrackNode(
      trackKey: 'bad',
      parentKey: null,
      title: 'Track.mp3',
      type: 'audio',
      streamUrl: 'https://japaneseasmr.com/153256/track.mp3',
      sortOrder: 0,
    );

    expect(playbackUrlForTrack(track, sourceKey: 'eara'), isNull);
  });

  test('ASMR.ONE uses the low-quality stream for data-saving playback', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '101',
      rj: 'RJ001236',
      title: 'ASMR.ONE work',
      tracks: [
        TrackNode(
          trackKey: 'one',
          parentKey: null,
          title: 'Track.mp3',
          type: 'audio',
          streamUrl: 'https://media.asmr.one/stream.mp3',
          downloadUrl: 'https://media.asmr.one/download.mp3',
          extraJson: '{"low_quality_stream_url":"https://media.asmr.one/stream-low.mp3"}',
          sortOrder: 0,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.uri,
      'https://media.asmr.one/stream.mp3',
    );
    expect(
      audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
      'https://media.asmr.one/stream-low.mp3',
    );
  });

  test('ASMR.ONE data-saving playback falls back when no variant exists', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '102',
      rj: 'RJ001237',
      title: 'ASMR.ONE work without variant',
      tracks: [
        TrackNode(
          trackKey: 'one',
          parentKey: null,
          title: 'Track.mp3',
          type: 'audio',
          streamUrl: 'https://media.asmr.one/stream.mp3',
          extraJson: '{"lowQualityStreamUrl":" "}',
          sortOrder: 0,
        ),
      ],
    );

    expect(
      audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
      'https://media.asmr.one/stream.mp3',
    );
  });

  test(
    'other sources keep their existing stream with low-quality metadata',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-2',
        rj: 'RJ001238',
        title: 'Eara work',
        tracks: [
          TrackNode(
            trackKey: 'one',
            parentKey: null,
            title: 'Track.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream.mp3',
            downloadUrl: 'https://media.earaasmr.com/download.mp3',
            extraJson:
                '{"lowQualityStreamUrl":"https://media.earaasmr.com/low.mp3"}',
            sortOrder: 0,
          ),
        ],
      );

      expect(
        audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
        'https://media.earaasmr.com/download.mp3',
      );
    },
  );

  test('recognizes common text documents for in-app reading', () {
    const text = TrackNode(
      trackKey: 'readme',
      parentKey: null,
      title: 'Read me',
      type: 'unknown',
      streamUrl: 'https://cdn.test/readme.txt',
      sortOrder: 0,
    );
    const subtitle = TrackNode(
      trackKey: 'subtitle',
      parentKey: null,
      title: 'Subtitle',
      type: 'unknown',
      mimeType: 'text/plain; charset=utf-8',
      downloadUrl: 'https://cdn.test/caption',
      sortOrder: 1,
    );
    const binary = TrackNode(
      trackKey: 'binary',
      parentKey: null,
      title: 'Archive',
      type: 'unknown',
      streamUrl: 'https://cdn.test/archive.bin',
      sortOrder: 2,
    );

    expect(isTextDocumentTrack(text), isTrue);
    expect(isTextDocumentTrack(subtitle), isTrue);
    expect(isTextDocumentTrack(binary), isFalse);
  });

  test(
    'matches subtitles by basename and does not reuse ambiguous siblings',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: '2',
        rj: 'RJ005678',
        title: 'Two Tracks',
        tracks: [
          TrackNode(
            trackKey: 'audio-one',
            parentKey: 'folder',
            title: '001.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/001.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'audio-two',
            parentKey: 'folder',
            title: '002.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/002.mp3',
            sortOrder: 1,
          ),
          TrackNode(
            trackKey: 'subtitle-one',
            parentKey: 'folder',
            title: '001.lrc',
            type: 'text/plain',
            streamUrl: 'https://cdn.test/001.lrc',
            sortOrder: 2,
          ),
          TrackNode(
            trackKey: 'subtitle-two',
            parentKey: 'folder',
            title: '002.srt',
            type: 'text/plain',
            streamUrl: 'https://cdn.test/002.srt',
            sortOrder: 3,
          ),
        ],
      );

      final queue = audioTracksForSource(source);

      expect(queue.map((track) => track.lyricsUrl).toList(), [
        'https://cdn.test/001.lrc',
        'https://cdn.test/002.srt',
      ]);
    },
  );
}
