import 'dart:convert';

import 'package:asmr_client/features/media/media_download_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/media_downloads');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'enqueues a media file with source path and complete detail snapshot',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {
          'id': '15',
          'taskKey': 'eara|153256|track-2',
          'sourceKey': 'eara',
          'sourceName': 'Eara',
          'sourceId': '153256',
          'rj': 'RJ0153256',
          'trackKey': 'track-2',
          'title': '02 - 雨音.mp3',
          'relativePath': 'Eara/RJ0153256/本編/02 - 雨音.mp3',
          'state': 'pending',
          'bytesDownloaded': 0,
          'totalBytes': -1,
          'createdAt': 123,
        };
      });
      const service = MediaDownloadService(channel: channel);
      const request = MediaDownloadRequest(
        sourceKey: 'eara',
        sourceName: 'Eara',
        sourceId: '153256',
        rj: 'RJ0153256',
        trackKey: 'track-2',
        title: '02 - 雨音.mp3',
        url: 'https://media.example/track.mp3',
        relativePath: 'Eara/RJ0153256/本編/02 - 雨音.mp3',
        workSnapshot: '{"rj":"RJ0153256","sources":[]}',
        headers: {'Referer': 'https://japaneseasmr.com/'},
      );

      final record = await service.enqueue(request);

      expect(calls.single.method, 'enqueue');
      expect(calls.single.arguments, request.toChannelArguments());
      expect(record.id, '15');
      expect(record.state, MediaDownloadState.pending);
    },
  );

  test('lists progress and supports cancel, remove, and export', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'list') {
        return [
          {
            'id': '27',
            'taskKey': 'asmr-one|w1|track-a',
            'sourceKey': 'asmr-one',
            'sourceName': 'ASMR.ONE',
            'sourceId': 'w1',
            'rj': 'RJ000027',
            'trackKey': 'track-a',
            'title': 'track.mp3',
            'relativePath': 'ASMR.ONE/RJ000027/track.mp3',
            'state': 'running',
            'bytesDownloaded': 512,
            'totalBytes': 1024,
            'createdAt': 456,
          },
        ];
      }
      return call.method == 'export' ? 'content://exported/file' : null;
    });
    const service = MediaDownloadService(channel: channel);

    final records = await service.list();
    await service.cancel('27');
    await service.remove('27');
    final exported = await service.export(
      '27',
      directoryUri: 'content://tree/export',
    );

    expect(records.single.state, MediaDownloadState.running);
    expect(records.single.progress, 0.5);
    expect(calls.map((call) => call.method), [
      'list',
      'cancel',
      'remove',
      'export',
    ]);
    expect(exported, 'content://exported/file');
  });

  test('builds safe paths with source, work, and nested folder segments', () {
    expect(
      mediaRelativePath(
        sourceName: 'Eara',
        rj: 'RJ0153256',
        parentFolders: ['本編', '第 2 章'],
        fileName: '02 - 雨音.mp3',
      ),
      'Eara/RJ0153256/本編/第 2 章/02 - 雨音.mp3',
    );
    expect(safeMediaPathSegment('../a:b.mp3'), '_a_b.mp3');
  });

  test('treats malformed native state values as failed records', () {
    final record = MediaDownloadRecord.fromMap({'id': 7, 'state': 42});

    expect(record.id, '7');
    expect(record.state, MediaDownloadState.failed);
  });

  test('work snapshot preserves detail data and excludes recommendations', () {
    const work = Work(
      rj: 'RJ0153256',
      title: '雨音の夜',
      isFavorite: true,
      notes: '本地备注',
      personalRating: 4.5,
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: '153256',
          rj: 'RJ0153256',
          title: '雨音の夜',
          coverUrl: 'https://media.test/cover.jpg',
          pageUrl: 'https://eara.test/work/153256',
          metadataJson: '{"circle":"测试社团"}',
          tags: ['ASMR', '雨声'],
          tracks: [
            TrackNode(
              trackKey: 'folder-1',
              parentKey: null,
              title: '本編',
              type: 'folder',
              sortOrder: 0,
            ),
            TrackNode(
              trackKey: 'track-1',
              parentKey: 'folder-1',
              title: '01_雨音.m4a',
              type: 'audio',
              streamUrl: 'https://media.test/01.m4a',
              mimeType: 'audio/mp4',
              fileSizeBytes: 2048,
              sortOrder: 0,
              extraJson: '{"chapter":1}',
            ),
          ],
        ),
      ],
    );

    final snapshot = jsonDecode(encodeWorkDownloadSnapshot(work)) as Map;
    final snapshotWork = snapshot['work'] as Map;
    final sources = snapshot['sources'] as List;
    final source = sources.single as Map;
    final tracks = source['tracks'] as List;

    expect(snapshotWork['rj'], 'RJ0153256');
    expect(snapshotWork['notes'], '本地备注');
    expect(source['sourceName'], 'Eara');
    expect(source['metadataJson'], '{"circle":"测试社团"}');
    expect(tracks.map((track) => (track as Map)['title']), ['本編', '01_雨音.m4a']);
    expect((tracks.last as Map)['parentKey'], 'folder-1');
    expect(snapshot.containsKey('recommendations'), isFalse);
  });

  test('marks HLS tasks as in-app cache and prevents file export', () {
    const request = MediaDownloadRequest(
      sourceKey: 'eara',
      sourceName: 'Eara',
      sourceId: '153256',
      rj: 'RJ01778894',
      trackKey: 'chapter-1',
      title: '01_施術をはじめます.m4a',
      url: 'https://v.weeab0o.xyz/RJ01778894.m3u8',
      relativePath: 'Eara/RJ01778894/本編/01_施術をはじめます.m4a',
      workSnapshot: '{}',
      hlsDownloadId: 'range-id',
      hlsCacheNamespace: 'eara:153256:chapter-1',
      hlsStartMs: 0,
      hlsEndMs: 190000,
    );
    final record = MediaDownloadRecord.fromMap({
      'id': 'range-id',
      'taskKey': request.taskKey,
      'kind': 'hls-cache',
      'state': 'complete',
      'createdAt': 456,
    });

    expect(request.usesHlsCache, isTrue);
    expect(request.toChannelArguments()['hlsStartMs'], 0);
    expect(request.toChannelArguments()['hlsEndMs'], 190000);
    expect(record.isHlsCache, isTrue);
    expect(record.canExport, isFalse);
  });

  test('builds a whole-track Japanese ASMR HLS cache request', () {
    const url = 'https://v.weeab0o.xyz/test/download-fixture.m3u8';
    const track = TrackNode(
      trackKey: 'full-audio',
      parentKey: null,
      title: 'Full track',
      type: 'audio',
      streamUrl: url,
      sortOrder: 0,
    );
    const source = SourceWork(
      sourceKey: 'japanese-asmr',
      sourceId: '12345',
      rj: '',
      title: 'Work',
      tracks: [track],
    );
    const work = Work(
      rj: '',
      title: 'Work',
      sourceWorks: [source],
      isFavorite: false,
    );
    final request = mediaDownloadRequestForTrack(
      source: source,
      track: track,
      work: work,
      relativePath: 'Japanese ASMR/post-12345/full-audio.m3u8',
      headers: const {'Authorization': 'Bearer test', 'Cookie': 'session=1'},
    );

    final arguments = request.toChannelArguments();
    expect(arguments['url'], url);
    expect(arguments['hlsDownloadId'], isNotEmpty);
    expect(arguments['hlsCacheNamespace'], 'japanese-asmr:12345:full-audio');
    expect(arguments['hlsStartMs'], 0);
    expect(arguments, containsPair('hlsEndMs', null));
    expect(arguments['headers'], {'Referer': 'https://japaneseasmr.com/'});
    expect(arguments['rj'], 'post-12345');
    expect(mediaDownloadWorkDirectoryId(source), 'post-12345');
    expect(jsonDecode(request.workSnapshot)['work']['rj'], '');
  });

  for (final extension in ['mp3', 'm4a']) {
    test('builds an ordinary Japanese ASMR $extension download', () {
      final url = 'https://v.weeab0o.xyz/test/download-fixture.$extension';
      final track = TrackNode(
        trackKey: 'full-audio',
        parentKey: null,
        title: 'Full track',
        type: 'audio',
        downloadUrl: url,
        sortOrder: 0,
      );
      final source = SourceWork(
        sourceKey: 'japanese-asmr',
        sourceId: '12345',
        rj: 'RJ000001',
        title: 'Work',
        tracks: [track],
      );
      final request = mediaDownloadRequestForTrack(
        source: source,
        track: track,
        work: Work(
          rj: 'RJ000001',
          title: 'Work',
          sourceWorks: [source],
          isFavorite: false,
        ),
        relativePath: 'Japanese ASMR/RJ000001/full-audio.$extension',
      );

      final arguments = request.toChannelArguments();
      expect(arguments['url'], url);
      expect(arguments['headers'], {'Referer': 'https://japaneseasmr.com/'});
      expect(arguments['rj'], 'RJ000001');
      expect(arguments, isNot(contains('hlsDownloadId')));
    });
  }

  test('preserves download authorization for the trusted ASMR One API', () {
    const track = TrackNode(
      trackKey: 'track',
      parentKey: null,
      title: 'Track',
      type: 'audio',
      downloadUrl: 'https://api.asmr.one/test/download-fixture.mp3',
      sortOrder: 0,
    );
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'work',
      rj: 'RJ000001',
      title: 'Work',
      tracks: [track],
    );
    final request = mediaDownloadRequestForTrack(
      source: source,
      track: track,
      work: const Work(
        rj: 'RJ000001',
        title: 'Work',
        sourceWorks: [source],
        isFavorite: false,
      ),
      relativePath: 'ASMR.ONE/RJ000001/track.mp3',
      headers: const {'authorization': 'Bearer test'},
    );

    expect(request.toChannelArguments()['headers'], {
      'authorization': 'Bearer test',
    });
  });

  test('records download lifecycle operations', () async {
    final logs = DeveloperLogService();
    const channel = MethodChannel('test/media_download_logs');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var state = 'pending';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'list') {
        return [
          {
            'id': '1',
            'taskKey': 'asmr-one|w|t',
            'sourceKey': 'asmr-one',
            'sourceName': 'ASMR.ONE',
            'sourceId': 'w',
            'rj': 'RJ000001',
            'trackKey': 't',
            'title': 'track.mp3',
            'relativePath': 'ASMR.ONE/RJ000001/track.mp3',
            'state': state,
            'bytesDownloaded': 0,
            'totalBytes': -1,
            'createdAt': 1,
          },
        ];
      }
      if (call.method == 'cancel' || call.method == 'remove') return null;
      return {
        'id': '1',
        'taskKey': 'asmr-one|w|t',
        'sourceKey': 'asmr-one',
        'sourceName': 'ASMR.ONE',
        'sourceId': 'w',
        'rj': 'RJ000001',
        'trackKey': 't',
        'title': 'track.mp3',
        'relativePath': 'ASMR.ONE/RJ000001/track.mp3',
        'state': 'pending',
        'bytesDownloaded': 0,
        'totalBytes': -1,
        'createdAt': 1,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const request = MediaDownloadRequest(
      sourceKey: 'asmr-one',
      sourceName: 'ASMR.ONE',
      sourceId: 'w',
      rj: 'RJ000001',
      trackKey: 't',
      title: 'track.mp3',
      url: 'https://media.test/track.mp3',
      relativePath: 'ASMR.ONE/RJ000001/track.mp3',
      workSnapshot: '{}',
    );
    final service = MediaDownloadService(channel: channel, developerLogs: logs);

    await service.enqueue(request);
    await service.list();
    state = 'complete';
    await service.list();
    await service.cancel('1');
    await service.remove('1');

    final messages = logs.entries.map((entry) => entry.message);
    expect(messages.any((message) => message.startsWith('下载任务已加入队列')), isTrue);
    expect(messages.any((message) => message.startsWith('下载列表读取完成')), isTrue);
    expect(messages.any((message) => message.startsWith('下载任务已取消')), isTrue);
    expect(messages.any((message) => message.startsWith('下载任务已删除')), isTrue);
    expect(messages.any((message) => message.startsWith('下载状态变化')), isTrue);
  });

  test('logs when a previously listed task disappears', () async {
    const channel = MethodChannel('test/media_download_disappeared');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var includeTask = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'list') return null;
      if (!includeTask) return const <Object?>[];
      return const [
        {'id': 'gone', 'state': 'running'},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final logs = DeveloperLogService();
    final service = MediaDownloadService(channel: channel, developerLogs: logs);

    await service.list();
    includeTask = false;
    await service.list();

    expect(
      logs.entries.any((entry) => entry.message.contains('下载记录消失 id=gone')),
      isTrue,
    );
  });
}
