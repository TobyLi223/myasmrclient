import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class StorageUsage {
  const StorageUsage({
    required this.dataBytes,
    required this.cacheBytes,
    required this.breakdown,
  });

  final int dataBytes;
  final int cacheBytes;
  final Map<String, int> breakdown;
}

class StorageUsageService {
  const StorageUsageService();

  Future<StorageUsage> collect() async {
    final roots = <String, Directory>{};
    roots['临时缓存'] = await getTemporaryDirectory();
    final databasePath = await getDatabasesPath();
    roots['数据库'] = Directory(databasePath);
    roots['应用文件'] = await getApplicationSupportDirectory();
    roots['文档'] = await getApplicationDocumentsDirectory();
    final external = await getExternalStorageDirectory();
    if (external != null) roots['下载与外部文件'] = external;

    final normalizedPaths = <String>{};
    final countedFiles = <String>{};
    final breakdown = <String, int>{};
    var dataBytes = 0;
    var cacheBytes = 0;
    for (final entry in roots.entries) {
      final path = entry.value.absolute.path;
      final normalized = Platform.isWindows ? path.toLowerCase() : path;
      if (!normalizedPaths.add(normalized)) continue;
      final bytes = await directorySize(
        entry.value,
        seenFilePaths: countedFiles,
      );
      breakdown[entry.key] = bytes;
      if (entry.key == '临时缓存') {
        cacheBytes += bytes;
      } else {
        dataBytes += bytes;
      }
    }
    return StorageUsage(
      dataBytes: dataBytes,
      cacheBytes: cacheBytes,
      breakdown: breakdown,
    );
  }

  Future<int> directorySize(
    Directory directory, {
    Set<String>? seenFilePaths,
  }) async {
    if (!await directory.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        try {
          final filePath = entity.absolute.path;
          final normalizedPath = Platform.isWindows
              ? filePath.toLowerCase()
              : filePath;
          if (seenFilePaths != null && !seenFilePaths.add(normalizedPath)) {
            continue;
          }
          total += await entity.length();
        } on FileSystemException {
          // A file can disappear while storage is being measured.
        }
      }
    } on FileSystemException {
      // Report the readable portion if a directory becomes inaccessible.
    }
    return total;
  }
}

String formatStorageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kib = bytes / 1024;
  if (kib < 1024) return '${kib.toStringAsFixed(1)} KB';
  return '${(kib / 1024).toStringAsFixed(1)} MB';
}
