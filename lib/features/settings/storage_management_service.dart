import 'dart:io';

import '../../data/local/app_database.dart';
import '../../data/local/app_settings_repository.dart';
import '../../data/local/disk_image_cache.dart';
import '../../data/local/japanese_asmr_cache.dart';
import '../../data/local/work_repository.dart';
import '../player/playback_audio_cache.dart';

class StorageManagementSnapshot {
  const StorageManagementSnapshot({
    required this.imageCacheBytes,
    required this.databaseBytes,
    required this.databaseReclaimableBytes,
    required this.databaseCoverBytes,
    required this.japaneseCache,
    required this.audioCacheBytes,
    required this.hlsCacheBytes,
    required this.syncRunCount,
  });

  final int imageCacheBytes;
  final int databaseBytes;
  final int databaseReclaimableBytes;
  final int databaseCoverBytes;
  final JapaneseAsmrCacheStats japaneseCache;
  final int audioCacheBytes;
  final int hlsCacheBytes;
  final int syncRunCount;

  int get japaneseCacheBytes =>
      japaneseCache.bytes.values.fold(0, (total, value) => total + value);
}

class StorageManagementService {
  const StorageManagementService({
    required this.database,
    required this.works,
    required this.japaneseCache,
    required this.imageCache,
    required this.audioCache,
  });

  final AppDatabase database;
  final WorkRepository works;
  final JapaneseAsmrCache japaneseCache;
  final DiskImageCache imageCache;
  final PlaybackAudioCache audioCache;

  Future<void> apply(CacheManagementSettings settings) async {
    await imageCache.setMaxBytes(settings.imageCacheMegabytes * 1024 * 1024);
    await works.setCachedCardCoverLimit(
      settings.databaseCoverMegabytes * 1024 * 1024,
    );
    await japaneseCache.setLimits(
      pageEntries: settings.japanesePageEntries,
      detailEntries: settings.japaneseDetailEntries,
      pageBytes: settings.japanesePageMegabytes * 1024 * 1024,
      detailBytes: settings.japaneseDetailMegabytes * 1024 * 1024,
      directoryBytes: settings.japaneseDirectoryMegabytes * 1024 * 1024,
      observationEntries: settings.japaneseObservationEntries,
      observationBytes: settings.japaneseObservationKilobytes * 1024,
    );
    await audioCache.setIdleTimeout(
      Duration(minutes: settings.audioIdleMinutes),
    );
    await database.pruneSyncRuns(keepPerSource: settings.syncRunsPerSource);
  }

  Future<StorageManagementSnapshot> collect() async {
    final databaseFile = File(database.database.path);
    final databaseBytes = await databaseFile.exists()
        ? await databaseFile.length()
        : 0;
    final databaseStats = await database.storageStats();
    final syncRows = await database.database.rawQuery(
      'SELECT COUNT(*) AS count FROM sync_runs',
    );
    return StorageManagementSnapshot(
      imageCacheBytes: await imageCache.totalSizeBytes(),
      databaseBytes: databaseBytes,
      databaseReclaimableBytes: databaseStats.reclaimableBytes,
      databaseCoverBytes: await works.cachedCardCoverBytes(),
      japaneseCache: await japaneseCache.storageStats(),
      audioCacheBytes: await audioCache.storageSizeBytes(),
      hlsCacheBytes: await audioCache.hlsStorageSizeBytes(),
      syncRunCount: syncRows.single['count']! as int,
    );
  }

  Future<int> clearImageCache() => imageCache.clear();

  Future<int> clearDatabaseCovers() => works.clearCachedCardCovers();

  Future<int> clearJapaneseCache({bool includeObservations = false}) =>
      japaneseCache.clear(includeObservations: includeObservations);

  Future<int> clearIdleAudioCache() => audioCache.clearIdleAndWait();

  Future<bool> compactDatabase() => database.compact(force: true);
}
