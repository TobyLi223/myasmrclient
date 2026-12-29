import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/japanese_asmr_archive_query.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/discover/discover_screen.dart';
import 'package:asmr_client/features/discover/japanese_asmr_catalog.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'player/playback_controller_test.dart' show FakeAudioPlaybackService;

const _fixtureReferer = {'Referer': 'https://japaneseasmr.com/'};

class _FixtureNavigatorObserver extends NavigatorObserver {
  final pushedRouteNames = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRouteNames.add(route.settings.name);
    super.didPush(route, previousRoute);
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('Japanese ASMR tag chips open the matching tag archive', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      final detailResponse = _testDetailResponse(request.url);
      if (detailResponse != null) return detailResponse;
      final html = switch (request.url.path) {
        '/' when request.url.query.isEmpty =>
          '<main><ul class="site-archive-posts">'
              '<li class="site-archive-post tag-whispering">'
              '<h2 class="entry-title"><a href="/101/">Whispering work</a></h2>'
              '</li></ul></main>',
        '/' =>
          '<main><ul class="site-archive-posts">'
              '<li class="site-archive-post">'
              '<h2 class="entry-title"><a href="/102/">Filtered work</a></h2>'
              '</li></ul></main>',
        '/tag/whispering/' =>
          '<main><ul class="site-archive-posts">'
              '<li class="site-archive-post">'
              '<h2 class="entry-title"><a href="/102/">Filtered work</a></h2>'
              '</li></ul></main>',
        '/tags/' =>
          '<main><div class="site-column-content"><div class="entry-content">'
              '<div class="tag-groups-cloud">'
              '<span class="tag-groups-tag"><a href="/tag/whispering/">'
              '<span class="tag-groups-label">'
              'Whispering 【ささやき】</span></a></span>'
              '</div></div></div></main>',
        _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
      };
      return http.Response(
        html,
        200,
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => fail('Unexpected Eara request')),
      ),
      works: works,
      japaneseAsmr: _NavigationCatalog(
        repository: JapaneseAsmrRepository(client: client),
        cache: _ArchiveNavigationCache(database: database),
        works: works,
      ),
    )..selectedSource = japaneseAsmrSourceKey;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      client.close();
      await tester.runAsync(database.close);
    });

    await tester.runAsync(controller.loadFeed);
    await tester.runAsync(
      () => controller.japaneseAsmr!.prepareCardTags(allowNetwork: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _pumpUntil(tester, () => find.text('ささやき').tryEvaluate());

    await tester.tap(find.text('ささやき'));
    await _pumpUntil(tester, () => requestedUris.length >= 3);
    await _pumpUntil(tester, () => find.text('Filtered work').tryEvaluate());

    expect(controller.results.any((work) => work.sourceId == '102'), isTrue);
    expect(
      requestedUris
          .where(
            (uri) =>
                uri.path == '/' ||
                uri.path == '/tags/' ||
                uri.path == '/tag/whispering/',
          )
          .toList(),
      [
        Uri.parse('https://japaneseasmr.com/'),
        Uri.parse('https://japaneseasmr.com/tags/'),
        Uri.parse('https://japaneseasmr.com/tag/whispering/'),
      ],
    );
    expect(
      find.text('Filtered work'),
      findsOneWidget,
      reason: 'card titles=${controller.results.map((work) => work.title)}',
    );
    final search = find.byKey(const ValueKey('home-search-query'));
    expect(
      tester.widget<TextField>(search).controller!.text,
      'Whispering 【ささやき】',
    );
    final filterButton = find.byKey(const ValueKey('discover-open-filters'));
    final filterSemantics = find
        .ancestor(of: filterButton, matching: find.byType(Semantics))
        .first;
    expect(tester.getSemantics(filterSemantics).label, contains('已启用筛选'));

    await tester.tap(find.byKey(const ValueKey('home-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Filtered work'), findsOneWidget);
    expect(controller.japaneseArchiveQuery.tagSlug, 'whispering');
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(
      requestedUris.where((uri) => uri.path == '/tag/whispering/'),
      hasLength(1),
    );

    await tester.tap(search);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.text('Whispering work').tryEvaluate());
    expect(controller.japaneseArchiveQuery.tagSlug, isNull);
    semantics.dispose();
  });

  testWidgets(
    'Japanese tag suggestions match mapped Chinese names and combine tags',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final works = WorkRepository(database: database);
      await tester.runAsync(
        () => works.upsertCatalogTermCatalog(
          sourceKey: 'asmr-one',
          termsByKind: {
            CatalogTermKind.circle: const [],
            CatalogTermKind.voiceActor: const [],
            CatalogTermKind.tag: [
              CatalogTermRecord(
                sourceKey: 'asmr-one',
                kind: CatalogTermKind.tag,
                sourceTermId: 'whispering',
                names: const [
                  CatalogTermName(locale: 'ja', value: 'ささやき'),
                  CatalogTermName(locale: 'zh-Hans', value: '耳语'),
                ],
              ),
              CatalogTermRecord(
                sourceKey: 'asmr-one',
                kind: CatalogTermKind.tag,
                sourceTermId: 'healing',
                names: const [
                  CatalogTermName(locale: 'ja', value: '癒し'),
                  CatalogTermName(locale: 'zh-Hans', value: '治愈'),
                ],
              ),
            ],
          },
        ),
      );
      final cache = JapaneseAsmrCache(database: database);
      await tester.runAsync(
        () => cache.writeTagDirectory(const [
          JapaneseAsmrTag(slug: 'whispering', label: 'Whispering 【ささやき】'),
          JapaneseAsmrTag(slug: 'healing', label: 'Healing 【癒し】'),
        ]),
      );
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        final title = switch (request.url.path) {
          '/' => 'Home result',
          '/tag/whispering/' => 'Whispering result',
          '/tag/whispering+healing/' => 'Combined tag result',
          _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
        };
        final postId = switch (title) {
          'Home result' => '101',
          'Whispering result' => '102',
          _ => '103',
        };
        return http.Response(
          '<main><ul class="site-archive-posts">'
          '<li class="site-archive-post"><h2 class="entry-title">'
          '<a href="/$postId/">$title</a></h2></li></ul></main>',
          200,
          headers: const {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.https('eara.test'),
          client: MockClient((_) async => fail('Unexpected Eara request')),
        ),
        works: works,
        japaneseAsmr: JapaneseAsmrCatalog(
          repository: JapaneseAsmrRepository(client: client),
          cache: cache,
          works: works,
        ),
      )..selectedSource = japaneseAsmrSourceKey;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        client.close();
        await tester.runAsync(database.close);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await _pumpUntil(tester, () => find.text('Home result').tryEvaluate());

      final search = find.byKey(const ValueKey('home-search-query'));
      await tester.tap(search);
      await tester.enterText(search, '耳语');
      final firstSuggestion = find.byKey(
        const ValueKey('search-suggestion-japanese-tag-whispering'),
      );
      await _pumpUntil(tester, () => firstSuggestion.tryEvaluate());
      await tester.tap(firstSuggestion);
      await _pumpUntil(
        tester,
        () => find.text('Whispering result').tryEvaluate(),
      );
      expect(
        tester.widget<TextField>(search).controller!.text,
        'Whispering 【ささやき】',
      );

      await tester.enterText(search, 'Whispering 【ささやき】 + 治愈');
      final secondSuggestion = find.byKey(
        const ValueKey('search-suggestion-japanese-tag-healing'),
      );
      await _pumpUntil(tester, () => secondSuggestion.tryEvaluate());
      await tester.tap(secondSuggestion);
      await _pumpUntil(
        tester,
        () => find.text('Combined tag result').tryEvaluate(),
      );

      expect(
        tester.widget<TextField>(search).controller!.text,
        'Whispering 【ささやき】 + Healing 【癒し】',
      );
      expect(
        requests,
        contains(Uri.parse('https://japaneseasmr.com/tag/whispering+healing/')),
      );
    },
  );

  testWidgets('changing Japanese tag archives resets the feed to the top', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final requestedUris = <Uri>[];
    String archive(int firstId, int count, {required bool includeTag}) =>
        '''
<main><ul class="site-archive-posts">
${List.generate(count, (index) {
          final id = firstId + index;
          return '<li class="site-archive-post ${includeTag ? 'tag-whispering' : ''}">'
              '<h2 class="entry-title"><a href="/$id/">'
              '${includeTag ? 'Initial work' : 'Filtered work'} $id'
              '</a></h2></li>';
        }).join()}
</ul></main>
''';
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      final detailResponse = _testDetailResponse(request.url);
      if (detailResponse != null) return detailResponse;
      final html = switch (request.url.path) {
        '/' => archive(101, 40, includeTag: true),
        '/tag/whispering/' => archive(201, 40, includeTag: false),
        '/tags/' =>
          '<main><div class="site-column-content"><div class="entry-content">'
              '<div class="tag-groups-cloud">'
              '<span class="tag-groups-tag"><a href="/tag/whispering/">'
              '<span class="tag-groups-label">Whispering 【ささやき】</span>'
              '</a></span></div></div></div></main>',
        _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
      };
      return http.Response(
        html,
        200,
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => fail('Unexpected Eara request')),
      ),
      works: works,
      japaneseAsmr: _NavigationCatalog(
        repository: JapaneseAsmrRepository(client: client),
        cache: _ArchiveNavigationCache(database: database),
        works: works,
      ),
    )..selectedSource = japaneseAsmrSourceKey;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      client.close();
      await tester.runAsync(database.close);
    });

    await tester.runAsync(controller.loadFeed);
    await tester.runAsync(
      () => controller.japaneseAsmr!.prepareCardTags(allowNetwork: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _pumpUntil(tester, () => find.text('Initial work 101').tryEvaluate());
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey('home-scroll-warehouse')),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 5; i++) {
      await tester.drag(scrollable, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    final scrollPosition = tester.state<ScrollableState>(scrollable.first);
    final browsedOffset = scrollPosition.position.pixels;
    expect(browsedOffset, greaterThan(0));
    final tag = find.text('ささやき').hitTestable().last;
    await tester.tap(tag);
    await _pumpUntil(
      tester,
      () => find.text('Filtered work 201').hitTestable().tryEvaluate(),
    );

    expect(
      requestedUris,
      contains(Uri.parse('https://japaneseasmr.com/tag/whispering/')),
    );
    expect(find.text('Filtered work 201').hitTestable(), findsOneWidget);
    expect(scrollPosition.position.pixels, closeTo(0, 1));

    await tester.tap(find.byKey(const ValueKey('home-search-clear')));
    await tester.pumpAndSettle();
    expect(controller.japaneseArchiveQuery.tagSlug, 'whispering');
    expect(scrollPosition.position.pixels, closeTo(0, 1));

    final search = find.byKey(const ValueKey('home-search-query'));
    await tester.tap(search);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(
      tester,
      () =>
          controller.japaneseArchiveQuery.tagSlug == null &&
          !controller.isLoading,
    );
    await tester.pumpAndSettle();
    expect(scrollPosition.position.pixels, closeTo(browsedOffset, 1));
  });

  testWidgets('applying a Japanese ASMR filter clears the search field', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      final detailResponse = _testDetailResponse(request.url);
      if (detailResponse != null) return detailResponse;
      final (postId, title) = switch ((
        request.url.path,
        request.url.queryParameters,
      )) {
        ('/', final query) when query.isEmpty => ('101', 'Initial work'),
        ('/', {'s': 'voice'}) => ('102', 'Search result'),
        ('/category/rating/r-15/', final query) when query.isEmpty => (
          '103',
          'Rating result',
        ),
        ('/tags/', _) => ('', ''),
        _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
      };
      final content = postId.isEmpty
          ? '<main><div class="site-column-content"><div class="entry-content">'
                '<div class="tag-groups-cloud"></div></div></div></main>'
          : '<main><ul class="site-archive-posts">'
                '<li class="site-archive-post"><h2 class="entry-title">'
                '<a href="/$postId/">$title</a></h2></li></ul></main>';
      return http.Response(
        content,
        200,
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => fail('Unexpected Eara request')),
      ),
      works: works,
      japaneseAsmr: _NavigationCatalog(
        repository: JapaneseAsmrRepository(client: client),
        cache: _ArchiveNavigationCache(database: database),
        works: works,
      ),
    )..selectedSource = japaneseAsmrSourceKey;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      client.close();
      await tester.runAsync(database.close);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    await _pumpUntil(tester, () => find.text('Initial work').tryEvaluate());
    final search = find.byKey(const ValueKey('home-search-query'));
    await tester.tap(search);
    await tester.enterText(search, 'voice');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.text('Search result').tryEvaluate());
    expect(tester.widget<TextField>(search).controller!.text, 'voice');

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    final panel = find.byKey(
      const ValueKey('japanese-asmr-filter-panel-surface'),
    );
    await tester.tap(find.descendant(of: panel, matching: find.text('R-15')));
    await _pumpUntil(tester, () => find.text('Rating result').tryEvaluate());

    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(controller.query, isEmpty);
    expect(
      requestedUris,
      contains(Uri.parse('https://japaneseasmr.com/category/rating/r-15/')),
    );
  });

  testWidgets('Japanese ASMR home uses its own tabs and rating archive', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final cache = _ArchiveNavigationCache(database: database);
    final requestedUris = <Uri>[];
    await tester.runAsync(
      () => cache.writeTagDirectory(const [
        JapaneseAsmrTag(slug: 'binaural', label: 'Binaural'),
      ]),
    );
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      final detailResponse = _testDetailResponse(request.url);
      if (detailResponse != null) return detailResponse;
      final (postId, title) = switch ((
        request.url.path,
        request.url.queryParameters,
      )) {
        ('/', final query) when query.isEmpty => ('101', 'JA latest fixture'),
        ('/', {'orderby': 'post_views', 'order': 'desc', 'date': 'month'}) => (
          '108',
          'JA popular month fixture',
        ),
        ('/', {'orderby': 'post_views', 'order': 'desc'}) => (
          '102',
          'JA popular fixture',
        ),
        ('/category/rating/extreme/', final query) when query.isEmpty => (
          '103',
          'JA R-18G fixture',
        ),
        (
          '/category/rating/extreme/',
          {'orderby': 'post_views', 'order': 'desc', 'date': 'month'},
        ) =>
          ('106', 'JA R-18G popular fixture'),
        (
          '/category/rating/r-15/',
          {'orderby': 'post_views', 'order': 'desc', 'date': 'month'},
        ) =>
          ('107', 'JA R-15 popular fixture'),
        (
          '/category/hidden/',
          {'orderby': 'post_views', 'order': 'desc', 'date': 'month'},
        ) =>
          ('104', 'JA hidden fixture'),
        (
          '/category/futanari/',
          {'orderby': 'post_views', 'order': 'desc', 'date': 'month'},
        ) =>
          ('105', 'JA futanari fixture'),
        _ => fail('Unexpected Japanese ASMR request: ${request.url}'),
      };
      return http.Response(
        '<main><ul class="site-archive-posts">'
        '<li class="site-archive-post"><h2 class="entry-title">'
        '<a href="/$postId/">$title</a></h2></li></ul></main>',
        200,
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final controller =
        DiscoverController(
            source: EaraRepository(
              backendBaseUri: Uri.https('eara.test'),
              client: MockClient((_) async => fail('Unexpected Eara request')),
            ),
            works: works,
            japaneseAsmr: _NavigationCatalog(
              repository: JapaneseAsmrRepository(client: client),
              cache: cache,
              works: works,
            ),
          )
          ..selectedSource = japaneseAsmrSourceKey
          ..popularWorks = const [
            SourceWork(
              sourceKey: 'asmr-one',
              sourceId: '201',
              rj: 'RJ000201',
              title: 'ASMR.ONE popular fixture',
            ),
          ];
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      client.close();
      await tester.runAsync(database.close);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoverScreen(controller: controller)),
      ),
    );
    final latestTab = find.byKey(const ValueKey('home-tab-warehouse'));
    final popularTab = find.byKey(const ValueKey('home-tab-popular'));
    final latestCard = find.text('JA latest fixture').hitTestable();
    await _pumpUntil(tester, latestCard.tryEvaluate);
    expect(
      find.descendant(of: latestTab, matching: find.text('最新')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: popularTab, matching: find.text('热门')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-tab-personalized')), findsNothing);

    await tester.tap(popularTab);
    final popularGrid = find.byKey(const ValueKey('home-work-grid-popular'));
    final popularCard = find
        .descendant(of: popularGrid, matching: find.text('JA popular fixture'))
        .hitTestable();
    await _pumpUntil(tester, popularCard.tryEvaluate);
    expect(find.text('ASMR.ONE popular fixture'), findsNothing);

    await tester.tap(latestTab);
    await _pumpUntil(tester, latestCard.tryEvaluate);
    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    final panel = find.byKey(
      const ValueKey('japanese-asmr-filter-panel-surface'),
    );
    Finder option(String label) =>
        find.descendant(of: panel, matching: find.text(label));
    for (final label in [
      'Rating',
      '全部分级',
      'SFW / 全年龄',
      'R-15',
      'NSFW / R18',
      'Yuri / Girls love / 百合',
      'Otoko no ko / 男の娘',
      'Futanari / フタナリ',
      'R-18G / グロ',
      '(/ω＼)',
      'Sort posts by',
      '标题升序',
    ]) {
      expect(option(label), findsOneWidget);
    }
    expect(option('Category'), findsNothing);
    expect(option('Otome / 女性向け'), findsNothing);
    expect(option('Boys’ Love / ボーイズラブ'), findsNothing);

    await tester.tap(option('R-18G / グロ'));
    final ratedCard = find.text('JA R-18G fixture').hitTestable();
    await _pumpUntil(tester, ratedCard.tryEvaluate);
    expect(panel, findsNothing);

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    final popularMonth = find.text('热门 · 本月');
    await tester.ensureVisible(popularMonth);
    await tester.tap(popularMonth);
    await _pumpUntil(
      tester,
      () => requestedUris.any((uri) => uri.queryParameters['date'] == 'month'),
    );
    expect(
      requestedUris,
      contains(
        Uri.parse(
          'https://japaneseasmr.com/category/rating/extreme/'
          '?orderby=post_views&order=desc&date=month',
        ),
      ),
    );
    final popularRatedCard = find
        .text('JA R-18G popular fixture')
        .hitTestable();
    await _pumpUntil(tester, popularRatedCard.tryEvaluate);
    expect(
      controller.japaneseArchiveQuery.category,
      JapaneseAsmrCategoryFilter.extreme,
    );
    expect(
      controller.japaneseArchiveQuery.sort,
      JapaneseAsmrSortMode.popularMonth,
    );

    controller.results = const [
      SourceWork(
        sourceKey: japaneseAsmrSourceKey,
        sourceId: 'r15-card',
        rj: 'RJ000015',
        title: 'R-15 rating chip',
        metadataJson: '{"ageRating":"NSFW (R-15)"}',
      ),
    ];
    controller.notifyListeners();
    final r15Chip = find.text('NSFW (R-15)').hitTestable();
    await _pumpUntil(tester, r15Chip.tryEvaluate);
    await tester.tap(r15Chip);
    await _pumpUntil(
      tester,
      () => requestedUris.any((uri) => uri.path == '/category/rating/r-15/'),
    );
    expect(
      requestedUris,
      contains(
        Uri.parse(
          'https://japaneseasmr.com/category/rating/r-15/'
          '?orderby=post_views&order=desc&date=month',
        ),
      ),
    );
    expect(
      controller.japaneseArchiveQuery.category,
      JapaneseAsmrCategoryFilter.r15,
    );
    expect(
      controller.japaneseArchiveQuery.sort,
      JapaneseAsmrSortMode.popularMonth,
    );
    await _pumpUntil(
      tester,
      () => find.text('JA R-15 popular fixture').hitTestable().tryEvaluate(),
    );

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    await tester.tap(option('全部分级'));
    await _pumpUntil(
      tester,
      () => requestedUris.contains(
        Uri.parse(
          'https://japaneseasmr.com/'
          '?orderby=post_views&order=desc&date=month',
        ),
      ),
    );
    expect(
      controller.japaneseArchiveQuery.category,
      JapaneseAsmrCategoryFilter.all,
    );
    expect(
      controller.japaneseArchiveQuery.sort,
      JapaneseAsmrSortMode.popularMonth,
    );
    await _pumpUntil(tester, () => !controller.isLoading);

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    await tester.tap(option('(/ω＼)'));
    final hiddenCard = find.text('JA hidden fixture').hitTestable();
    await _pumpUntil(tester, hiddenCard.tryEvaluate);
    expect(panel, findsNothing);

    await tester.tap(find.byKey(const ValueKey('discover-open-filters')));
    await tester.pumpAndSettle();
    await tester.tap(option('Futanari / フタナリ'));
    final futanariCard = find.text('JA futanari fixture').hitTestable();
    await _pumpUntil(tester, futanariCard.tryEvaluate);
    expect(panel, findsNothing);
  });

  testWidgets(
    'challenge banner reports unfinished automatic verification and offers retry',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final works = WorkRepository(database: database);
      final repository = _NavigationRepository([], challengePage: true);
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.https('eara.test'),
          client: MockClient((_) async => fail('Unexpected Eara request')),
        ),
        works: works,
        japaneseAsmr: JapaneseAsmrCatalog(
          repository: repository,
          cache: _NavigationCache(
            database: database,
            page: const JapaneseAsmrPage(
              items: [
                JapaneseAsmrEntry(postId: '153271', title: 'Cached work'),
              ],
            ),
          ),
          works: works,
        ),
      )..selectedSource = 'japanese-asmr';

      addTearDown(() async {
        controller.dispose();
        await tester.runAsync(database.close);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverScreen(controller: controller)),
        ),
      );
      await _pumpUntil(tester, () => !controller.isLoading);
      await controller.retryAction!();
      await tester.pumpAndSettle();

      expect(find.textContaining('自动验证未完成'), findsOneWidget);
      expect(find.text('打开原站'), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    },
  );

  testWidgets(
    'a cached no-RJ card opens detail and keeps description translation available',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final works = WorkRepository(database: database);
      final cache = _NavigationCache(
        database: database,
        page: const JapaneseAsmrPage(
          items: [JapaneseAsmrEntry(postId: '153271', title: '静かな夜の紹介')],
        ),
      );
      final translationProvider = _RecordingTranslationProvider();
      final requestedPaths = <String>[];
      final repository = _NavigationRepository(requestedPaths);
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.https('eara.test'),
          client: MockClient((_) async => fail('Unexpected Eara request')),
        ),
        works: works,
        japaneseAsmr: _NavigationCatalog(
          repository: repository,
          cache: cache,
          works: works,
        ),
      )..selectedSource = 'japanese-asmr';

      await controller.loadFeed();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        await tester.runAsync(database.close);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: TranslationServiceScope(
            service: TranslationService(
              settingsReader: () => const AppSettings(),
              credentials: TranslationCredentialStore(),
              providerFactory: (_) async => translationProvider,
            ),
            child: Scaffold(body: DiscoverScreen(controller: controller)),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => controller.results.isNotEmpty,
        reason:
            'paths=$requestedPaths error=${controller.error} '
            'notice=${controller.japaneseNotice}',
      );
      await tester.pump();

      expect(controller.results.single.sourceId, '153271');
      final card = find.byKey(
        const ValueKey('home-feed-work-japanese-asmr-153271'),
      );
      expect(card, findsOneWidget);
      expect(requestedPaths, isEmpty);
      expect(
        controller.japaneseEntryFor(controller.results.single)?.postId,
        '153271',
      );
      await tester.ensureVisible(card);
      await tester.pump();
      await tester.tap(card);
      await tester.pump(const Duration(milliseconds: 250));
      await _pumpUntil(tester, () => requestedPaths.length == 1);

      expect(requestedPaths, ['/153271/']);
      await _pumpUntil(
        tester,
        () => find.text('夜の静かな紹介文です。').evaluate().isNotEmpty,
        reason:
            'detailError=${find.text('详情加载失败').evaluate().isNotEmpty} '
            'challenge=${find.textContaining('人机验证').evaluate().isNotEmpty}',
      );
      expect(find.text('RJ'), findsNothing);
      final translateButton = find.byTooltip('翻译简介');
      await _pumpUntil(
        tester,
        () => translateButton.hitTestable().tryEvaluate(),
      );
      await tester.tap(translateButton);
      await _pumpUntil(
        tester,
        () => find.text('翻译后的日文简介').evaluate().isNotEmpty,
      );

      expect(translationProvider.requests, [('夜の静かな紹介文です。', 'ja')]);
      expect(find.text('翻译后的日文简介'), findsOneWidget);
    },
  );

  testWidgets(
    'a new player chapter seeks before play and caches the full HLS',
    (tester) async {
      final detailHtml = File('test/fixtures/japanese_asmr_detail_new.html')
          .readAsStringSync()
          .replaceFirst("rjcode='RJ01784736' ", '')
          .replaceFirst(
            '<meta property="og:image" content="https://pic.weeabo0.xyz/RJ01784736_img_main.jpg">',
            '',
          );
      final (audio, downloads) = await _openFixtureDetail(
        tester,
        postId: '153115',
        detailHtml: detailHtml,
      );
      expect(find.text('RJ'), findsNothing);
      expect(find.text('播放'), findsOneWidget);
      expect(find.text('Player 1'), findsNothing);
      expect(find.text('Player 2'), findsNothing);
      final cache = find.text('缓存音频');
      await tester.tap(cache);
      await _pumpUntil(tester, () => downloads.isNotEmpty);

      final call = downloads.single;
      expect(call.method, 'enqueue');
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['taskKey'], 'japanese-asmr|153115|main-audio');
      expect(args['url'], 'https://v.weeab0o.xyz/fixture-track.m3u8');
      expect(args['headers'], _fixtureReferer);
      expect(args['hlsDownloadId'], isNotEmpty);
      expect(args['hlsCacheNamespace'], isNotEmpty);
      expect(args['hlsStartMs'], 0);
      expect(args, containsPair('hlsEndMs', null));
      expect(args['rj'], 'post-153115');
      expect(
        args['relativePath'],
        'Japanese ASMR/post-153115/Quiet evening.m3u8',
      );

      final chapter = find.text('Track One');
      await tester.tap(chapter);
      await _pumpUntil(tester, () => audio.playCount > 0);
      expect(audio.events, ['load:0', 'seek:325', 'play']);
      final item = audio.loadedItems.single;
      expect(item.id, 'japanese-asmr:153115:main-audio');
      expect(item.uri.toString(), args['url']);
      expect(item.headers, args['headers']);
      final source = audioSourceForQueueItem(item) as ja.HlsAudioSource;
      expect(args['hlsCacheNamespace'], source.cacheNamespace);
    },
  );

  testWidgets('a classic player plays and downloads its default M4A file', (
    tester,
  ) async {
    final (audio, downloads) = await _openFixtureDetail(
      tester,
      postId: '35977',
      detailHtml: File('test/fixtures/japanese_asmr_detail_old.html')
          .readAsStringSync(),
    );
    expect(find.text('章节'), findsNothing);
    await tester.tap(find.text('播放'));
    await _pumpUntil(tester, () => audio.playCount > 0);

    expect(audio.events, ['load:0', 'play']);
    final item = audio.loadedItems.single;
    expect(item.id, 'japanese-asmr:35977:main-audio');
    expect(item.uri.toString(), 'https://v.weeab0o.xyz/fallback-track.m4a');
    expect(item.headers, _fixtureReferer);

    await tester.tap(find.text('下载音频'));
    await _pumpUntil(tester, () => downloads.isNotEmpty);

    final call = downloads.single;
    expect(call.method, 'enqueue');
    final args = call.arguments as Map<Object?, Object?>;
    expect(args['taskKey'], 'japanese-asmr|35977|main-audio');
    expect(args['url'], item.uri.toString());
    expect(args['headers'], item.headers);
    expect(args.keys, isNot(contains('hlsDownloadId')));
    expect(args['rj'], 'RJ303488');
    expect(
      args['relativePath'],
      'Japanese ASMR/RJ303488/Old template RJ303488.m4a',
    );
    final snapshot = jsonDecode(args['workSnapshot'] as String) as Map;
    final source = (snapshot['sources'] as List).single as Map;
    final track = (source['tracks'] as List).single as Map;
    expect(track, containsPair('mimeType', 'audio/mp4'));
  });
}

