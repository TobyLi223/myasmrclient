import 'dart:async';
import 'dart:convert';

import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/mini_player.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/discover/discover_screen.dart';
import 'package:asmr_client/features/library/library_controller.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/domain/catalog_filters.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MetadataReadCountingWork extends SourceWork {
  _MetadataReadCountingWork()
    : super(
        sourceKey: 'eara',
        sourceId: 'metadata-read-count',
        rj: 'RJ000001',
        title: 'Metadata read count',
        metadataJson: '{"cvs":["Voice Actor"]}',
      );

  int metadataReads = 0;

  @override
  String? get metadataJson {
    metadataReads++;
    return super.metadataJson;
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  Future<void> verifySwipeToOuterFavorites(
    WidgetTester tester, {
    required String sourceKey,
    required DiscoverHomePage homePage,
  }) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller =
        DiscoverController(
            source: EaraRepository(
              backendBaseUri: Uri.parse('https://backend.test'),
              client: MockClient(
                (_) async => http.Response('{"items":[]}', 200),
              ),
            ),
            works: WorkRepository(database: database),
            asmrOneSource: AsmrOneRepository(
              baseUri: Uri.parse('https://asmr-one.test'),
              client: MockClient(
                (_) async => http.Response('{"works":[]}', 200),
              ),
            ),
          )
          ..selectedSource = sourceKey
          ..selectedHomePage = homePage;
    final outerPageController = PageController();
    var forwardSwipeCount = 0;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      outerPageController.dispose();
      await tester.runAsync(database.close);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageView(
            controller: outerPageController,
            children: [
              DiscoverScreen(
                controller: controller,
                onSwipePastLastPage: () {
                  forwardSwipeCount++;
                  if (outerPageController.hasClients) {
                    unawaited(
                      outerPageController.animateToPage(
                        1,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      ),
                    );
                  }
                },
              ),
              const Center(
                key: ValueKey('outer-favorites-page'),
                child: Text('收藏页'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final homePages = find.byKey(const ValueKey('home-pages'));
    expect(
      tester.widget<PageView>(homePages).controller!.page,
      closeTo(homePage.index, 0.01),
    );
    await tester.drag(homePages, const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(forwardSwipeCount, 1);
    expect(outerPageController.page, closeTo(1, 0.01));
    expect(find.byKey(const ValueKey('outer-favorites-page')), findsOneWidget);
  }

  testWidgets('Eara home swipe can continue to the outer favorites page', (
    tester,
  ) async {
    await verifySwipeToOuterFavorites(
      tester,
      sourceKey: 'eara',
      homePage: DiscoverHomePage.warehouse,
    );
  });

  testWidgets(
    'ASMR.ONE recommendation end swipe can continue to the outer favorites page',
    (tester) async {
      await verifySwipeToOuterFavorites(
        tester,
        sourceKey: 'asmr-one',
        homePage: DiscoverHomePage.personalized,
      );
    },
  );

  testWidgets('home search stays visible while the feed is loading', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final response = Completer<http.Response>();
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) => response.future),
      ),
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );

    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-switch-source')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    response.complete(http.Response('{"items":[]}', 200));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('lazy-built Eara cards resolve and show their total duration', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    var trackRequests = 0;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/jp-asmr/tracks') {
            trackRequests++;
            return http.Response(
              '[{"id":"voice-a","title":"Voice A.mp3","type":"audio",'
              '"duration_seconds":120},'
              '{"id":"voice-b","title":"Voice B.mp3","type":"audio",'
              '"duration_seconds":30}]',
              200,
            );
          }
          return http.Response('{"items":[]}', 200);
        }),
      ),
      works: works,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.runAsync(database.close);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    controller
      ..results = const [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'visible-duration-card',
          rj: 'RJ000047',
          title: 'Visible duration card',
        ),
      ]
      ..notifyListeners();
    await tester.pump();

    await _waitForTestCondition(
      tester,
      () => controller.results.single.duration != null,
    );
    expect(controller.results.single.duration, const Duration(seconds: 150));
    expect(find.text('3min'), findsOneWidget);
    expect(trackRequests, 1);

    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(trackRequests, 1);
  });

  testWidgets('empty initial feed continues pagination without a manual tap', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final firstPage = Completer<http.Response>();
    final secondPage = Completer<http.Response>();
    final requestedPages = <int>[];
    final logs = DeveloperLogService();
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      developerLogs: logs,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          final page = int.parse(request.url.queryParameters['page']!);
          requestedPages.add(page);
          if (page == 1) return firstPage.future;
          return secondPage.future;
        }),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _waitForTestCondition(tester, () => requestedPages.length == 1);
    await tester.pump();

    expect(controller.isLoading, isTrue);
    expect(find.text('加载更多'), findsNothing);
    expect(requestedPages, [1]);

    firstPage.complete(
      http.Response(
        '{"works":[],"pagination":'
        '{"currentPage":1,"pageSize":20,"totalCount":40}}',
        200,
      ),
    );
    await _waitForTestCondition(tester, () => requestedPages.length == 2);
    await tester.pump();

    expect(requestedPages, [1, 2]);
    expect(controller.isLoadingMore, isTrue);
    expect(find.text('加载更多'), findsNothing);
    expect(
      find.byKey(const ValueKey('home-empty-feed-loading')),
      findsOneWidget,
    );
    secondPage.complete(
      http.Response(
        '{"works":[{"id":2,"source_id":"RJ000002",'
        '"title":"Continuation work"}],'
        '"pagination":{"currentPage":2,"pageSize":20,"totalCount":40}}',
        200,
      ),
    );
    await _waitForTestCondition(tester, () => !controller.isLoadingMore);
    await tester.pump();
    expect(controller.isLoadingMore, isFalse);
    expect(
      controller.error,
      isNull,
      reason: logs.entries.map((entry) => entry.message).join('\n'),
    );
    expect(controller.selectedSource, 'asmr-one');
    expect(controller.results.map((work) => work.title), ['Continuation work']);

    controller.dispose();
    await tester.runAsync(controller.waitForPendingCardHydrations);
    await tester.runAsync(database.close);
  });

  testWidgets(
    'preloads the next page after the fifth card has left the viewport',
    (tester) async {
      tester.view.physicalSize = const Size(400, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final requestedPages = <int>[];
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: WorkRepository(database: database),
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((request) async {
            final page = int.parse(request.url.queryParameters['page']!);
            requestedPages.add(page);
            if (page == 3) {
              return http.Response(
                '{"works":[],"pagination":'
                '{"currentPage":3,"pageSize":20,"totalCount":60}}',
                200,
              );
            }
            final firstId = (page - 1) * 20 + 1;
            final works = List.generate(
              20,
              (index) =>
                  '{"id":${firstId + index},"source_id":"RJ${(firstId + index).toString().padLeft(6, '0')}",'
                  '"title":"Work ${firstId + index}"}',
            ).join(',');
            return http.Response(
              '{"works":[$works],"pagination":'
              '{"currentPage":$page,"pageSize":20,"totalCount":60}}',
              200,
            );
          }),
        ),
      )..selectedSource = 'asmr-one';
      addTearDown(() async {
        await tester.runAsync(controller.waitForPendingCardHydrations);
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        await tester.runAsync(database.close);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await _waitForTestCondition(tester, () => !controller.isLoading);
      await tester.pump(const Duration(milliseconds: 500));
      expect(requestedPages, [1]);
      expect(controller.results, hasLength(20));

      final fifthCard = find.byKey(const ValueKey('home-feed-work-asmr-one-5'));
      final scrollView = find.byKey(const ValueKey('home-work-grid-warehouse'));
      await tester.scrollUntilVisible(
        find.text('Work 5'),
        160,
        scrollable: find
            .descendant(of: scrollView, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      expect(fifthCard, findsOneWidget);
      expect(requestedPages, [1]);
      expect(
        tester.getRect(fifthCard).bottom,
        greaterThan(tester.getRect(scrollView).top),
      );

      await tester.drag(scrollView, const Offset(0, -1200));
      await _waitForTestCondition(tester, () => controller.isLoadingMore);
      await tester.pump(const Duration(milliseconds: 300));
      await _waitForTestCondition(tester, () => !controller.isLoadingMore);
      await tester.pump();
      expect(requestedPages, [1, 2]);
      expect(controller.results, hasLength(40));

      await tester.drag(scrollView, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      final twentyFifthCard = find.byKey(
        const ValueKey('home-feed-work-asmr-one-25'),
      );
      expect(twentyFifthCard, findsOneWidget);
      expect(requestedPages, [1, 2]);
      expect(
        tester.getRect(twentyFifthCard).bottom,
        greaterThan(tester.getRect(scrollView).top),
      );

      await tester.drag(scrollView, const Offset(0, -1200));
      await _waitForTestCondition(tester, () => requestedPages.length == 3);
      await _waitForTestCondition(tester, () => !controller.isLoadingMore);
      await tester.pump();
      expect(requestedPages, [1, 2, 3]);
    },
  );

  testWidgets('preloads after fast scrolling past an unbuilt fifth card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(590, 270);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, requestedPages) = await _pumpPagedAsmrFeed(
      tester,
      worksPerPage: const [20, 20],
    );
    await _waitForTestCondition(tester, () => controller.results.length == 20);
    await tester.pump();

    final fifthCard = find.byKey(
      const ValueKey('home-feed-work-asmr-one-5'),
      skipOffstage: false,
    );
    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    expect(fifthCard, findsNothing);
    expect(requestedPages, [1]);

    await tester.drag(grid, Offset(0, -scroll.position.maxScrollExtent - 40));
    await _waitForTestCondition(tester, () => controller.results.length == 40);

    expect(requestedPages, [1, 2]);
    expect(controller.results.last.title, 'Paged work 40');
  });

  testWidgets('preloads when one viewport remains in the loaded feed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, requestedPages) = await _pumpPagedAsmrFeed(
      tester,
      worksPerPage: const [20, 20],
    );
    await _waitForTestCondition(
      tester,
      () => controller.results.length == 20 && !controller.isLoading,
    );
    await tester.pump();

    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    final position = scroll.position;
    expect(position.maxScrollExtent, greaterThan(position.viewportDimension));
    position.jumpTo(position.maxScrollExtent - position.viewportDimension - 20);
    await tester.pump();
    expect(requestedPages, [1]);

    position.jumpTo(position.maxScrollExtent - position.viewportDimension + 50);
    expect(controller.hasNextPage, isTrue);
    expect(controller.isLoading, isFalse);
    expect(controller.isLoadingMore, isFalse);
    await _waitForTestCondition(tester, () => requestedPages.length == 2);
    await _waitForTestCondition(tester, () => controller.results.length == 40);
    expect(requestedPages, [1, 2]);
  });

  testWidgets('checks a near-tail feed when its page becomes active again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, requestedPages) = await _pumpPagedAsmrFeed(
      tester,
      worksPerPage: const [20, 20],
    );
    await _waitForTestCondition(
      tester,
      () => controller.results.length == 20 && !controller.isLoading,
    );
    await tester.pump();

    final grid = find.byKey(
      const ValueKey('home-work-grid-warehouse'),
      skipOffstage: false,
    );
    final warehouseScroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    controller
      ..popularWorks = [
        SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'popular',
          rj: 'RJ000099',
          title: 'Popular work',
        ),
      ]
      ..selectedHomePage = DiscoverHomePage.popular
      ..notifyListeners();
    await tester.pumpAndSettle();

    final position = warehouseScroll.position;
    position.jumpTo(position.maxScrollExtent - position.viewportDimension - 20);
    await tester.pump();
    expect(requestedPages, [1]);
    position.jumpTo(position.maxScrollExtent - position.viewportDimension + 50);
    await tester.pump();
    expect(requestedPages, [1]);

    controller
      ..selectedHomePage = DiscoverHomePage.warehouse
      ..notifyListeners();
    await tester.pumpAndSettle();
    await _waitForTestCondition(tester, () => requestedPages.length == 2);
    expect(requestedPages, [1, 2]);
  });

  testWidgets('does not paginate when a local filter hides the loaded feed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settingsDatabase = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings = AppSettingsController(
      AppSettingsRepository(database: settingsDatabase),
    );
    await tester.runAsync(settings.load);
    addTearDown(() async {
      settings.dispose();
      await tester.runAsync(settingsDatabase.close);
    });
    final (controller, requestedPages) = await _pumpPagedAsmrFeed(
      tester,
      worksPerPage: const [20, 20],
      settings: settings,
    );
    await _waitForTestCondition(
      tester,
      () => controller.results.length == 20 && !controller.isLoading,
    );
    await tester.pump();
    expect(requestedPages, [1]);

    final grid = find.byKey(
      const ValueKey('home-work-grid-warehouse'),
      skipOffstage: false,
    );
    final warehouseScroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    controller
      ..popularWorks = [
        SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'popular',
          rj: 'RJ000099',
          title: 'Popular work',
        ),
      ]
      ..selectedHomePage = DiscoverHomePage.popular
      ..notifyListeners();
    await tester.pumpAndSettle();
    final position = warehouseScroll.position;
    position.jumpTo(position.maxScrollExtent - position.viewportDimension + 50);
    await tester.pump();
    expect(requestedPages, [1]);

    await tester.runAsync(
      () => settings.setGlobalFilterText('no-title-can-match-this'),
    );
    await tester.pumpAndSettle();
    controller
      ..selectedHomePage = DiscoverHomePage.warehouse
      ..notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('作品均被全局筛选条件隐藏'), findsOneWidget);
    expect(requestedPages, [1]);
  });

  testWidgets('continues a short feed that cannot be scrolled yet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, requestedPages) = await _pumpPagedAsmrFeed(
      tester,
      worksPerPage: const [1, 1, 3],
    );

    await _waitForTestCondition(tester, () => controller.results.length == 5);

    expect(requestedPages, [1, 2, 3]);
    expect(controller.hasNextPage, isFalse);
    expect(find.text('Paged work 43'), findsOneWidget);
  });

  testWidgets('exhausted empty feed stops the continuation state', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final requestedPages = <int>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          final page = int.parse(request.url.queryParameters['page']!);
          requestedPages.add(page);
          return http.Response(
            '{"works":[],"pagination":'
            '{"currentPage":$page,"pageSize":20,"totalCount":40}}',
            200,
          );
        }),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    for (var index = 0; index < 3; index++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    expect(requestedPages, [1, 2]);
    expect(controller.hasNextPage, isFalse);
    expect(find.text('暂时没有作品'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(find.byKey(const ValueKey('home-empty-feed-loading')), findsNothing);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  test(
    'opening a work loads tracks before returning to the detail route',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      final works = WorkRepository(database: database);
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((request) async {
            if (request.url.path == '/api/jp-asmr/tracks') {
              return http.Response(
                '{"items":[{"id":"track-1","title":"Track one.mp3",'
                '"type":"audio","mediaStreamUrl":"https://media.test/track.mp3"}]}',
                200,
              );
            }
            return http.Response('{"items":[]}', 200);
          }),
        ),
        works: works,
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((_) async => http.Response('{"works":[]}', 200)),
        ),
      );

      final detail = await controller.openWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'RJ000001',
          rj: 'RJ000001',
          title: 'Track work',
        ),
      );

      expect(detail.tracks, hasLength(1));
      expect(detail.tracks.single.title, 'Track one.mp3');

      controller.dispose();
      await database.close();
    },
  );

  testWidgets('opens detail immediately while track response is pending', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final tracksResult = Completer<SourceWork>();
    final controller = _DelayedTrackDiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      tracksResult: tracksResult.future,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );
    final library = LibraryController(works: works);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverScreen(controller: controller, library: library),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller
      ..results = const [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'RJ000777',
          rj: 'RJ000777',
          title: 'Async card work',
        ),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Async card work'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('来源与文件'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('work-detail-track-loading')),
      findsOneWidget,
    );

    tracksResult.complete(
      const SourceWork(
        sourceKey: 'eara',
        sourceId: 'RJ000777',
        rj: 'RJ000777',
        title: 'Async card work',
        tracks: [
          TrackNode(
            trackKey: 'voice',
            parentKey: null,
            title: 'Ready voice.mp3',
            type: 'audio',
            sortOrder: 0,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ready voice.mp3'), findsOneWidget);

    controller.dispose();
    library.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('home opens the compact two-column catalog filter panel', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final requests = <http.Request>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"works":[]}', 200);
        }),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    final requestCountBeforeOpen = requests.length;
    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();

    expect(find.text('排序与筛选'), findsNothing);
    expect(find.text('升序'), findsOneWidget);
    expect(find.text('仅字幕'), findsOneWidget);
    expect(find.text('翻译版'), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-sort-sales')), findsOneWidget);
    final sortGrid = find.byKey(const ValueKey('discover-sort-grid'));
    expect(sortGrid, findsOneWidget);
    expect(
      find.descendant(
        of: sortGrid,
        matching: find.byIcon(Icons.radio_button_checked),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: sortGrid,
        matching: find.byIcon(Icons.radio_button_unchecked),
      ),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('discover-sort-userRating')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('discover-sort-totalRating')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('discover-direction-ascending')),
      findsOneWidget,
    );
    final panel = find.byKey(const ValueKey('discover-filter-panel-surface'));
    expect(
      find.descendant(of: panel, matching: find.byType(CheckboxListTile)),
      findsNothing,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(Checkbox)),
      findsNothing,
    );
    final equalWidthOptions = [
      const ValueKey('discover-direction-ascending'),
      const ValueKey('discover-subtitle-filter'),
      const ValueKey('discover-sort-sales'),
      const ValueKey('discover-sort-price'),
    ];
    final optionWidths = equalWidthOptions
        .map((key) => tester.getSize(find.byKey(key)).width)
        .toList();
    for (final width in optionWidths.skip(1)) {
      expect(width, closeTo(optionWidths.first, 0.01));
    }
    expect(
      tester
          .getSize(find.byKey(const ValueKey('discover-direction-ascending')))
          .height,
      30,
    );
    final searchField = tester.widget<TextField>(
      find.byKey(const ValueKey('home-search-query')),
    );
    final subtitleLabel = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('discover-subtitle-filter')),
        matching: find.text('仅字幕'),
      ),
    );
    expect(searchField.decoration?.hintStyle?.fontSize, 14);
    expect(subtitleLabel.style?.fontSize, 14);
    final panelRect = tester.getRect(panel);
    final searchRect = tester.getRect(
      find.byKey(const ValueKey('home-search-surface')),
    );
    final screenWidth = MediaQuery.sizeOf(tester.element(panel)).width;
    final panelSurface = tester.widget<Material>(panel);
    final panelConstraints = tester.widget<ConstrainedBox>(
      find.ancestor(of: panel, matching: find.byType(ConstrainedBox)).first,
    );
    expect(panelRect.top, greaterThanOrEqualTo(searchRect.bottom));
    expect(panelRect.left, greaterThanOrEqualTo(0));
    expect(panelRect.right, lessThanOrEqualTo(screenWidth));
    expect(
      panelConstraints.constraints.maxWidth,
      closeTo(screenWidth * 0.58, 0.01),
    );
    expect(panelRect.width, lessThanOrEqualTo(screenWidth * 0.58));
    expect(screenWidth - panelRect.right, closeTo(8, 1));
    expect(panelSurface.color, isNot(Colors.transparent));
    expect(panelSurface.color!.a, lessThan(1));
    expect(panelRect.height, lessThan(430));
    expect(
      tester
          .getRect(find.byKey(const ValueKey('discover-direction-ascending')))
          .center
          .dx,
      lessThan(
        tester
            .getRect(find.byKey(const ValueKey('discover-sort-sales')))
            .center
            .dx,
      ),
    );

    final salesSort = find.byKey(const ValueKey('discover-sort-sales'));
    await tester.tap(salesSort);
    await tester.pumpAndSettle();
    expect(controller.filters.sort, CatalogSortOption.sales);
    final salesPill = tester.widget<AnimatedContainer>(
      find.descendant(of: salesSort, matching: find.byType(AnimatedContainer)),
    );
    expect(
      (salesPill.decoration! as BoxDecoration).color,
      Theme.of(tester.element(panel)).colorScheme.primary
          .withValues(alpha: 0.56),
    );

    final ascendingSort = find.byKey(
      const ValueKey('discover-direction-ascending'),
    );
    await tester.tap(ascendingSort);
    await tester.pumpAndSettle();
    expect(controller.filters.direction, SortDirection.ascending);
    expect(
      find.byKey(const ValueKey('discover-filter-active-dot')),
      findsNothing,
    );
    expect(panelRect.height, lessThanOrEqualTo(500));

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('discover-filter-panel-surface')),
      findsNothing,
    );
    expect(requests.length, greaterThan(requestCountBeforeOpen));
    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('compact home header fits a phone width with glass controls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-tab-warehouse')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-tab-popular')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-tab-personalized')), findsOneWidget);
    final searchField = tester.widget<TextField>(
      find.byKey(const ValueKey('home-search-query')),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('home-search-touch-target')))
          .height,
      44,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('home-search-surface'))).height,
      40,
    );
    expect(searchField.textAlign, TextAlign.start);
    expect(searchField.textAlignVertical, TextAlignVertical.center);
    expect(find.text('搜索 RJ 号、作品名或标签'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('home-tab-popular'))).width,
      greaterThan(70),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('home-tab-popular'))).width,
      lessThan(110),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('home-tab-warehouse'))).dx,
      greaterThan(0),
    );
    for (final page in DiscoverHomePage.values) {
      final tab = find.byKey(ValueKey('home-tab-${page.name}'));
      expect(
        tester
            .widget<Semantics>(
              find.ancestor(of: tab, matching: find.byType(Semantics)).first,
            )
            .properties
            .label,
        isNot(contains('${page.index + 1}')),
      );
    }
    expect(find.byType(BackdropFilter), findsAtLeastNWidgets(2));
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('scrolling the feed keeps search pinned and hides page tabs', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    controller
      ..results = [
        for (var index = 0; index < 30; index++)
          SourceWork(
            sourceKey: 'eara',
            sourceId: '$index',
            rj: 'RJ${index.toString().padLeft(6, '0')}',
            title: 'Scrollable item $index',
          ),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();

    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    await tester.drag(grid, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-switch-source')), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('home-tab-warehouse'))).dy,
      lessThan(0),
    );

    await tester.drag(grid, const Offset(0, 320));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-switch-source')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-tab-warehouse')), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('home cards reuse metadata already parsed for feed filtering', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );
    final work = _MetadataReadCountingWork();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.runAsync(database.close);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    controller
      ..isLoading = true
      ..results = [work]
      ..notifyListeners();
    await tester.pump();

    expect(work.metadataReads, 1);
    expect(find.text('Metadata read count'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home tabs share card visibility colors and enabled metadata', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings =
        AppSettingsController(AppSettingsRepository(database: database))
          ..settings = const AppSettings(
            cardTagColors: {CardTagCategory.tags: 'error'},
            visibleCardTags: {CardTagCategory.tags},
          );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';
    SourceWork work(String id, String title) => SourceWork(
      sourceKey: 'asmr-one',
      sourceId: id,
      rj: 'RJ$id',
      title: title,
      tags: const ['ASMR'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverScreen(controller: controller, settings: settings),
        ),
      ),
    );
    controller
      ..results = [work('all', 'All page card')]
      ..popularWorks = [work('hot', 'Popular page card')]
      ..personalizedWorks = [work('recommended', 'Recommended page card')]
      ..notifyListeners();
    await tester.pumpAndSettle();

    final expectedColor = Theme.of(
      tester.element(find.byKey(const ValueKey('home-pages'))),
    ).colorScheme.errorContainer.withValues(alpha: 0.82);
    for (final page in DiscoverHomePage.values) {
      if (controller.selectedHomePage != page) {
        await tester.tap(find.byKey(ValueKey('home-tab-${page.name}')));
        await tester.pumpAndSettle();
      }
      final chip = tester.widget<ActionChip>(
        find.widgetWithText(ActionChip, 'ASMR'),
      );
      expect(chip.onPressed, isNotNull, reason: '${page.name} chip is enabled');
      expect(chip.backgroundColor, expectedColor);
      expect(
        find.text('All page card'),
        page == DiscoverHomePage.warehouse ? findsOneWidget : findsNothing,
      );
    }
    expect(find.text('Recommended page card'), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('Eara source hides the home page tabs', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings =
        AppSettingsController(AppSettingsRepository(database: database))
          ..settings = const AppSettings(
            cardTagColors: {CardTagCategory.tags: 'error'},
            visibleCardTags: {CardTagCategory.tags},
          );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverScreen(controller: controller, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-search-query')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-tab-warehouse')), findsNothing);
    expect(find.byKey(const ValueKey('home-tab-popular')), findsNothing);
    expect(find.byKey(const ValueKey('home-tab-personalized')), findsNothing);
    controller
      ..results = [
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-all',
          rj: 'RJ001240',
          title: 'Eara all card',
          tags: ['ASMR'],
        ),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();
    final scheme = Theme.of(
      tester.element(find.byKey(const ValueKey('home-search-query'))),
    ).colorScheme;
    final chip = tester.widget<ActionChip>(
      find.widgetWithText(ActionChip, 'ASMR'),
    );
    expect(chip.onPressed, isNotNull);
    expect(chip.backgroundColor, scheme.errorContainer.withValues(alpha: 0.82));
    expect(find.text('Eara all card'), findsOneWidget);
    controller.dispose();
    settings.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('search and filters stay with the selected home page', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('home-tab-popular')));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('home-search-query'));
    await tester.enterText(search, 'popular phrase');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(controller.selectedHomePage, DiscoverHomePage.popular);
    expect(controller.query, 'popular phrase');
    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discover-sort-sales')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('discover-sort-userRating')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('discover-subtitle-filter')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('discover-translation-filter')),
      findsOneWidget,
    );

    final filtersBeforeDisabledTap = controller.filters;
    final selectedDescending = find.byKey(
      const ValueKey('discover-direction-descending'),
    );
    final selectedDescendingPill = tester.widget<AnimatedContainer>(
      find.descendant(
        of: selectedDescending,
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (selectedDescendingPill.decoration! as BoxDecoration).color,
      Theme.of(tester.element(selectedDescending)).colorScheme.primary
          .withValues(alpha: 0.56),
    );
    final salesSort = tester.widget<InkWell>(
      find.byKey(const ValueKey('discover-sort-sales')),
    );
    final salesLabel = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('discover-sort-sales')),
        matching: find.text('销量'),
      ),
    );
    final ascendingSort = tester.widget<InkWell>(
      find.byKey(const ValueKey('discover-direction-ascending')),
    );
    final translationFilter = tester.widget<InkWell>(
      find.byKey(const ValueKey('discover-translation-filter')),
    );
    expect(salesSort.onTap, isNull);
    expect(salesLabel.style?.color?.a, lessThan(0.5));
    expect(ascendingSort.onTap, isNull);
    expect(translationFilter.onTap, isNull);

    await tester.tap(find.byKey(const ValueKey('discover-sort-sales')));
    await tester.tap(
      find.byKey(const ValueKey('discover-direction-ascending')),
    );
    await tester.tap(find.byKey(const ValueKey('discover-translation-filter')));
    await tester.pumpAndSettle();
    expect(controller.filters.sort, filtersBeforeDisabledTap.sort);
    expect(controller.filters.direction, filtersBeforeDisabledTap.direction);
    expect(controller.filters.translationOnly, isFalse);

    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('discover-subtitle-filter')),
          )
          .onTap,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('discover-subtitle-filter')));
    await tester.pumpAndSettle();
    expect(controller.filters.hasSubtitle, isTrue);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.popular);
    expect(controller.filters.hasSubtitle, isTrue);
    await tester.tap(find.byKey(const ValueKey('home-tab-warehouse')));
    await tester.pumpAndSettle();
    expect(controller.query, isEmpty);
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(controller.filters.hasSubtitle, isFalse);

    await tester.tap(find.byKey(const ValueKey('home-tab-popular')));
    await tester.pumpAndSettle();
    expect(controller.query, 'popular phrase');
    expect(controller.filters.hasSubtitle, isTrue);
    expect(tester.widget<TextField>(search).controller!.text, 'popular phrase');

    await tester.tap(find.byKey(const ValueKey('home-tab-personalized')));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.personalized);
    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discover-sort-sales')), findsOneWidget);
    final selectedCollectionDate = find.byKey(
      const ValueKey('discover-sort-collectionDate'),
    );
    final selectedCollectionDatePill = tester.widget<AnimatedContainer>(
      find.descendant(
        of: selectedCollectionDate,
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (selectedCollectionDatePill.decoration! as BoxDecoration).color,
      Theme.of(tester.element(selectedCollectionDate)).colorScheme.primary
          .withValues(alpha: 0.56),
    );
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('discover-sort-sales')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('discover-direction-ascending')),
          )
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('discover-subtitle-filter')),
          )
          .onTap,
      isNotNull,
    );
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('discover-translation-filter')),
          )
          .onTap,
      isNull,
    );
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets(
    'empty focused search shows X and X only dismisses history and focus',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final settings = AppSettingsController(
        AppSettingsRepository(database: database),
      )..settings = const AppSettings(recentSearches: ['雨声']);
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: WorkRepository(database: database),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverScreen(controller: controller, settings: settings),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final search = find.byKey(const ValueKey('home-search-query'));
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.text('最近搜索'), findsOneWidget);
      expect(find.text('雨声'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-search-clear')), findsOneWidget);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);

      await tester.tap(find.byKey(const ValueKey('home-search-clear')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('最近搜索'), findsNothing);
      expect(find.text('雨声'), findsNothing);
      expect(settings.settings.recentSearches, ['雨声']);
      expect(controller.query, isEmpty);

      controller.dispose();
      settings.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'source switching, feed scrolling, and outer navigation dismiss search suggestions',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: WorkRepository(database: database),
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((_) async => http.Response('{"works":[]}', 200)),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverScreen(controller: controller),
            bottomNavigationBar: TextButton(
              key: const ValueKey('test-main-favorites'),
              onPressed: () {},
              child: const Text('收藏'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final search = find.byKey(const ValueKey('home-search-query'));
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.tap(find.byKey(const ValueKey('home-switch-source')));
      await tester.pumpAndSettle();
      expect(controller.selectedSource, 'asmr-one');
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('暂无搜索历史'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('home-switch-source')));
      await tester.pumpAndSettle();
      controller
        ..results = [
          for (var index = 0; index < 30; index++)
            SourceWork(
              sourceKey: 'eara',
              sourceId: 'focus-$index',
              rj: 'RJ${index.toString().padLeft(6, '0')}',
              title: 'Feed work $index with enough text for scroll testing',
            ),
        ]
        ..notifyListeners();
      await tester.pumpAndSettle();

      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
      final scrollable = find.descendant(
        of: grid,
        matching: find.byType(Scrollable),
      );
      await tester.drag(scrollable.first, const Offset(0, -420));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('暂无搜索历史'), findsNothing);

      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('test-main-favorites')));
      await tester.pump();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('暂无搜索历史'), findsNothing);

      controller.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'clearing search keeps results until an empty search is submitted',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final requests = <http.Request>[];
      int searchRequestCount() => requests
          .where((request) => request.url.path == '/api/jp-asmr/search')
          .length;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.queryParameters['q'] == 'rain') {
              return http.Response(
                '{"items":[{"id":"search-rain","rj":"RJ009001",'
                '"title":"Search result"}],"total":1,"limit":20,"offset":0}',
                200,
              );
            }
            return http.Response('{"items":[]}', 200);
          }),
        ),
        works: WorkRepository(database: database),
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((_) async => http.Response('{"works":[]}', 200)),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      controller
        ..results = [
          for (var index = 0; index < 30; index++)
            SourceWork(
              sourceKey: 'eara',
              sourceId: 'feed-$index',
              rj: 'RJ${index.toString().padLeft(6, '0')}',
              title:
                  'Feed work $index with a long enough title to fill the grid',
            ),
        ]
        ..notifyListeners();
      await tester.pumpAndSettle();

      final search = find.byKey(const ValueKey('home-search-query'));
      final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
      await tester.drag(grid, const Offset(0, -700));
      await tester.pumpAndSettle();
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)).first,
      );
      final browsedOffset = scrollable.position.pixels;
      expect(browsedOffset, greaterThan(0));

      await tester.enterText(search, 'rain');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _waitForTestCondition(tester, () => !controller.isLoading);
      await tester.pumpAndSettle();
      expect(
        controller.results.map((work) => work.title).toList(),
        ['Search result'],
        reason:
            'query=${controller.query} requests=${requests.map((r) => r.url)}',
      );
      expect(searchRequestCount(), 2);

      await tester.tap(find.byKey(const ValueKey('home-search-clear')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(controller.query, 'rain');
      expect(controller.results.map((work) => work.title), ['Search result']);
      expect(searchRequestCount(), 2);

      await tester.enterText(search, 'different');
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(controller.query, 'rain');
      expect(controller.results.map((work) => work.title), ['Search result']);
      expect(searchRequestCount(), 2);

      await tester.tap(search);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(controller.query, isEmpty);
      expect(controller.results, hasLength(30));
      expect(searchRequestCount(), 2);
      expect(scrollable.position.pixels, closeTo(browsedOffset, 1));

      controller.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets('search loading and feed restoration do not render at the top', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final searchStarted = Completer<void>();
    final searchResponse = Completer<http.Response>();
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          if (request.url.queryParameters['q'] == 'rain') {
            if (!searchStarted.isCompleted) searchStarted.complete();
            return searchResponse.future;
          }
          return http.Response('{"items":[]}', 200);
        }),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    controller
      ..results = [
        for (var index = 0; index < 30; index++)
          SourceWork(
            sourceKey: 'eara',
            sourceId: 'feed-$index',
            rj: 'RJ${index.toString().padLeft(6, '0')}',
            title: 'Feed work $index with a long enough title to fill the grid',
          ),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();

    final search = find.byKey(const ValueKey('home-search-query'));
    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    await tester.drag(grid, const Offset(0, -700));
    await tester.pumpAndSettle();
    final scrollableFinder = find.descendant(
      of: find.byKey(const ValueKey('home-scroll-warehouse')),
      matching: find.byType(Scrollable, skipOffstage: false),
      skipOffstage: false,
    );
    double currentScrollOffset() =>
        tester.state<ScrollableState>(scrollableFinder.first).position.pixels;

    final browsedOffset = currentScrollOffset();
    expect(browsedOffset, greaterThan(0));

    await tester.enterText(search, 'rain');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await searchStarted.future;
    await tester.pump();
    expect(controller.isLoading, isTrue);
    expect(currentScrollOffset(), closeTo(browsedOffset, 1));
    await tester.pump(const Duration(milliseconds: 32));
    expect(currentScrollOffset(), closeTo(browsedOffset, 1));

    searchResponse.complete(
      http.Response(
        '{"items":[{"id":"search-rain","rj":"RJ009001",'
        '"title":"Search result"}],"total":1,"limit":20,"offset":0}',
        200,
      ),
    );
    await _waitForTestCondition(tester, () => !controller.isLoading);
    await tester.pumpAndSettle();
    expect(controller.results.single.title, 'Search result');
    expect(currentScrollOffset(), 0);

    await tester.tap(find.byKey(const ValueKey('home-search-clear')));
    await tester.pumpAndSettle();
    await tester.tap(search);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);

    bool? feedWasHiddenBeforeRestoreCallback;
    tester.binding.addPostFrameCallback((_) {
      feedWasHiddenBeforeRestoreCallback = tester
          .widget<Offstage>(
            find.byKey(const ValueKey('home-feed-scroll-restoring')),
          )
          .offstage;
    });
    await tester.pump();
    await tester.pump();

    expect(controller.results, hasLength(30));
    expect(
      feedWasHiddenBeforeRestoreCallback,
      isTrue,
      reason:
          'the restored feed must stay hidden until its saved offset is '
          'applied',
    );
    expect(
      tester
          .widget<Offstage>(
            find.byKey(const ValueKey('home-feed-scroll-restoring')),
          )
          .offstage,
      isFalse,
    );
    expect(currentScrollOffset(), closeTo(browsedOffset, 1));

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets(
    'search stays tappable on recommendation pages and source switch returns to all',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: WorkRepository(database: database),
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((_) async => http.Response('{"works":[]}', 200)),
        ),
      )..selectedSource = 'asmr-one';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      for (final page in [
        DiscoverHomePage.popular,
        DiscoverHomePage.personalized,
      ]) {
        await tester.tap(find.byKey(ValueKey('home-tab-${page.name}')));
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('home-search-query'));
        await tester.tap(search);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        tester.testTextInput.hide();
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('home-switch-source')));
        await tester.pumpAndSettle();
        expect(controller.selectedSource, 'eara');
        expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
        expect(find.byKey(const ValueKey('home-tab-warehouse')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('home-switch-source')));
        await tester.pumpAndSettle();
        expect(controller.selectedSource, 'asmr-one');
        expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
      }

      await tester.tap(find.byKey(const ValueKey('home-tab-popular')));
      await tester.pumpAndSettle();
      controller.selectSource('eara');
      await tester.pumpAndSettle();
      expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
      expect(find.byKey(const ValueKey('home-tab-warehouse')), findsNothing);

      controller.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets('Eara exposes only its own horizontally reachable home page', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    final pages = find.byKey(const ValueKey('home-pages'));
    expect(find.byKey(const ValueKey('home-tab-popular')), findsNothing);
    expect(find.byKey(const ValueKey('discover-open-filters')), findsNothing);
    expect(
      (tester.widget<PageView>(pages).childrenDelegate
              as SliverChildListDelegate)
          .children,
      hasLength(1),
    );
    await tester.drag(pages, const Offset(-360, 0));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.warehouse);

    controller.selectSource('asmr-one');
    await tester.pumpAndSettle();
    expect(
      (tester.widget<PageView>(pages).childrenDelegate
              as SliverChildListDelegate)
          .children,
      hasLength(3),
    );
    expect(find.byKey(const ValueKey('discover-open-filters')), findsOneWidget);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('waterfall tail remains above the mini player and navigation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() async => tester.binding.setSurfaceSize(null));
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient(
          (_) async => http.Response(
            '{"items":[{"id":"first","rj":"RJ000001","title":"First"}],'
            '"limit":20,"offset":0,"total":1}',
            200,
          ),
        ),
      ),
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );
    final playback =
        PlaybackController(works: works, audio: _ScreenTestAudioService())
          ..queue = const [
            AudioTrack(
              rj: 'RJ000001',
              sourceKey: 'eara',
              sourceId: 'first',
              trackKey: 'track-1',
              title: 'Playing',
              uri: 'https://media.test/track.mp3',
            ),
          ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                DiscoverScreen(controller: controller, playback: playback),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Material(child: MiniPlayer(controller: playback)),
                ),
              ],
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: 0,
            destinations: [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                label: '主页',
              ),
              NavigationDestination(
                icon: Icon(Icons.bookmark_outline),
                label: '收藏',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller
      ..results = [
        for (var index = 0; index < 30; index++)
          SourceWork(
            sourceKey: 'eara',
            sourceId: '$index',
            rj: 'RJ${index.toString().padLeft(6, '0')}',
            title: 'Waterfall item $index with a title that can wrap naturally',
            tags: const ['tag one', 'tag two', 'tag three'],
          ),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();
    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    await tester.drag(grid, const Offset(0, -6000));
    await tester.pumpAndSettle();

    final lastCard = find.ancestor(
      of: find.text('Waterfall item 29 with a title that can wrap naturally'),
      matching: find.byType(Card),
    );
    final miniPlayerRect = tester.getRect(find.byType(MiniPlayer));
    final navigationRect = tester.getRect(find.byType(NavigationBar));
    var scrollPosition = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    for (
      var attempt = 0;
      attempt < 4 && scrollPosition.position.extentAfter > 0;
      attempt++
    ) {
      await tester.drag(grid, const Offset(0, -1200));
      await tester.pumpAndSettle();
      scrollPosition = tester.state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)).first,
      );
    }

    final lastRect = tester.getRect(lastCard.first);
    expect(scrollPosition.position.extentAfter, lessThanOrEqualTo(12));
    expect(lastRect.bottom, lessThanOrEqualTo(miniPlayerRect.top + 1));
    expect(miniPlayerRect.bottom, lessThanOrEqualTo(navigationRect.top + 1));
    expect(lastRect.bottom, lessThan(navigationRect.top));
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(playback.dispose);
    await tester.runAsync(database.close);
  });

  testWidgets('home tabs switch by tap while keeping scroll offsets', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    SourceWork work(String id, String title) => SourceWork(
      sourceKey: 'eara',
      sourceId: id,
      rj: 'RJ$id',
      title: title,
      tags: const ['ASMR'],
    );
    final search = find.byKey(const ValueKey('home-search-query'));
    final pinnedSearchTop = tester.getTopLeft(search).dy;
    controller
      ..results = [
        for (var index = 0; index < 30; index++)
          work('$index', 'Warehouse item $index with a varying title'),
      ]
      ..popularWorks = [work('hot', 'Hot page item')]
      ..personalizedWorks = [work('personal', 'Personalized page item')]
      ..notifyListeners();
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(search).dy, closeTo(pinnedSearchTop, 1));
    await tester.drag(
      find.byKey(const ValueKey('home-work-grid-warehouse')),
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
    final retainedTitle = find.text('Warehouse item 0 with a varying title');
    expect(retainedTitle, findsOneWidget);
    final tabRectBeforeSwipe = tester.getRect(
      find.byKey(const ValueKey('home-tab-warehouse')),
    );
    final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
    final warehouseScroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    await tester.drag(grid, const Offset(0, 20));
    await tester.pumpAndSettle();
    final offsetBeforeSwitch = warehouseScroll.position.pixels;
    await tester.tap(find.byKey(const ValueKey('home-tab-popular')));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.popular);
    expect(find.text('Hot page item'), findsOneWidget);
    final tabRectAfterSwipe = tester.getRect(
      find.byKey(const ValueKey('home-tab-warehouse')),
    );
    expect(tabRectAfterSwipe.top, greaterThan(0));
    expect(tabRectAfterSwipe.left, closeTo(tabRectBeforeSwipe.left, 1));

    await tester.tap(find.byKey(const ValueKey('home-tab-personalized')));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.personalized);
    expect(find.text('Personalized page item'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home-tab-warehouse')));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
    final returnedScroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    expect(returnedScroll.position.pixels, closeTo(offsetBeforeSwitch, 1));
    final pages = find.byKey(const ValueKey('home-pages'));
    final pageWidth = tester.getSize(pages).width;
    await tester.drag(pages, Offset(-pageWidth * 0.75, 0));
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.popular);

    await controller.selectHomePage(DiscoverHomePage.personalized);
    await tester.pumpAndSettle();
    expect(controller.selectedHomePage, DiscoverHomePage.personalized);
    expect(
      tester.widget<PageView>(pages).controller!.page,
      closeTo(DiscoverHomePage.personalized.index, 0.01),
    );
    expect(
      find.byKey(const ValueKey('home-source-accent-asmr-one')),
      findsOneWidget,
    );
    final sourceAccent = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('home-source-accent-asmr-one')),
    );
    final sourceAccentStyle = sourceAccent.decoration as BoxDecoration;
    final sourceButtonRect = tester.getRect(
      find.byKey(const ValueKey('home-switch-source')),
    );
    final sourceAccentRect = tester.getRect(
      find.byKey(const ValueKey('home-source-accent-asmr-one')),
    );
    expect(sourceAccentRect.center.dx, closeTo(sourceButtonRect.center.dx, 1));
    expect(sourceAccentRect.center.dy, closeTo(sourceButtonRect.center.dy, 1));
    expect(sourceAccentStyle.color!.a, lessThan(1));
    expect(sourceAccentStyle.boxShadow, isNotEmpty);
    expect(sourceAccentStyle.boxShadow!.single.blurRadius, greaterThan(0));

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('translation filter shows only translated ASMR.ONE works', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final requests = <http.Request>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            '{"works":['
            '{"id":17,"original_workno":"RJ001234","title":"Original",'
            '"translation_info":{"is_original":true}},'
            '{"id":18,"original_workno":"RJ001234","title":"Translated",'
            '"translation_info":{"is_original":false,"lang":"zh"}}'
            '],"pagination":{"currentPage":1,"pageSize":20,"totalCount":2}}',
            200,
          );
        }),
      ),
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _waitForTestCondition(tester, () => !controller.isLoading);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(controller.results.map((work) => work.title), [
      'Original',
      'Translated',
    ]);

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('discover-translation-filter')));
    await tester.pump();
    expect(controller.filters.translationOnly, isTrue);
    expect(controller.results.map((work) => work.title), [
      'Original',
      'Translated',
    ]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('排序与筛选'), findsNothing);
    await _waitForTestCondition(tester, () => !controller.isLoading);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(controller.results.map((work) => work.title), ['Translated']);
    expect(
      requests.every(
        (request) =>
            request.url.queryParameters['includeTranslationWorks'] == 'true',
      ),
      isTrue,
    );

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets(
    'related RJ tap fills home search and starts the normal search request',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final requests = <http.Request>[];
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: WorkRepository(database: database),
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/search/RJ01683353') {
              return http.Response(
                '{"works":[{"id":1683353,"source_id":"RJ01683353",'
                '"title":"Traditional Chinese edition"}],'
                '"pagination":{"currentPage":1,"pageSize":20,"totalCount":1}}',
                200,
              );
            }
            return http.Response(
              '{"works":[],"pagination":'
              '{"currentPage":1,"pageSize":20,"totalCount":0}}',
              200,
            );
          }),
        ),
      )..selectedSource = 'asmr-one';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      controller
        ..results = [
          for (var index = 0; index < 28; index++)
            SourceWork(
              sourceKey: 'eara',
              sourceId: 'feed-$index',
              rj: 'RJ${index.toString().padLeft(6, '0')}',
              title: 'Scrollable work $index with a reasonably long title',
            ),
          const SourceWork(
            sourceKey: 'asmr-one',
            sourceId: '1683351',
            rj: 'RJ01683351',
            title: '简体中文作品',
            metadataJson:
                '{"translation_info":{"is_original":false,"lang":"CHI_HANS"},'
                '"language_editions":['
                '{"lang":"CHI_HANS","label":"简体中文","workno":"RJ01683350"},'
                '{"lang":"CHI_HANT","label":"繁体中文","workno":"RJ01683352"}],'
                '"other_language_editions_in_db":['
                '{"id":1671143,"lang":"日本語","source_id":"RJ01671143"},'
                '{"id":1683353,"lang":"繁体中文",'
                '"source_id":"RJ01683353"}]}',
          ),
        ]
        ..notifyListeners();
      await tester.pumpAndSettle();

      final grid = find.byKey(const ValueKey('home-work-grid-warehouse'));
      final scrollable = find.descendant(
        of: grid,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('简体中文作品'),
        320,
        scrollable: scrollable.first,
      );
      final link = find.byKey(
        const ValueKey('work-card-edition-search-RJ01683353'),
      );
      final languageExpander = find.byKey(const ValueKey('language-expander'));
      for (var attempt = 0; attempt < 4; attempt++) {
        final rect = tester.getRect(languageExpander);
        if (rect.top >= 0 && rect.bottom <= 600) break;
        await tester.drag(scrollable.first, const Offset(0, -260));
        await tester.pumpAndSettle();
      }
      await tester.tap(languageExpander);
      await tester.pumpAndSettle();
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();

      await tester.tap(link);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(
        requests
            .where((request) => request.url.path == '/api/search/RJ01683353')
            .length,
        1,
      );
      final searchField = tester.widget<TextField>(
        find.byKey(const ValueKey('home-search-query')),
      );
      expect(searchField.controller?.text, 'RJ01683353');
      expect(controller.query, 'RJ01683353');
      if (controller.isLoading) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 750)),
        );
        await tester.pumpAndSettle();
      }
      expect(
        controller.results
            .firstWhere((work) => work.title == 'Traditional Chinese edition')
            .rj,
        'RJ01683353',
      );
      expect(
        find.byKey(const ValueKey('related-rj-search-sheet')),
        findsNothing,
      );

      controller.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets('source switch long press offers both sources', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('home-switch-source')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('source-choice-eara')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('source-choice-asmr-one')),
      findsOneWidget,
    );
    expect(find.text('Eara作品目录'), findsNothing);
    expect(
      find.byKey(const ValueKey('discover-open-card-settings')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('source-choice-asmr-one')));
    await tester.pumpAndSettle();
    expect(controller.selectedSource, 'asmr-one');
    expect(find.text('ASMR.ONE 作品流'), findsNothing);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('content language filters feed and both home shelves', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(settings.load);
    await tester.runAsync(() => settings.setContentLanguage('ja'));
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: WorkRepository(database: database),
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async => http.Response('{"works":[]}', 200)),
      ),
      settings: settings,
    )..selectedSource = 'asmr-one';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverScreen(controller: controller, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();

    SourceWork work(String id, String language) => SourceWork(
      sourceKey: 'asmr-one',
      sourceId: id,
      rj: 'RJ000001',
      title: '$language work $id',
      metadataJson: language == 'ja'
          ? '{"translation_info":{"is_original":true}}'
          : '{"translation_info":'
                '{"is_original":false,"lang":"$language"}}',
    );

    controller
      ..results = [work('feed-ja', 'ja'), work('feed-en', 'en')]
      ..popularWorks = [work('popular-ja', 'ja'), work('popular-en', 'en')]
      ..personalizedWorks = [
        work('personal-ja', 'ja'),
        work('personal-en', 'en'),
      ]
      ..notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('ja work feed-ja'), findsOneWidget);
    expect(find.text('en work feed-en'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home-tab-popular')));
    await tester.pumpAndSettle();
    expect(find.text('ja work popular-ja'), findsOneWidget);
    expect(find.text('en work popular-en'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home-tab-personalized')));
    await tester.pumpAndSettle();
    expect(find.text('ja work personal-ja'), findsOneWidget);
    expect(find.text('en work personal-en'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home-tab-warehouse')));
    await tester.pumpAndSettle();
    controller
      ..results = [work('feed-en-only', 'en')]
      ..notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('作品均被全局筛选条件隐藏'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(find.byKey(const ValueKey('home-empty-feed-loading')), findsNothing);
    expect(
      find.byKey(const ValueKey('home-work-grid-warehouse')),
      findsOneWidget,
    );
    expect(find.text('ja work popular-ja'), findsNothing);
    expect(find.text('ja work personal-ja'), findsNothing);
    expect(find.text('en work feed-en-only'), findsNothing);

    controller.dispose();
    settings.dispose();
    await tester.runAsync(database.close);
  });
}

Future<(DiscoverController, List<int>)> _pumpPagedAsmrFeed(
  WidgetTester tester, {
  required List<int> worksPerPage,
  AppSettingsController? settings,
}) async {
  final database = (await tester.runAsync(
    () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
  ))!;
  final requestedPages = <int>[];
  final controller = DiscoverController(
    source: EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((_) async => http.Response('{"items":[]}', 200)),
    ),
    works: WorkRepository(database: database),
    asmrOneSource: AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        final page = int.parse(request.url.queryParameters['page']!);
        requestedPages.add(page);
        final firstId = (page - 1) * 20 + 1;
        return http.Response(
          jsonEncode({
            'works': [
              for (
                var index = firstId;
                index < firstId + worksPerPage[page - 1];
                index++
              )
                {
                  'id': index,
                  'source_id': 'RJ${index.toString().padLeft(6, '0')}',
                  'title': 'Paged work $index',
                },
            ],
            'pagination': {
              'currentPage': page,
              'pageSize': 20,
              'totalCount': worksPerPage.length * 20,
            },
          }),
          200,
        );
      }),
    ),
    settings: settings,
  )..selectedSource = 'asmr-one';
  addTearDown(() async {
    await tester.runAsync(controller.waitForPendingCardHydrations);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.runAsync(database.close);
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DiscoverScreen(controller: controller, settings: settings),
      ),
    ),
  );
  return (controller, requestedPages);
}

