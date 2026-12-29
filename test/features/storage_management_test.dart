import 'dart:io';
import 'dart:typed_data';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/disk_image_cache.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/player/playback_audio_cache.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/storage_management_screen.dart';
import 'package:asmr_client/features/settings/storage_management_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  test('applying a selected policy updates cache limits', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final directory = await Directory.systemTemp.createTemp(
      'storage-management-service-test-',
    );
    final imageClient = MockClient(
      (_) async => http.Response.bytes(const [1], 200),
    );
    final imageCache = DiskImageCache(
      directory: directory,
      client: imageClient,
    );
    final audioCache = PlaybackAudioCache(
      directoryProvider: () async => directory,
    );
    final works = WorkRepository(database: database);
    final japaneseCache = JapaneseAsmrCache(database: database);
    final firstPage = Uri.parse('https://japaneseasmr.com/page/1/');
    for (var page = 1; page <= 13; page++) {
      await japaneseCache.writePage(
        Uri.parse('https://japaneseasmr.com/page/$page/'),
        JapaneseAsmrPage(
          items: [JapaneseAsmrEntry(postId: '$page', title: 'Page $page')],
        ),
      );
    }
    await works.upsertSourceWork(
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'managed-cover',
        rj: 'RJ00999888',
        title: 'Managed cover',
        coverUrl: 'https://covers.test/main.jpg',
        thumbnailCoverUrl: 'https://covers.test/thumb.jpg',
        thumbnailBytes: Uint8List(9 * 1024 * 1024),
      ),
    );
    for (var index = 0; index < 11; index++) {
      await database.database.insert('sync_runs', {
        'source_key': 'eara',
        'status': 'completed',
        'started_at': DateTime.utc(2026, 1, index + 1).toIso8601String(),
      });
    }
    final service = StorageManagementService(
      database: database,
      works: works,
      japaneseCache: japaneseCache,
      imageCache: imageCache,
      audioCache: audioCache,
    );
    try {
      await service.apply(
        const CacheManagementSettings(
          imageCacheMegabytes: 128,
          databaseCoverMegabytes: 8,
          japanesePageEntries: 12,
          syncRunsPerSource: 10,
          audioIdleMinutes: 60,
        ),
      );
      expect(imageCache.maxBytes, 128 * 1024 * 1024);
      expect(audioCache.idleTimeout, const Duration(minutes: 60));
      expect(await works.cachedCardCoverBytes(), 0);
      expect(await japaneseCache.readPage(firstPage), isNull);
      expect(
        await japaneseCache.readPage(
          Uri.parse('https://japaneseasmr.com/page/13/'),
        ),
        isNotNull,
      );
      expect((await service.collect()).syncRunCount, 10);
    } finally {
      audioCache.dispose();
      imageClient.close();
      await database.close();
      await directory.delete(recursive: true);
    }
  });

  testWidgets('management page exposes live limits and cache controls', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('storage-management-test-'),
    ))!;
    final imageClient = MockClient(
      (_) async => http.Response.bytes(const [1], 200),
    );
    final imageCache = DiskImageCache(
      directory: directory,
      client: imageClient,
    );
    final audioCache = PlaybackAudioCache(
      directoryProvider: () async => directory,
    );
    final workRepository = WorkRepository(database: database);
    final service = _SnapshotStorageManagementService(
      database: database,
      works: workRepository,
      japaneseCache: JapaneseAsmrCache(database: database),
      imageCache: imageCache,
      audioCache: audioCache,
    );
    final controller = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(controller.load);

    await tester.pumpWidget(
      MaterialApp(
        home: StorageManagementScreen(service: service, settings: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前占用'), findsOneWidget);
    Future<void> reveal(String key) async {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey(key)),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    await reveal('cache-limit-images');
    expect(find.byKey(const ValueKey('cache-limit-images')), findsOneWidget);
    final imageLimit = find.byKey(const ValueKey('cache-limit-images'));
    await tester.tap(
      find.descendant(
        of: imageLimit,
        matching: find.byType(DropdownButton<int>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('128 MB').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.cacheManagement.imageCacheMegabytes, 128);

    await reveal('cache-limit-ja-observations');
    expect(
      find.byKey(const ValueKey('cache-limit-ja-observations')),
      findsOneWidget,
    );
    await reveal('storage-clear-database-covers');
    expect(
      find.byKey(const ValueKey('storage-clear-database-covers')),
      findsOneWidget,
    );
    await reveal('storage-clear-ja-observations');
    expect(
      find.byKey(const ValueKey('storage-clear-ja-observations')),
      findsOneWidget,
    );
    await reveal('storage-compact-database');
    expect(
      find.byKey(const ValueKey('storage-compact-database')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    controller.dispose();
    audioCache.dispose();
    imageClient.close();
    await tester.runAsync(database.close);
    await tester.runAsync(() => directory.delete(recursive: true));
  });
}

class _SnapshotStorageManagementService extends StorageManagementService {
  _SnapshotStorageManagementService({
    required super.database,
    required super.works,
    required super.japaneseCache,
    required super.imageCache,
    required super.audioCache,
  });

  @override
  Future<StorageManagementSnapshot> collect() async =>
      const StorageManagementSnapshot(
        imageCacheBytes: 0,
        databaseBytes: 0,
        databaseReclaimableBytes: 0,
        databaseCoverBytes: 0,
        japaneseCache: JapaneseAsmrCacheStats(entries: {}, bytes: {}),
        audioCacheBytes: 0,
        hlsCacheBytes: 0,
        syncRunCount: 0,
      );
}