Future<(FakeAudioPlaybackService, List<MethodCall>)> _openFixtureDetail(
  WidgetTester tester, {
  required String postId,
  required String detailHtml,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  const channel = MethodChannel('com.asmrclient.asmr_client/media_downloads');
  final messenger = tester.binding.defaultBinaryMessenger;
  final downloads = <MethodCall>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    downloads.add(call);
    final args = call.arguments as Map<Object?, Object?>;
    final hlsId = args['hlsDownloadId'];
    return {
      for (final field in [
        'taskKey',
        'sourceKey',
        'sourceName',
        'sourceId',
        'rj',
        'trackKey',
        'title',
        'relativePath',
      ])
        field: args[field],
      'id': hlsId ?? '1',
      'kind': hlsId != null ? 'hls-cache' : 'okhttp-file',
      'state': 'pending',
      'bytesDownloaded': 0,
      'totalBytes': -1,
      'createdAt': 123,
      'reason': null,
      'localUri': null,
    };
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

  final database = (await tester.runAsync(
    () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
  ))!;
  final works = WorkRepository(database: database);
  final cache = JapaneseAsmrCache(database: database);
  final requests = <Uri>[];
  final observer = _FixtureNavigatorObserver();
  final detailUri = Uri.https('japaneseasmr.com', '/$postId/');
  final playlistUri = Uri.https('v.weeab0o.xyz', '/fixture-track.m3u8');
  final httpClient = MockClient((request) async {
    requests.add(request.url);
    if (request.url == playlistUri) {
      return http.Response(
        '#EXTM3U\n#EXTINF:12.5,\nsegment.ts\n#EXT-X-ENDLIST\n',
        200,
        headers: const {'content-type': 'application/vnd.apple.mpegurl'},
      );
    }
    if (request.url != detailUri) {
      fail('Unexpected Japanese ASMR request: ${request.url}');
    }
    return http.Response(
      detailHtml,
      200,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  });
  final controller = DiscoverController(
    source: EaraRepository(
      backendBaseUri: Uri.https('eara.test'),
      client: MockClient((_) async => fail('Unexpected Eara request')),
    ),
    works: works,
    japaneseAsmr: JapaneseAsmrCatalog(
      repository: JapaneseAsmrRepository(client: httpClient),
      cache: cache,
      works: works,
    ),
  )..selectedSource = japaneseAsmrSourceKey;
  final audio = FakeAudioPlaybackService();
  final playback = PlaybackController(works: works, audio: audio);
  addTearDown(() async {
    controller.dispose();
    httpClient.close();
    await tester.runAsync(() async {
      await playback.dispose();
      await database.close();
    });
  });
  await tester.runAsync(() async {
    await cache.writePage(
      japaneseAsmrHomeUri,
      JapaneseAsmrPage(
        items: [
          JapaneseAsmrEntry(postId: postId, title: 'Cached fixture card'),
        ],
      ),
    );
    await cache.writeTagDirectory(const [
      JapaneseAsmrTag(slug: 'binaural', label: 'Binaural'),
    ]);
  });

  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [observer],
      home: Scaffold(
        body: DiscoverScreen(controller: controller, playback: playback),
      ),
    ),
  );
  final card = find.byKey(ValueKey('home-feed-work-japanese-asmr-$postId'));
  await _pumpUntil(tester, () => card.hitTestable().tryEvaluate());
  expect(controller.results, hasLength(1));
  expect(
    controller.japaneseEntryFor(controller.results.single)?.postId,
    postId,
  );
  await tester.tap(card);
  await _pumpUntil(
    tester,
    () => observer.pushedRouteNames.contains('/work-detail'),
    reason: 'route=${observer.pushedRouteNames}',
  );
  await _pumpUntil(tester, () {
    final title = find.byKey(const ValueKey('japanese-asmr-detail-title'));
    return title.tryEvaluate() &&
        tester.widget<Text>(title).data != 'Cached fixture card';
  }, reason: 'route=${observer.pushedRouteNames} requests=$requests');
  expect(requests.where((uri) => uri == detailUri), hasLength(1));
  expect(
    requests.where((uri) => uri == playlistUri),
    hasLength(detailHtml.contains('fixture-track.m3u8') ? 1 : 0),
  );
  return (audio, downloads);
}