Future<void> _waitForTestCondition(
  WidgetTester tester,
  bool Function() condition,
) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for test state');
}

class _DelayedTrackDiscoverController extends DiscoverController {
  _DelayedTrackDiscoverController({
    required super.source,
    required super.works,
    required this.tracksResult,
    super.asmrOneSource,
  });

  final Future<SourceWork> tracksResult;

  @override
  Future<SourceWork> openWork(SourceWork result) => tracksResult;
}

class _ScreenTestAudioService implements AudioPlaybackService {
  final _durations = StreamController<Duration?>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _bufferedPositions = StreamController<Duration>.broadcast();
  final _completions = StreamController<void>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _loading = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _indices = StreamController<int?>.broadcast();

  @override
  Stream<Duration?> get durationStream => _durations.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufferedPositions.stream;
  @override
  Stream<void> get completionStream => _completions.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get loadingStream => _loading.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  Stream<int?> get currentIndexStream => _indices.stream;

  @override
  Future<void> loadQueue(
    List<AudioQueueItem> items, {
    required int initialIndex,
  }) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> seekToIndex(int index) async {}
  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {}
  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {}

  @override
  Future<void> dispose() async {
    await Future.wait([
      _durations.close(),
      _positions.close(),
      _bufferedPositions.close(),
      _completions.close(),
      _playing.close(),
      _loading.close(),
      _errors.close(),
      _indices.close(),
    ]);
  }
}
