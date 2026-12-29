import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/discover/discover_screen.dart';
import 'package:asmr_client/features/discover/japanese_asmr_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('JA lazy-built feed card resolves and displays HLS duration', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final requestedPaths = <String>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => fail('Unexpected Eara request')),
      ),
      works: works,
      japaneseAsmr: JapaneseAsmrCatalog(
        repository: JapaneseAsmrRepository(
          client: MockClient((request) async {
            requestedPaths.add(request.url.path);
            return switch (request.url.path) {
              '/' => _html('''
<main><ul class="site-archive-posts">
  <li class="site-archive-post post-46">
    <h2 class="entry-title"><a href="/46/">Quiet work</a></h2>
  </li>
</ul></main>
'''),
              '/tags/' => _html('<main></main>'),
              '/46/' => _html('''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Quiet work RJ000046</h1>
<div class="entry-tagline"><time datetime="2025-04-03T12:00:00+00:00"></time></div>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
'''),
              '/audio/main.m3u8' => http.Response(
                '#EXTM3U\n#EXTINF:150,\nsegment.ts\n#EXT-X-ENDLIST\n',
                200,
              ),
              _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
            };
          }),
        ),
        cache: JapaneseAsmrCache(database: database),
        works: works,
      ),
    )..selectedSource = japaneseAsmrSourceKey;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.runAsync(database.close);
    });

    await tester.runAsync(controller.loadFeed);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _pumpUntil(tester, () => find.text('3min').tryEvaluate());

    expect(
      find.byKey(const ValueKey('work-card-duration-overlay')),
      findsOneWidget,
    );
    expect(requestedPaths, contains('/46/'));
    expect(requestedPaths, contains('/audio/main.m3u8'));
    expect(controller.results.single.duration, const Duration(seconds: 150));
    expect(find.text('RJ000046'), findsOneWidget);
    expect(find.text('2025-04-03'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

http.Response _html(String body) => http.Response(
  body,
  200,
  headers: const {'content-type': 'text/html; charset=utf-8'},
);

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    if (done()) return;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(done(), isTrue, reason: 'JA duration badge did not appear');
}
