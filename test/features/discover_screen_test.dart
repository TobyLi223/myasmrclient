import 'dart:async';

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

void main() {
  setUpAll(sqfliteFfiInit);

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

  testWidgets('home removes the search progress line and opens feed filters', (
    tester,
  ) async {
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

    expect(find.text('排序与筛选'), findsOneWidget);
    expect(find.text('升序'), findsOneWidget);
    expect(find.text('有字幕作品'), findsOneWidget);
    expect(find.text('只看翻译版'), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-sort-sales')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('discover-direction-ascending')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('排序与筛选'), findsNothing);
    expect(requests, hasLength(requestCountBeforeOpen));

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    final salesSort = find.byKey(const ValueKey('discover-sort-sales'));
    await tester.ensureVisible(salesSort);
    await tester.tap(salesSort);
    await tester.pump();
    final ascendingSort = find.byKey(
      const ValueKey('discover-direction-ascending'),
    );
    await tester.ensureVisible(ascendingSort);
    await tester.tap(ascendingSort);
    await tester.pump();
    expect(tester.widget<ChoiceChip>(salesSort).selected, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('discover-translation-filter')),
          )
          .value,
      isFalse,
    );
    expect(controller.filters.sort, CatalogSortOption.collectionDate);
    expect(controller.filters.direction, SortDirection.descending);
    expect(find.text('应用'), findsNothing);
    expect(find.text('取消'), findsNothing);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('排序与筛选'), findsNothing);
    expect(controller.filters.sort, CatalogSortOption.sales);
    expect(controller.filters.direction, SortDirection.ascending);
    expect(requests.length, greaterThan(1));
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
    expect(find.byKey(const ValueKey('discover-sort-option')), findsNothing);
    expect(
      find.byKey(const ValueKey('discover-subtitle-filter')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('discover-translation-filter')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('discover-subtitle-filter')));
    await tester.pump();
    expect(controller.filters.hasSubtitle, isFalse);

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
    expect(tester.takeException(), isNull);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('clearing search text does not reload the selected page', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final requests = <http.Request>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          requests.add(request);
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
    final search = find.byKey(const ValueKey('home-search-query'));
    await tester.enterText(search, 'rain');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final requestCountAfterSearch = requests.length;
    expect(requestCountAfterSearch, 2);

    await tester.tap(find.byKey(const ValueKey('home-search-clear')));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(controller.query, 'rain');
    expect(requests, hasLength(requestCountAfterSearch));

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
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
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
    expect(controller.filters.translationOnly, isFalse);
    expect(controller.results.map((work) => work.title), [
      'Original',
      'Translated',
    ]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('排序与筛选'), findsNothing);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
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
      rj: 'RJ$id',
      title: '$language work $id',
      metadataJson: '{"languages":[{"lang":"$language"}]}',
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
