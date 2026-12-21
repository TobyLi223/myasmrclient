import 'dart:async';
import 'dart:convert';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_parser.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/media/media_file_service.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DetailTokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> saveToken(String token) async {}
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('long pressing favorite opens the local folder selector', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    final collectionId = await tester.runAsync(() async {
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-collection',
          rj: 'RJ000099',
          title: 'Folder selection work',
        ),
      );
      await repository.setFavorite('RJ000099', true, sourceKey: 'eara');
      final id = await repository.createSavedCollection('雨声精选');
      await repository.setSavedCollectionMembership(id, 'RJ000099', true);
      return id;
    });
    final work = (await tester.runAsync(() => repository.getWork('RJ000099')))!;

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
          favoriteSourceKey: 'eara',
        ),
      ),
    );
    await tester.pump();

    await tester.longPress(find.byKey(const ValueKey('favorite-RJ000099')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('管理收藏位置'), findsOneWidget);
    expect(find.text('本地收藏'), findsOneWidget);
    expect(find.text('雨声精选'), findsOneWidget);
    expect(find.byKey(const ValueKey('favorite-target-local')), findsOneWidget);
    expect(
      find.byKey(ValueKey('favorite-target-collection-$collectionId')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('favorite-dialog-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(database.close);
  });

  testWidgets(
    'long pressing ASMR.ONE favorite exposes the official favourites folder',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final requests = <http.Request>[];
      final account = AsmrOneAccountController(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
        sessionStore: _DetailTokenStore(),
        works: repository,
        database: database,
      )..token = 'session-token';
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '239',
        rj: 'RJ000239',
        title: 'Official folder target',
      );
      await tester.runAsync(() => repository.upsertSourceWork(source));
      final work = (await tester.runAsync(
        () => repository.getWork('RJ000239'),
      ))!;

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: work,
            repository: repository,
            onChanged: () async {},
            account: account,
            favoriteSourceKey: 'asmr-one',
          ),
        ),
      );
      await tester.longPress(find.byKey(const ValueKey('favorite-RJ000239')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final officialTarget = find.byKey(
        const ValueKey('favorite-target-official-favourites'),
      );
      expect(find.text('官方收藏夹'), findsOneWidget);
      expect(find.text('ASMR.ONE 云端歌单'), findsNothing);
      await tester.tap(find.text('官方收藏夹'));
      await tester.pump();
      expect(tester.widget<CheckboxListTile>(officialTarget).value, isTrue);
      await tester.tap(find.byKey(const ValueKey('favorite-dialog-confirm')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final reviewRequests = requests
          .where((request) => request.url.path == '/api/review')
          .toList();
      expect(reviewRequests, hasLength(1));
      expect(jsonDecode(reviewRequests.single.body), {
        'work_id': 239,
        'progress': 'marked',
      });
      expect(
        (await tester.runAsync(() => repository.getWork('RJ000239')))!
            .localFavoriteSources,
        isEmpty,
      );
      account.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'detail stays open while source files load and shows them after',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final tracksCompleter = Completer<SourceWork>();
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-async',
        rj: 'RJ000100',
        title: 'Async files',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: const Work(
              rj: 'RJ000100',
              title: 'Async files',
              sourceWorks: [source],
              isFavorite: false,
            ),
            repository: repository,
            onChanged: () async {},
            initialSourceKey: 'eara',
            onLoadSourceTracks: (_) => tracksCompleter.future,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('来源与文件'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('work-detail-track-loading')),
        findsOneWidget,
      );
      expect(find.text('暂无文件列表'), findsNothing);

      tracksCompleter.complete(
        source.copyWith(
          tracks: const [
            TrackNode(
              trackKey: 'voice',
              parentKey: null,
              title: 'Loaded voice.mp3',
              type: 'audio',
              sortOrder: 0,
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Loaded voice.mp3'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('work-detail-track-loading')),
        findsNothing,
      );
      await tester.runAsync(database.close);
    },
  );

  testWidgets('detail duration keeps clock format with a tight schedule icon', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000001',
      title: 'Duration detail',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'RJ000001',
          rj: 'RJ000001',
          title: 'Duration detail',
          tracks: [
            TrackNode(
              trackKey: 'track',
              parentKey: null,
              title: 'Track',
              type: 'audio',
              duration: Duration(hours: 1, minutes: 2),
              streamUrl: 'https://media.test/track.mp3',
              sortOrder: 0,
            ),
          ],
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('总时长：1:02:00'), findsOneWidget);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
    expect(tester.getSize(find.byIcon(Icons.schedule)).width, lessThan(20));

    await tester.runAsync(database.close);
  });

  test('uses the matching subtitle track supplied by the work source', () {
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
        TrackNode(
          trackKey: 'subtitle',
          parentKey: null,
          title: '01 Whisper.lrc',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/subtitle',
          sortOrder: 1,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue.single.lyrics, isNull);
    expect(
      queue.single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/subtitle',
    );
  });

  test('associates extensionless ASMR.ONE WebVTT tracks by MIME type', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9877',
      rj: 'RJ009877',
      title: 'Captioned work',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'folder',
          title: '01 Voice.mp3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/audio-hash',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'caption',
          parentKey: 'folder',
          title: 'Japanese captions',
          type: 'text/vtt',
          mimeType: 'text/vtt; charset=utf-8',
          streamUrl: 'https://api.asmr.one/api/media/stream/vtt-hash',
          sortOrder: 1,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/vtt-hash',
    );
  });

  test('associates ASMR.ONE TXT subtitle tracks', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9878',
      rj: 'RJ009878',
      title: 'Text caption work',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'folder',
          title: '01 Voice.mp3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/audio-hash',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'caption',
          parentKey: 'folder',
          title: 'captions.txt',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/txt-hash',
          sortOrder: 1,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/txt-hash',
    );
  });

  test('Eara playback does not attach unsupported lyrics or subtitles', () {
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
    expect(queue.single.lyrics, isNull);
    expect(queue.single.lyricsUrl, isNull);
  });

  testWidgets('tapping a non-first track keeps its index for both sources', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);

    for (final sourceKey in const ['eara', 'asmr-one']) {
      final audio = _TrackSelectionAudioService();
      final playback = PlaybackController(works: repository, audio: audio);
      final sourceId = sourceKey == 'eara' ? 'RJ000200' : '200';
      final selectedSource = SourceWork(
        sourceKey: sourceKey,
        sourceId: sourceId,
        rj: 'RJ000200',
        title: 'Two tracks',
        tracks: [
          TrackNode(
            trackKey: 'first',
            parentKey: null,
            title: 'First track.mp3',
            type: 'audio',
            streamUrl: sourceKey == 'eara'
                ? 'https://media.earaasmr.com/first.mp3'
                : 'https://media.asmr.one/first.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'second',
            parentKey: null,
            title: 'Second track.mp3',
            type: 'audio',
            streamUrl: sourceKey == 'eara'
                ? 'https://media.earaasmr.com/second.mp3'
                : 'https://media.asmr.one/second.mp3',
            sortOrder: 1,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: Work(
              rj: 'RJ000200',
              title: 'Two tracks',
              sourceWorks: [selectedSource],
              isFavorite: false,
            ),
            repository: repository,
            onChanged: () async {},
            playback: playback,
            initialSourceKey: sourceKey,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final secondTrack = find.byKey(ValueKey('track-$sourceKey-second'));
      await tester.ensureVisible(secondTrack);
      await tester.tap(secondTrack);
      await tester.pumpAndSettle();

      expect(audio.initialIndex, 1, reason: '$sourceKey second track');
      expect(audio.items.map((item) => item.id).toList(), [
        '$sourceKey:$sourceId:first',
        '$sourceKey:$sourceId:second',
      ]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(playback.dispose);
      await tester.runAsync(audio.dispose);
    }

    await tester.runAsync(database.close);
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
        sourceKey: 'asmr-one',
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

  test(
    'audio queue follows track sort order even when source input is shuffled',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'ordered',
        rj: 'RJ009877',
        title: 'Ordered work',
        tracks: [
          TrackNode(
            trackKey: 'second',
            parentKey: null,
            title: '02.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/02.mp3',
            sortOrder: 2,
          ),
          TrackNode(
            trackKey: 'first',
            parentKey: null,
            title: '01.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/01.mp3',
            sortOrder: 0,
          ),
        ],
      );

      expect(audioTracksForSource(source).map((track) => track.trackKey), [
        'first',
        'second',
      ]);
    },
  );
}

class _TrackSelectionAudioService implements AudioPlaybackService {
  final StreamController<Duration?> _durations =
      StreamController<Duration?>.broadcast();
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _bufferedPositions =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completions =
      StreamController<void>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<bool> _loading = StreamController<bool>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();
  final StreamController<int?> _indices = StreamController<int?>.broadcast();
  List<AudioQueueItem> items = const [];
  int? initialIndex;

  @override
  Stream<Duration?> get durationStream => _durations.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufferedPositions.stream;
  @override
  Stream<void> get completionStream => _completions.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get loadingStream => _loading.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  Stream<int?> get currentIndexStream => _indices.stream;

  @override
  Future<void> loadQueue(
    List<AudioQueueItem> items, {
    required int initialIndex,
  }) async {
    this.items = List.unmodifiable(items);
    this.initialIndex = initialIndex;
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {}
  @override
  Future<void> seekToIndex(int index) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> dispose() async {
    await Future.wait([
      _durations.close(),
      _positions.close(),
      _bufferedPositions.close(),
      _completions.close(),
      _playing.close(),
      _loading.close(),
      _errors.close(),
      _indices.close(),
    ]);
  }
}
