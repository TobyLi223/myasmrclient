import 'dart:io';

import 'package:asmr_client/data/local/storage_usage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('directory size counts nested files and ignores directories', () async {
    final root = await Directory.systemTemp.createTemp('asmr-storage-');
    addTearDown(() => root.delete(recursive: true));
    final nested = Directory('${root.path}${Platform.pathSeparator}nested');
    await nested.create();
    await File('${root.path}${Platform.pathSeparator}one.bin')
        .writeAsBytes([1, 2, 3]);
    await File('${nested.path}${Platform.pathSeparator}two.bin')
        .writeAsBytes([4, 5, 6, 7]);

    expect(await const StorageUsageService().directorySize(root), 7);
  });

  test(
    'directory size can skip files counted by an overlapping root',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'asmr-storage-overlap-',
      );
      addTearDown(() => root.delete(recursive: true));
      final nested = Directory('${root.path}${Platform.pathSeparator}nested');
      await nested.create();
      await File('${nested.path}${Platform.pathSeparator}shared.bin')
          .writeAsBytes([1, 2, 3, 4]);
      final seenFiles = <String>{};

      expect(
        await const StorageUsageService().directorySize(
          root,
          seenFilePaths: seenFiles,
        ),
        4,
      );
      expect(
        await const StorageUsageService().directorySize(
          nested,
          seenFilePaths: seenFiles,
        ),
        0,
      );
    },
  );

  test('storage byte formatting uses readable units', () {
    expect(formatStorageBytes(10), '10 B');
    expect(formatStorageBytes(1536), '1.5 KB');
    expect(formatStorageBytes(2 * 1024 * 1024), '2.0 MB');
  });
}
