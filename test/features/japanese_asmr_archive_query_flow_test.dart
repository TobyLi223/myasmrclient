import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/domain/japanese_asmr_archive_query.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/discover/japanese_asmr_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('controller keeps a category and sort selection in the archive URL', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);
    final works = WorkRepository(database: database);
    final cache = JapaneseAsmrCache(database: database);
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(
        '<html><body><main><div class="no-results"></div></main></body></html>',
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => throw StateError('unexpected request')),
      ),
      works: works,
      japaneseAsmr: JapaneseAsmrCatalog(
        repository: JapaneseAsmrRepository(client: client),
        cache: cache,
        works: works,
      ),
    )..selectedSource = 'japanese-asmr';
    addTearDown(controller.dispose);

    await controller.setJapaneseArchiveQuery(
      const JapaneseAsmrBrowseQuery(
        category: JapaneseAsmrCategoryFilter.r15,
        sort: JapaneseAsmrSortMode.popularMonth,
      ),
    );

    expect(requests, [
      Uri.parse(
        'https://japaneseasmr.com/category/rating/r-15/'
        '?orderby=post_views&order=desc&date=month',
      ),
    ]);
  });
}
