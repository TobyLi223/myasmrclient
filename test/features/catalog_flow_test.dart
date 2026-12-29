import 'dart:convert';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/domain/saved_work_options.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/library/library_controller.dart';
import 'package:asmr_client/features/saved/saved_screen.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FailingLibraryController extends LibraryController {
  _FailingLibraryController({required super.works});
  int loadCalls = 0;

  @override
  Future<void> load() async {
    loadCalls++;
    error = '无法加载本地收藏，请稍后重试';
    notifyListeners();
  }
}

void main() {
  setUpAll(() => sqfliteFfiInit());
  late AppDatabase db;
  late WorkRepository works;
  late EaraRepository source;

  setUp(() async {
    db = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    works = WorkRepository(database: db);
    source = EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/search')) {
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'jp-42', 'rj': 'rj001234', 'title': 'Rainy Evening'},
              ],
              'total': 1,
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'folder',
              'title': 'Main',
              'type': 'folder',
              'children': [
                {
                  'id': 'voice',
                  'title': 'Whisper',
                  'type': 'audio',
                  'duration': 15,
                },
              ],
            },
          ]),
          200,
        );
      }),
    );
  });
  tearDown(() => db.close());

  test('searches/imports by RJ, merges sources and saves offline', () async {
    await works.upsertSourceWork(
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'catalog-42',
        rj: 'RJ001234',
        title: 'Rainy Evening',
      ),
    );
    final discover = DiscoverController(source: source, works: works);
    final library = LibraryController(works: works);
    await discover.search('rain');
    expect(discover.results.single.rj, 'RJ001234');
    await discover.importWork(discover.results.single);
    await library.load();
    expect(
      library.library.single.sourceWorks.map((s) => s.sourceKey),
      containsAll(['asmr-one', 'eara']),
    );
    expect(
      library.library.single.sourceWorks.last.tracks.map((t) => t.title),
      contains('Whisper'),
    );

    await works.setFavorite('RJ001234', true);
    await library.load();
    expect(library.saved.single.rj, 'RJ001234');
    discover.dispose();
    library.dispose();
  });

  test('收藏分类和聆听状态由本地 RJ 作品驱动', () async {
    await works.upsertSourceWork(
      const SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-7',
        rj: 'RJ007777',
        title: 'Local collection item',
      ),
    );
    await works.setFavorite('RJ007777', true);
    final controller = LibraryController(works: works);
    await controller.load();
    final collectionId = await works.createSavedCollection('睡前');
    await controller.reloadSaved();
    await controller.setSavedCollectionMembership(
      collectionId,
      'RJ007777',
      true,
    );

    expect(controller.totalSavedCount, 1);
    expect(controller.savedCollections.single.workCount, 1);
    await controller.selectSavedCollection(collectionId);
    expect(controller.saved.single.rj, 'RJ007777');
    await controller.setListeningState('RJ007777', ListeningState.listened);
    await controller.setSavedListeningState(ListeningState.listened);
    expect(controller.saved.single.listeningState, ListeningState.listened);
    await controller.renameSavedCollection(collectionId, '睡前收听');
    expect(controller.savedCollections.single.name, '睡前收听');
    await controller.deleteSavedCollection(collectionId);
    expect(controller.selectedSavedCollectionId, isNull);
    expect(controller.savedCollections, isEmpty);
    controller.dispose();
  });

  testWidgets('detail shows source labels and nested track tree', (
    tester,
  ) async {
    const work = Work(
      rj: 'RJ001234',
      title: 'Rainy Evening',
      sourceWorks: [
        SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'a1',
          rj: 'RJ001234',
          title: 'Rainy Evening',
        ),
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'jp-42',
          rj: 'RJ001234',
          title: 'Rainy Evening',
          tracks: [
            TrackNode(
              trackKey: 'voice',
              parentKey: null,
              title: 'Whisper',
              type: 'audio',
              sortOrder: 0,
            ),
            TrackNode(
              trackKey: 'vol1',
              parentKey: null,
              title: 'Vol. 1',
              type: 'folder',
              sortOrder: 1,
            ),
            TrackNode(
              trackKey: 'inside',
              parentKey: 'vol1',
              title: 'Nested Voice',
              type: 'audio',
              streamUrl: 'https://media.test/nested.mp3',
              fileSizeBytes: 2048,
              sortOrder: 0,
            ),
          ],
        ),
      ],
      isFavorite: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: works,
          onChanged: () async {},
          initialSourceKey: 'eara',
        ),
      ),
    );
    await tester.scrollUntilVisible(find.text('Whisper'), 120);
    await tester.pumpAndSettle();
    expect(find.text('Eara'), findsOneWidget);
    expect(find.text('Whisper'), findsOneWidget);
    expect(find.text('Nested Voice'), findsNothing);
    expect(find.text('1 音频 · 2.0 KB'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('ASMR.ONE'), 120);
    await tester.pumpAndSettle();
    expect(find.text('ASMR.ONE'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Vol. 1'), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vol. 1'));
    await tester.pumpAndSettle();
    expect(find.text('Nested Voice'), findsOneWidget);
    expect(find.byTooltip('下载'), findsOneWidget);
  });

  testWidgets('收藏页可在本地读取失败后重试', (tester) async {
    final controller = _FailingLibraryController(works: works);
    await controller.load();
    expect(controller.error, isNotNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SavedScreen(controller: controller)),
      ),
    );
    expect(find.text('重试'), findsOneWidget);
    final callsBeforeRetry = controller.loadCalls;
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(controller.loadCalls, callsBeforeRetry + 1);
    expect(controller.error, isNotNull);
    controller.dispose();
  });

  test('cloud removal leaves local favorite membership unchanged', () async {
    const rj = 'RJ009876';
    await works.upsertSourceWork(
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'asmr-one-works-9876',
        rj: rj,
        title: 'Cloud playlist work',
      ),
    );
    await works.setFavorite(rj, true, sourceKey: 'local');
    await works.cacheAccountPlaylist(
      sourceKey: 'asmr-one',
      playlistId: 'playlist-1',
      name: 'Night',
    );
    await works.replaceAccountPlaylistWorks('asmr-one', 'playlist-1', [rj]);

    final controller = LibraryController(works: works);
    await controller.load();
    await works.setAccountPlaylistMembership(
      sourceKey: 'asmr-one',
      playlistId: 'playlist-1',
      rjInput: rj,
      isMember: false,
    );

    expect(
      await works.listAccountPlaylistRjs('asmr-one', 'playlist-1'),
      isEmpty,
    );
    expect(await works.listSourceFavoriteRjs('local'), contains(rj));
    expect(controller.saved.single.rj, rj);
    controller.dispose();
  });

  test(
    'HTTP search failure leaves previously imported work available offline',
    () async {
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'existing',
          rj: 'RJ009999',
          title: 'Offline Work',
        ),
      );
      final broken = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('offline', 503)),
      );
      final controller = DiscoverController(source: broken, works: works);
      await controller.search('anything');
      final library = await works.listLibrary();
      expect(controller.error, contains('搜索失败'));
      expect(library.map((work) => work.title), contains('Offline Work'));
      controller.dispose();
    },
  );
}
