import 'package:asmr_client/data/local/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'prunes old sync history but preserves active and resumable runs',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      addTearDown(database.close);

      Future<void> addRun(String status) async {
        await database.database.insert('sync_runs', {
          'source_key': 'asmr-one',
          'status': status,
          'started_at': DateTime.utc(2026, 1, 1).toIso8601String(),
        });
      }

      await addRun('completed');
      await addRun('failed');
      await addRun('completed');
      await addRun('running');
      await addRun('completed');
      await addRun('completed');

      expect(await database.pruneSyncRuns(keepPerSource: 2), 2);
      final rows = await database.database.query(
        'sync_runs',
        columns: ['status'],
        orderBy: 'id',
      );
      expect(rows.map((row) => row['status']), [
        'failed',
        'running',
        'completed',
        'completed',
      ]);
    },
  );

  test('reports allocated and reclaimable SQLite page bytes', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);

    final stats = await database.storageStats();
    expect(stats.pageCount, greaterThan(0));
    expect(stats.pageSize, greaterThan(0));
    expect(stats.allocatedBytes, stats.pageCount * stats.pageSize);
    expect(stats.reclaimableBytes, stats.freelistCount * stats.pageSize);
    expect(await database.compact(), isFalse);
  });
}