http.Response? _testDetailResponse(Uri uri) {
  final postId = RegExp(r'^/(\d+)/$').firstMatch(uri.path)?.group(1);
  if (postId == null) return null;
  return http.Response(
    '<html><head><link rel="canonical" '
    'href="https://japaneseasmr.com/$postId/"></head><body>'
    '<main class="site-column-content"><h1>Fixture work $postId</h1>'
    '<div class="entry-content"><p>Fixture description</p></div></main>'
    '</body></html>',
    200,
    headers: const {'content-type': 'text/html; charset=utf-8'},
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  String reason = '',
}) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    if (done()) return;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(
    done(),
    isTrue,
    reason: 'The expected UI state did not arrive $reason',
  );
}

class _NavigationCache extends JapaneseAsmrCache {
  _NavigationCache({required super.database, required this.page});

  final JapaneseAsmrPage page;
  final Map<String, JapaneseAsmrEntry> _details = {};

  @override
  Future<JapaneseAsmrCached<JapaneseAsmrPage>?> readPage(Uri uri) async =>
      JapaneseAsmrCached(value: page, storedAt: DateTime.now());

  @override
  Future<JapaneseAsmrCached<JapaneseAsmrEntry>?> readDetail(
    String postId,
  ) async {
    final entry = _details[postId];
    return entry == null
        ? null
        : JapaneseAsmrCached(value: entry, storedAt: DateTime.now());
  }

