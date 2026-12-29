import 'dart:convert';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  const channel = MethodChannel('com.asmrclient.asmr_client/media_downloads');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('detail download dialog queues only the selected files', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {
        'id': '${calls.length}',
        'taskKey': call.arguments['taskKey'],
        'sourceKey': call.arguments['sourceKey'],
        'sourceName': call.arguments['sourceName'],
        'sourceId': call.arguments['sourceId'],
        'rj': call.arguments['rj'],
        'trackKey': call.arguments['trackKey'],
        'title': call.arguments['title'],
        'relativePath': call.arguments['relativePath'],
        'state': 'pending',
        'bytesDownloaded': 0,
        'totalBytes': -1,
        'createdAt': calls.length,
      };
    });

    const work = Work(
      rj: 'RJ0153256',
      title: '雨音の夜',
      isFavorite: false,
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: '153256',
          rj: 'RJ0153256',
          title: '雨音の夜',
          tracks: [
            TrackNode(
              trackKey: 'folder',
              parentKey: null,
              title: '本編',
              type: 'folder',
              sortOrder: 0,
            ),
            TrackNode(
              trackKey: 'track-a',
              parentKey: 'folder',
              title: '01_雨音.m4a',
              type: 'audio',
              downloadUrl: 'https://media.test/01.m4a',
              sortOrder: 0,
            ),
            TrackNode(
              trackKey: 'track-b',
              parentKey: 'folder',
              title: '02_雨音.m4a',
              type: 'audio',
              downloadUrl: 'https://media.test/02.m4a',
              sortOrder: 1,
            ),
          ],
        ),
      ],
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

    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();

    expect(find.text('选择要下载的文件'), findsOneWidget);
    expect(find.text('已选 2 / 2'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('download-select-eara|153256|track-b')),
    );
    await tester.pump();
    expect(find.text('已选 1 / 2'), findsOneWidget);

    await tester.tap(find.text('加入队列（1）'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    final arguments = calls.single.arguments as Map<Object?, Object?>;
    expect(arguments['trackKey'], 'track-a');
    expect(arguments['sourceKey'], 'eara');
    expect(arguments['url'], 'https://media.test/01.m4a');
    expect(arguments.containsKey('hlsDownloadId'), isFalse);
    expect(arguments['relativePath'], 'Eara/RJ0153256/本編/01_雨音.m4a');
    final snapshot = jsonDecode(arguments['workSnapshot'] as String) as Map;
    expect((snapshot['sources'] as List).single['tracks'], hasLength(3));
    expect(snapshot.containsKey('recommendations'), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(database.close);
  });

  testWidgets('Eara chapter download queues a range-cache task', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    Map<Object?, Object?>? arguments;
    messenger.setMockMethodCallHandler(channel, (call) async {
      arguments = Map<Object?, Object?>.from(call.arguments as Map);
      return {
        'id': arguments!['hlsDownloadId'],
        'taskKey': arguments!['taskKey'],
        'kind': 'hls-cache',
        'state': 'pending',
        'createdAt': 123,
      };
    });
    const work = Work(
      rj: 'RJ01778894',
      title: 'Eara chapters',
      isFavorite: false,
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: '153256',
          rj: 'RJ01778894',
          title: 'Eara chapters',
          tracks: [
            TrackNode(
              trackKey: 'chapter-1',
              parentKey: null,
              title: '01_施術をはじめます.m4a',
              type: 'audio',
              streamUrl:
                  'https://v.weeab0o.xyz/RJ01778894.m3u8'
                  '#eara-chapter=0,190000&file=01.m4a',
              sortOrder: 0,
            ),
          ],
        ),
      ],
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
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入队列（1）'));
    await tester.pumpAndSettle();

    expect(arguments, isNotNull);
    expect(arguments!['hlsDownloadId'], isNotEmpty);
    expect(arguments!['hlsCacheNamespace'], 'eara:153256:chapter-1');
    expect(arguments!['hlsStartMs'], 0);
    expect(arguments!['hlsEndMs'], 190000);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(database.close);
  });

  testWidgets(
    'queues image, text and video files with their folder structure',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {
          'id': '${calls.length}',
          'taskKey': call.arguments['taskKey'],
          'sourceKey': call.arguments['sourceKey'],
          'sourceName': call.arguments['sourceName'],
          'sourceId': call.arguments['sourceId'],
          'rj': call.arguments['rj'],
          'trackKey': call.arguments['trackKey'],
          'title': call.arguments['title'],
          'relativePath': call.arguments['relativePath'],
          'state': 'pending',
          'bytesDownloaded': 0,
          'totalBytes': -1,
          'createdAt': calls.length,
        };
      });

      const work = Work(
        rj: 'RJ01999999',
        title: '多媒体作品',
        isFavorite: false,
        sourceWorks: [
          SourceWork(
            sourceKey: 'eara',
            sourceId: '1999999',
            rj: 'RJ01999999',
            title: '多媒体作品',
            tracks: [
              TrackNode(
                trackKey: 'folder',
                parentKey: null,
                title: '素材',
                type: 'folder',
                sortOrder: 0,
              ),
              TrackNode(
                trackKey: 'image',
                parentKey: 'folder',
                title: '封面.webp',
                type: 'image',
                mimeType: 'image/webp',
                downloadUrl: 'https://media.test/cover.webp',
                sortOrder: 1,
              ),
              TrackNode(
                trackKey: 'text',
                parentKey: 'folder',
                title: '说明.txt',
                type: 'text/plain',
                mimeType: 'text/plain',
                downloadUrl: 'https://media.test/readme.txt',
                sortOrder: 2,
              ),
              TrackNode(
                trackKey: 'video',
                parentKey: 'folder',
                title: '预览.mp4',
                type: 'video',
                mimeType: 'video/mp4',
                downloadUrl: 'https://media.test/preview.mp4',
                sortOrder: 3,
              ),
            ],
          ),
        ],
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
      await tester.tap(find.text('下载'));
      await tester.pumpAndSettle();

      expect(find.text('已选 3 / 3'), findsOneWidget);
      await tester.tap(find.text('加入队列（3）'));
      await tester.pumpAndSettle();

      expect(calls, hasLength(3));
      final paths = calls
          .map((call) => (call.arguments as Map)['relativePath'])
          .toSet();
      expect(
        paths,
        containsAll([
          'Eara/RJ01999999/素材/封面.webp',
          'Eara/RJ01999999/素材/说明.txt',
          'Eara/RJ01999999/素材/预览.mp4',
        ]),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(database.close);
    },
  );
}
