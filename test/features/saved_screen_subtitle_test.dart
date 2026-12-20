import 'dart:io';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/local_subtitle_library.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/library/library_controller.dart';
import 'package:asmr_client/features/saved/saved_screen.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('saved work detail receives the local subtitle library', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'eara-saved-subtitle',
      rj: 'RJ001234',
      title: 'Saved subtitle work',
    );
    await tester.runAsync(() async {
      await works.upsertSourceWork(work);
      await works.setFavorite(work.rj, true);
    });

    final controller = LibraryController(works: works);
    await tester.runAsync(controller.load);
    final subtitles = LocalSubtitleLibrary(
      storageDirectory: Directory.systemTemp,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedScreen(controller: controller, subtitleLibrary: subtitles),
        ),
      ),
    );
    await tester.tap(find.text(work.title));
    await tester.pumpAndSettle();

    final detail = tester.widget<WorkDetailScreen>(
      find.byType(WorkDetailScreen),
    );
    expect(detail.subtitleLibrary, same(subtitles));

    controller.dispose();
    await tester.runAsync(database.close);
  });
}