  @override
  Future<JapaneseAsmrCached<List<JapaneseAsmrTag>>?> readTagDirectory() async =>
      null;

  @override
  Future<void> writePage(Uri uri, JapaneseAsmrPage value) async {}

  @override
  Future<void> writeDetail(JapaneseAsmrEntry entry) async {
    _details[entry.postId] = entry;
  }
}

class _ArchiveNavigationCache extends JapaneseAsmrCache {
  _ArchiveNavigationCache({required super.database});

  @override
  Future<JapaneseAsmrCached<JapaneseAsmrEntry>?> readDetail(
    String postId,
  ) async => JapaneseAsmrCached(
    value: JapaneseAsmrEntry(postId: postId, title: 'Cached fixture detail'),
    storedAt: DateTime.now(),
  );
}

class _NavigationCatalog extends JapaneseAsmrCatalog {
  _NavigationCatalog({
    required super.repository,
    required super.cache,
    required super.works,
  });

  @override
  SourceWork cardFor(JapaneseAsmrEntry entry) =>
      super.cardFor(entry).copyWith(duration: const Duration(seconds: 1));
}

class _NavigationRepository extends JapaneseAsmrRepository {
  _NavigationRepository(this.requestedPaths, {this.challengePage = false})
    : super(client: MockClient((_) async => fail('Unexpected HTTP request')));

  final List<String> requestedPaths;
  final bool challengePage;

  @override
  Future<JapaneseAsmrPage> fetchPage({Uri? pageUri}) async {
    if (challengePage) throw const JapaneseAsmrChallengeException();
    throw StateError('Unexpected archive request');
  }

  @override
  Future<JapaneseAsmrEntry> fetchDetail(String postId) async {
    requestedPaths.add('/$postId/');
    return JapaneseAsmrEntry(
      postId: postId,
      title: '静かな夜',
      description: '夜の静かな紹介文です。',
    );
  }
}

class _RecordingTranslationProvider implements TranslationProvider {
  final requests = <(String text, String? sourceLanguage)>[];

  @override
  Future<String> translate(
    String text, {
    required String targetLanguage,
    String? sourceLanguage,
  }) async {
    requests.add((text, sourceLanguage));
    return '翻译后的日文简介';
  }
}
