import 'dart:async';
import 'dart:convert';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/japanese_asmr_archive_query.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/discover/japanese_asmr_catalog.dart';
import 'package:asmr_client/features/discover/work_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase database;
  late WorkRepository works;
  late JapaneseAsmrCache cache;

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    works = WorkRepository(database: database);
    cache = JapaneseAsmrCache(database: database);
  });
  tearDown(() => database.close());

  DiscoverController controllerFor(
    Future<http.Response> Function(http.Request) transport,
  ) {
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.https('eara.test'),
        client: MockClient((_) async => fail('Unexpected Eara request')),
      ),
      works: works,
      japaneseAsmr: JapaneseAsmrCatalog(
        repository: JapaneseAsmrRepository(client: MockClient(transport)),
        cache: cache,
        works: works,
      ),
    )..selectedSource = japaneseAsmrSourceKey;
    addTearDown(controller.dispose);
    return controller;
  }

  test(
    'Japanese ASMR popular searches do not leak to or from ASMR.ONE',
    () async {
      final controller = controllerFor((request) async {
        if (request.url.path == '/tags/') return _html(_directory);
        return _html(_archive([_card('40', 'Japanese ASMR result')]));
      });
      controller.selectedSource = 'asmr-one';
      await controller.selectHomePage(DiscoverHomePage.popular);
      await controller.search('asmr one term');

      controller.selectSource(japaneseAsmrSourceKey);
      await controller.selectHomePage(DiscoverHomePage.popular);
      expect(controller.query, isEmpty);
      await controller.search('japanese asmr term');

      controller.selectSource('asmr-one');
      expect(controller.queryFor(DiscoverHomePage.popular), 'asmr one term');
    },
  );

  test(
    'clearing keyword search restores the selected rating archive',
    () async {
      final requests = <Uri>[];
      final controller = controllerFor((request) async {
        if (request.url.path == '/tags/') return _html(_directory);
        requests.add(request.url);
        return _html(
          _archive(
            request.url.queryParameters.containsKey('s')
                ? [_card('42', 'Search result')]
                : [_card('41', 'Rating result')],
          ),
        );
      });

      await controller.setJapaneseArchiveQuery(
        const JapaneseAsmrBrowseQuery(
          category: JapaneseAsmrCategoryFilter.extreme,
        ),
      );
      await controller.search('whisper');
      expect(controller.results.single.sourceId, '42');
      await controller.search('');

      expect(controller.results.single.sourceId, '41');
      expect(requests, [
        Uri.parse('https://japaneseasmr.com/category/rating/extreme/'),
        Uri.parse('https://japaneseasmr.com/?s=whisper'),
      ]);
    },
  );

  test(
    'clearing a tag archive restores the original archive snapshot',
    () async {
      final requests = <Uri>[];
      final controller = controllerFor((request) async {
        requests.add(request.url);
        if (request.url.path == '/tags/') return _html(_directory);
        return _html(
          _archive(
            request.url.path.startsWith('/tag/')
                ? [_card('52', 'Tagged result')]
                : [_card('51', 'Original result')],
          ),
        );
      });

      await controller.loadFeed();
      expect(controller.results.single.sourceId, '51');
      await controller.setJapaneseTagArchive('whispering');
      expect(controller.results.single.sourceId, '52');
      await controller.search('');

      expect(controller.results.single.sourceId, '51');
      expect(requests.take(2), [
        Uri.parse('https://japaneseasmr.com/'),
        Uri.parse('https://japaneseasmr.com/tag/whispering/'),
      ]);
      expect(
        requests.where((uri) => uri.path == '/tags/').length,
        lessThanOrEqualTo(1),
      );
    },
  );

  test(
    'Japanese ASMR popular pagination retains the selected time window',
    () async {
      final requests = <Uri>[];
      final controller = controllerFor((request) async {
        if (request.url.path == '/tags/') return _html(_directory);
        requests.add(request.url);
        final next =
            request.url.queryParameters['date'] == 'month' &&
                request.url.path == '/'
            ? '/page/2/'
            : null;
        return _html(
          _archive([
            _card(request.url.path == '/' ? '42' : '43', 'Popular result'),
          ], next: next),
        );
      });

      await controller.selectHomePage(DiscoverHomePage.popular);
      await controller.setJapaneseArchiveQuery(
        const JapaneseAsmrBrowseQuery(sort: JapaneseAsmrSortMode.popularMonth),
      );
      await controller.loadMoreForPage(DiscoverHomePage.warehouse);
      expect(controller.results.map((card) => card.sourceId), ['42']);
      await controller.loadMoreForPage(DiscoverHomePage.popular);

      expect(controller.results.map((card) => card.sourceId), ['42', '43']);
      expect(requests, [
        Uri.parse('https://japaneseasmr.com/?orderby=post_views&order=desc'),
        Uri.parse(
          'https://japaneseasmr.com/?orderby=post_views&order=desc&date=month',
        ),
        Uri.parse(
          'https://japaneseasmr.com/page/2/?orderby=post_views&order=desc&date=month',
        ),
      ]);
    },
  );

  test('rating archives can be opened from the popular page', () async {
    final requests = <Uri>[];
    final controller = controllerFor((request) async {
      if (request.url.path == '/tags/') return _html(_directory);
      requests.add(request.url);
      return _html(_archive([_card('47', 'Rated work')]));
    });

    await controller.selectHomePage(DiscoverHomePage.popular);
    await controller.setJapaneseArchiveQuery(
      const JapaneseAsmrBrowseQuery(category: JapaneseAsmrCategoryFilter.r15),
    );

    expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
    expect(requests, [
      Uri.parse('https://japaneseasmr.com/?orderby=post_views&order=desc'),
      Uri.parse('https://japaneseasmr.com/category/rating/r-15/'),
    ]);
  });

  test('tag archives selected from popular leave the popular shelf', () async {
    final requests = <Uri>[];
    final controller = controllerFor((request) async {
      if (request.url.path == '/tags/') return _html(_directory);
      requests.add(request.url);
      return _html(_archive([_card('48', 'Tagged work')]));
    });

    await controller.selectHomePage(DiscoverHomePage.popular);
    await controller.setJapaneseTagArchive('man-middle-age');

    expect(controller.selectedHomePage, DiscoverHomePage.warehouse);
    expect(requests, [
      Uri.parse('https://japaneseasmr.com/?orderby=post_views&order=desc'),
      Uri.parse('https://japaneseasmr.com/tag/man-middle-age/'),
    ]);
  });

  test(
    'archive pagination deduplicates RJ and does not request details',
    () async {
      final requests = <String>[];
      final searchRequests = <Uri>[];
      final directoryReply = Completer<http.Response>();
      final controller = controllerFor((request) async {
        expect(request.url.host, 'japaneseasmr.com');
        if (request.url.queryParameters['s'] case final query?
            when query.isNotEmpty) {
          searchRequests.add(request.url);
          return _html(_archive([_card('45', 'Another post without RJ')]));
        }
        requests.add(request.url.path);
        return switch (request.url.path) {
          '/' => _html(
            _archive([
              _card('42', 'First RJ000042'),
              _card('43', 'Unlinked'),
            ], next: '/page/2/'),
          ),
          '/page/2/' => _html(
            _archive([
              _card('44', 'Same release RJ000042'),
              _card('45', 'Another post without RJ'),
            ], next: '/page/2/'),
          ),
          '/tags/' => directoryReply.future,
          _ => fail('Unexpected request ${request.url.path}'),
        };
      });

      await controller.loadFeed();
      expect(controller.results.map((card) => card.sourceId), ['42', '43']);
      expect(controller.results.first.rj, 'RJ000042');
      expect(controller.results.last.rj, isEmpty);
      expect(controller.isLoading, isFalse);
      expect(controller.hasNextPage, isTrue);
      expect(controller.nextSource, 'eara');

      await controller.loadMore();
      expect(controller.results.map((card) => card.sourceId), [
        '42',
        '43',
        '45',
      ]);
      expect(controller.results.last.rj, isEmpty);
      expect(
        controller.hasNextPage,
        isFalse,
        reason: 'Self cursor ends the feed',
      );
      expect(await works.getWork('RJ000042'), isNull);

      directoryReply.complete(_html(_directory));
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: true);
      expect(controller.results.first.tags, ['ささやき']);

      await controller.search('Another');
      expect(controller.results.single.sourceId, '45');
      expect(searchRequests.single.queryParameters['s'], 'Another');
      await controller.search('');
      expect(controller.results, hasLength(3));
      expect(requests, unorderedEquals(['/', '/page/2/', '/tags/']));
    },
  );

  test(
    'Japanese ASMR feed cards resolve and cache HLS duration on demand',
    () async {
      final requests = <Uri>[];
      const detail = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
''';
      final controller = controllerFor((request) async {
        requests.add(request.url);
        if (request.url.path == '/tags/') return _html(_directory);
        if (request.url.path == '/') {
          return _html(_archive([_card('46', 'Night work RJ000046')]));
        }
        if (request.url.path == '/46/') return _html(detail);
        if (request.url.path == '/audio/main.m3u8') {
          return http.Response(
            '#EXTM3U\n'
            '#EXTINF:120,\n'
            'segment-1.ts\n'
            '#EXTINF:30,\n'
            'segment-2.ts\n'
            '#EXT-X-ENDLIST\n',
            200,
          );
        }
        throw StateError('Unexpected Japanese ASMR request: ${request.url}');
      });

      await controller.loadFeed();
      final card = controller.results.single;
      await controller.ensureCardDuration(card);

      expect(controller.results.single.duration, const Duration(seconds: 150));
      expect(
        WorkCardMetadata.fromSourceWork(controller.results.single)
            .valueFor(CardTagCategory.duration),
        '3min',
      );
      expect(requests.where((uri) => uri.path == '/46/'), hasLength(1));
      expect(
        requests.where((uri) => uri.path == '/audio/main.m3u8'),
        hasLength(1),
      );
      expect(
        (await works.getWork('RJ000046'))!.sourceWorks.single.duration,
        const Duration(seconds: 150),
      );
    },
  );

  test('JA cards refresh incomplete cached details and update RJ, date, and duration', () async {
    final requests = <Uri>[];
    const detail = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Updated work</h1>
<div class="entry-tagline"><time datetime="2025-04-03T12:00:00+00:00"></time>
  <a href="/category/rating/r-15/">NSFW (R-15)</a></div>
<div class="entry-content">
  <!-- rjcode='RJ01784736' -->
  <img class="wp-post-image"
       src="https://pic.weeabo0.xyz/RJ01784736_img_main.jpg">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
''';
    final controller = controllerFor((request) async {
      requests.add(request.url);
      if (request.url.path == '/tags/') return _html(_directory);
      if (request.url.path == '/46/') return _html(detail);
      if (request.url.path == '/audio/main.m3u8') {
        return http.Response(
          '#EXTM3U\n#EXTINF:150,\nsegment.ts\n#EXT-X-ENDLIST\n',
          200,
        );
      }
      if (request.url.path == '/') {
        return _html(_archive([_card('46', 'Archive title without RJ')]));
      }
      throw StateError('Unexpected Japanese ASMR request: ${request.url}');
    });

    await controller.loadFeed();
    await cache.writeDetail(
      const JapaneseAsmrEntry(postId: '46', title: 'Stale cached detail'),
    );
    await controller.ensureCardDuration(controller.results.single);

    final card = controller.results.single;
    expect(card.rj, 'RJ01784736');
    expect(card.duration, const Duration(seconds: 150));
    expect(
      WorkCardMetadata.fromSourceWork(card)
          .valueFor(CardTagCategory.releaseDate),
      '2025-04-03',
    );
    expect(requests.where((uri) => uri.path == '/46/'), hasLength(1));
    expect(
      WorkCardMetadata.fromSourceWork(card).valueFor(CardTagCategory.age),
      'NSFW (R-15)',
    );
  });

  test(
    'a stale JA duration response cannot update a refreshed feed card',
    () async {
      final staleDetail = Completer<http.Response>();
      var archiveVersion = 0;
      final controller = controllerFor((request) async {
        if (request.url.path == '/tags/') return _html(_directory);
        if (request.url.path == '/') {
          archiveVersion++;
          return _html(
            _archive([
              _card(
                '46',
                archiveVersion == 1 ? 'Old archive title' : 'New archive title',
              ),
            ]),
          );
        }
        if (request.url.path == '/46/') return staleDetail.future;
        if (request.url.path == '/audio/main.m3u8') {
          return http.Response(
            '#EXTM3U\n#EXTINF:120,\nsegment.ts\n#EXT-X-ENDLIST\n',
            200,
          );
        }
        throw StateError('Unexpected Japanese ASMR request: ${request.url}');
      });

      await controller.loadFeed();
      final staleCard = controller.results.single;
      final staleLoad = controller.ensureCardDuration(staleCard);
      await Future<void>.delayed(Duration.zero);
      await controller.refreshHomePage(DiscoverHomePage.warehouse);
      expect(controller.results.single.title, 'New archive title');

      staleDetail.complete(
        _html('''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Old archive title RJ000046</h1>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
'''),
      );
      await staleLoad;

      expect(controller.results.single.title, 'New archive title');
      expect(controller.results.single.duration, isNull);
      expect(await works.getWork('RJ000046'), isNull);
    },
  );

  test(
    'JA HLS duration persists in detail cache without an RJ number',
    () async {
      final requests = <Uri>[];
      final controller = controllerFor((request) async {
        requests.add(request.url);
        return http.Response(
          '#EXTM3U\n#EXTINF:12.5,\nsegment.ts\n#EXT-X-ENDLIST\n',
          200,
        );
      });
      const entry = JapaneseAsmrEntry(
        postId: '99',
        title: 'No RJ number',
        audioUrl: 'https://v.weeab0o.xyz/audio/main.m3u8',
      );

      final duration = await controller.japaneseAsmr!.resolveAudioDuration(
        entry,
      );
      final cached = await controller.japaneseAsmr!.cache.readDetail('99');
      final cachedThroughCatalog = await controller.japaneseAsmr!.readDetail(
        entry,
      );

      expect(duration, const Duration(milliseconds: 12500));
      expect(cached!.value.duration, duration);
      expect(cachedThroughCatalog!.duration, duration);
      expect(requests, [Uri.parse('https://v.weeab0o.xyz/audio/main.m3u8')]);
      expect(await works.getWork('RJ000099'), isNull);
    },
  );

  testWidgets('catalog classification labels render on Japanese ASMR cards', (
    tester,
  ) async {
    final controller = controllerFor(
      (_) async => fail('No network request expected'),
    );
    final catalog = controller.japaneseAsmr!;
    final r15 = catalog.cardFor(
      const JapaneseAsmrEntry(
        postId: 'r15',
        title: 'R-15 work',
        categories: [
          JapaneseAsmrTag(slug: 'rating/r-15', label: 'NSFW (R-15)'),
        ],
      ),
    );
    final extreme = catalog.cardFor(
      const JapaneseAsmrEntry(
        postId: 'extreme',
        title: 'Extreme work',
        categories: [JapaneseAsmrTag(slug: 'rating/extreme', label: 'Extreme')],
      ),
    );

    expect(
      WorkCardMetadata.fromSourceWork(extreme).valueFor(CardTagCategory.age),
      'extreme',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              WorkCard(work: r15, onTap: () {}),
              WorkCard(work: extreme, onTap: () {}),
            ],
          ),
        ),
      ),
    );

    expect(find.text('NSFW (R-15)'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('extreme'), 160);
    expect(find.text('extreme'), findsOneWidget);
  });

  test(
    'English JA tags resolve through one ASMR.ONE tag identity and deduplicate',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: {
          CatalogTermKind.circle: const [],
          CatalogTermKind.voiceActor: const [],
          CatalogTermKind.tag: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'healing',
              names: [
                CatalogTermName(locale: 'en', value: 'Healing'),
                CatalogTermName(locale: 'ja', value: '癒し'),
                CatalogTermName(locale: 'zh-Hans', value: '治愈'),
              ],
            ),
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'ear-cleaning',
              names: [
                CatalogTermName(locale: 'en', value: 'Ear Cleaning'),
                CatalogTermName(locale: 'ja', value: '耳かき'),
                CatalogTermName(locale: 'zh-Hans', value: '掏耳'),
              ],
            ),
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'shared-one',
              names: [
                CatalogTermName(locale: 'en', value: 'Shared Term'),
                CatalogTermName(locale: 'ja', value: '共有一'),
              ],
            ),
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'shared-two',
              names: [
                CatalogTermName(locale: 'en', value: 'Shared Term'),
                CatalogTermName(locale: 'ja', value: '共有二'),
              ],
            ),
          ],
        },
      );
      final controller = controllerFor((request) async {
        expect(request.url.path, '/tags/');
        return _html('''
<html><body><div class="site-column-content"><div class="entry-content">
  <div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/healing/">Healing</a></span>
    <span class="tag-groups-tag"><a href="/tag/ear-cleaning/">Ear Cleaning</a></span>
    <span class="tag-groups-tag"><a href="/tag/%e8%80%b3%e3%81%8b%e3%81%8d/">耳かき</a></span>
    <span class="tag-groups-tag"><a href="/tag/shared-one/">Shared Term</a></span>
    <span class="tag-groups-tag"><a href="/tag/shared-two/">Shared Term</a></span>
    <span class="tag-groups-tag"><a href="/tag/unmatched/">Unmatched</a></span>
  </div>
</div></div></body></html>
''');
      });
      final catalog = controller.japaneseAsmr!;
      await catalog.prepareCardTags(allowNetwork: true);

      final labels = catalog.cardTags(
        const JapaneseAsmrEntry(
          postId: 'tag-map',
          title: 'Tag mapping',
          archiveTagTokens: [
            'healing',
            'ear-cleaning',
            '耳かき',
            'shared-one',
            'shared-two',
            'unmatched',
          ],
        ),
      );

      expect(labels, ['治愈', '掏耳', 'Shared Term', 'Unmatched']);
      expect(
        catalog.displayTags(
          const JapaneseAsmrEntry(
            postId: 'detail-tag-map',
            title: 'Detail tag mapping',
            tags: [
              JapaneseAsmrTag(slug: 'healing', label: 'Healing'),
              JapaneseAsmrTag(slug: 'ear-cleaning', label: 'Ear Cleaning'),
              JapaneseAsmrTag(slug: '耳かき', label: '耳かき'),
              JapaneseAsmrTag(slug: 'shared-one', label: 'Shared Term'),
              JapaneseAsmrTag(slug: 'shared-two', label: 'Shared Term'),
              JapaneseAsmrTag(slug: 'unmatched', label: 'Unmatched'),
            ],
          ),
        ),
        ['治愈', '掏耳', 'Shared Term', 'Unmatched'],
      );
    },
  );

  test(
    'JA categories resolve English labels and deduplicate after localization',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: {
          CatalogTermKind.circle: const [],
          CatalogTermKind.voiceActor: const [],
          CatalogTermKind.tag: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'healing',
              names: [
                CatalogTermName(locale: 'en', value: 'Healing'),
                CatalogTermName(locale: 'ja', value: '癒し'),
                CatalogTermName(locale: 'zh-Hans', value: '治愈'),
              ],
            ),
          ],
        },
      );
      final catalog = controllerFor((request) async {
        expect(request.url.path, '/tags/');
        return _html('''
<html><body><div class="site-column-content"><div class="entry-content">
  <div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/healing/">Healing</a></span>
  </div>
</div></div></body></html>
''');
      }).japaneseAsmr!;
      await catalog.prepareCardTags(allowNetwork: true);
      const detail = JapaneseAsmrEntry(
        postId: 'localized-categories',
        title: 'Localized categories',
        categories: [
          JapaneseAsmrTag(slug: 'healing-category', label: 'Healing'),
          JapaneseAsmrTag(slug: 'healing-jp', label: '癒し'),
        ],
      );
      final sourceWork = catalog.sourceForDetail(detail);
      final metadata =
          jsonDecode(sourceWork.metadataJson!) as Map<String, dynamic>;

      expect(metadata['categories'], ['治愈']);
    },
  );

  test('JA cards localize readable archive slugs before the tag directory responds', () async {
    await works.upsertCatalogTermCatalog(
      sourceKey: 'asmr-one',
      termsByKind: {
        CatalogTermKind.circle: const [],
        CatalogTermKind.voiceActor: const [],
        CatalogTermKind.tag: const [
          CatalogTermRecord(
            sourceKey: 'asmr-one',
            kind: CatalogTermKind.tag,
            sourceTermId: 'pe-uniform',
            names: [
              CatalogTermName(locale: 'en', value: 'PE Uniform'),
              CatalogTermName(locale: 'ja', value: '体操着'),
              CatalogTermName(locale: 'zh-Hans', value: '体操服'),
            ],
          ),
        ],
      },
    );
    final tagDirectory = Completer<http.Response>();
    final controller = controllerFor((request) async {
      if (request.url.path == '/tags/') return tagDirectory.future;
      if (request.url.path == '/') {
        return _html(
          _archive([
            '''
<li class="site-archive-post post-49 tag-pe-uniform">
  <h2 class="entry-title"><a rel="bookmark" href="/49/">Exercise clothes</a></h2>
</li>
''',
          ]),
        );
      }
      throw StateError('Unexpected Japanese ASMR request: ${request.url}');
    });

    try {
      await controller.loadFeed();
      expect(controller.results.single.tags, ['pe uniform']);
      for (
        var attempt = 0;
        attempt < 100 && !controller.results.single.tags.contains('体操服');
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(controller.results.single.tags, ['体操服']);
    } finally {
      if (!tagDirectory.isCompleted) {
        tagDirectory.complete(_html('<html><body></body></html>'));
      }
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: true);
    }
  });

  test('JA card rating and circle stay separate from other categories', () {
    final catalog = controllerFor(
      (_) async => fail('No network request expected'),
    ).japaneseAsmr!;
    final sourceWork = catalog.sourceForDetail(
      const JapaneseAsmrEntry(
        postId: 'separate-rating-circle',
        title: 'Rated work',
        circle: 'Sample Circle',
        categories: [
          JapaneseAsmrTag(slug: 'rating/r-15', label: 'NSFW (R-15)'),
          JapaneseAsmrTag(slug: '072labo', label: 'Sample Circle'),
          JapaneseAsmrTag(slug: 'hidden', label: '(/ω＼)'),
        ],
      ),
    );
    final metadata = WorkCardMetadata.fromSourceWork(sourceWork);

    expect(metadata.valueFor(CardTagCategory.age), 'NSFW (R-15)');
    expect(metadata.valueFor(CardTagCategory.circle), 'Sample Circle');
    expect(metadata.valueFor(CardTagCategory.classification), '(/ω＼)');
  });

  test('JA card excludes a bilingual circle category from classifications', () {
    final catalog = controllerFor(
      (_) async => fail('No network request expected'),
    ).japaneseAsmr!;
    final sourceWork = catalog.cardFor(
      const JapaneseAsmrEntry(
        postId: 'bilingual-circle',
        title: 'Rated work',
        circle: 'Sample Circle',
        categories: [
          JapaneseAsmrTag(slug: 'rating/r-15', label: 'NSFW (R-15)'),
          JapaneseAsmrTag(
            slug: 'sample-circle',
            label: 'Sample Circle 【サンプルサークル】',
          ),
          JapaneseAsmrTag(slug: 'hidden', label: '(/ω＼)'),
        ],
      ),
    );
    final metadata = WorkCardMetadata.fromSourceWork(sourceWork);

    expect(metadata.valueFor(CardTagCategory.age), 'NSFW (R-15)');
    expect(metadata.valueFor(CardTagCategory.circle), 'Sample Circle');
    expect(metadata.valueFor(CardTagCategory.classification), '(/ω＼)');
  });

  test(
    'JA English-only circle category uses its mapped Japanese identity',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: const {
          CatalogTermKind.circle: [],
          CatalogTermKind.voiceActor: [],
          CatalogTermKind.tag: [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'sample-circle',
              names: [
                CatalogTermName(locale: 'en', value: 'Sample Circle'),
                CatalogTermName(locale: 'ja', value: 'サンプルサークル'),
                CatalogTermName(locale: 'zh-Hans', value: '样例社团'),
              ],
            ),
          ],
        },
      );
      final catalog = controllerFor(
        (_) async => fail('No network request expected'),
      ).japaneseAsmr!;
      const entry = JapaneseAsmrEntry(
        postId: 'mapped-circle',
        title: 'Rated work',
        circle: 'サンプルサークル',
        categories: [
          JapaneseAsmrTag(slug: 'rating/r-15', label: 'NSFW (R-15)'),
          JapaneseAsmrTag(slug: 'sample-circle', label: 'Sample Circle'),
          JapaneseAsmrTag(slug: 'hidden', label: '(/ω＼)'),
        ],
      );
      await catalog.prepareCardTags(
        allowNetwork: false,
        categories: entry.categories,
      );

      final metadata = WorkCardMetadata.fromSourceWork(
        catalog.sourceForDetail(entry),
      );

      expect(metadata.valueFor(CardTagCategory.age), 'NSFW (R-15)');
      expect(metadata.valueFor(CardTagCategory.circle), 'サンプルサークル');
      expect(metadata.valueFor(CardTagCategory.classification), '(/ω＼)');
    },
  );

  test(
    'JA detail tags fall back to bilingual public directory names',
    () async {
      final catalog = controllerFor((request) async {
        expect(request.url.path, '/tags/');
        return _html('''
<html><body><div class="site-column-content"><div class="entry-content">
  <div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/healing/"><span class="tag-groups-label">Healing 【癒し】</span></a></span>
  </div>
</div></div></body></html>
''');
      }).japaneseAsmr!;
      await catalog.prepareCardTags(allowNetwork: true);

      const detail = JapaneseAsmrEntry(
        postId: 'detail-directory-fallback',
        title: 'Detail tag',
        tags: [JapaneseAsmrTag(slug: 'healing', label: 'Healing')],
      );

      expect(catalog.displayTags(detail), ['癒し']);
      expect(catalog.sourceForDetail(detail).tags, ['癒し']);
    },
  );

  test('detail age rating survives conversion to card metadata', () async {
    final catalog = controllerFor(
      (_) async => fail('No network request expected'),
    ).japaneseAsmr!;
    final sourceWork = catalog.sourceForDetail(
      const JapaneseAsmrEntry(
        postId: 'age-rating',
        title: 'Rated work',
        sourceMetadata: {'ageRating': 'R-18G'},
      ),
    );

    expect(
      WorkCardMetadata.fromSourceWork(sourceWork).valueFor(CardTagCategory.age),
      'R-18G',
    );
  });

  test(
    'bilingual JA tags and unique database names localize CV without guessing',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: {
          CatalogTermKind.circle: const [],
          CatalogTermKind.tag: const [],
          CatalogTermKind.voiceActor: [
            const CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.voiceActor,
              sourceTermId: 'cv-1',
              names: [
                CatalogTermName(locale: 'en', value: 'Database Voice'),
                CatalogTermName(locale: 'ja', value: 'データベース声優'),
              ],
            ),
            const CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.voiceActor,
              sourceTermId: 'cv-2',
              names: [
                CatalogTermName(locale: 'en', value: 'Ambiguous Voice'),
                CatalogTermName(locale: 'ja', value: '候補A'),
              ],
            ),
            const CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.voiceActor,
              sourceTermId: 'cv-3',
              names: [
                CatalogTermName(locale: 'en', value: 'Ambiguous Voice'),
                CatalogTermName(locale: 'ja', value: '候補B'),
              ],
            ),
          ],
        },
      );
      final catalog = controllerFor(
        (_) async => fail('No network request expected'),
      ).japaneseAsmr!;
      const entry = JapaneseAsmrEntry(
        postId: 'cv-work',
        title: 'CV mappings',
        voiceActors: [
          'Sakura Tange',
          'Korisu',
          'Voice Three',
          'Database Voice',
          'Ambiguous Voice',
        ],
        tags: [
          JapaneseAsmrTag(slug: 'sakura-tange', label: 'Sakura Tange 【丹下桜】'),
          JapaneseAsmrTag(slug: 'korisu', label: 'Korisu 【こりす】'),
          JapaneseAsmrTag(slug: 'voice-three', label: 'Voice Three 【声優三】'),
        ],
      );

      await catalog.prepareCardTags(
        allowNetwork: false,
        voiceActors: entry.voiceActors,
      );

      expect(catalog.displayVoiceActors(entry), [
        '丹下桜',
        'こりす',
        '声優三',
        'データベース声優',
        'Ambiguous Voice',
      ]);
      final sourceMetadata =
          jsonDecode(catalog.sourceForDetail(entry).metadataJson!) as Map;
      expect(sourceMetadata['cv'], [
        '丹下桜',
        'こりす',
        '声優三',
        'データベース声優',
        'Ambiguous Voice',
      ]);
      expect(sourceMetadata['cvSource'], entry.voiceActors);
      final cardMetadata = jsonDecode(
        catalog
            .cardFor(
              const JapaneseAsmrEntry(
                postId: 'archive-cv',
                title: 'Archive CV',
                voiceActors: ['Database Voice', 'Ambiguous Voice'],
              ),
            )
            .metadataJson!,
      ) as Map;
      expect(cardMetadata['cv'], ['データベース声優', 'Ambiguous Voice']);
    },
  );

  test(
    'CV matching strips a bilingual suffix before checking the tag name',
    () async {
      final catalog = controllerFor(
        (_) async => fail('No network request expected'),
      ).japaneseAsmr!;
      const entry = JapaneseAsmrEntry(
        postId: 'cv-bilingual',
        title: 'Bilingual CV',
        voiceActors: ['Haruru Akiyama 【秋山はるる】'],
        tags: [
          JapaneseAsmrTag(
            slug: 'haruru-akiyama',
            label: 'Haruru Akiyama 【秋山はるる】',
          ),
        ],
      );

      expect(catalog.displayVoiceActors(entry), ['秋山はるる']);
    },
  );

  test(
    'verified numeric tags reuse one localized card tag and map its CV',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: {
          CatalogTermKind.circle: const [],
          CatalogTermKind.voiceActor: const [],
          CatalogTermKind.tag: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: 'voice-one',
              names: [
                CatalogTermName(locale: 'en', value: 'Voice One'),
                CatalogTermName(locale: 'ja', value: '声優一'),
                CatalogTermName(locale: 'zh-Hans', value: '声优一'),
              ],
            ),
          ],
        },
      );
      final catalog = controllerFor(
        (_) async => fail('No network request expected'),
      ).japaneseAsmr!;
      const archiveTokens = ['healing', 'soft-voice', 'voice-one', '8460'];
      const archive = JapaneseAsmrEntry(
        postId: '84600',
        title: 'Numeric CV mapping',
        voiceActors: ['Voice One'],
        archiveTagTokens: archiveTokens,
      );
      const detail = JapaneseAsmrEntry(
        postId: '84600',
        title: 'Numeric CV mapping',
        voiceActors: ['Voice One'],
        tags: [
          JapaneseAsmrTag(slug: 'healing', label: 'Healing'),
          JapaneseAsmrTag(slug: 'soft-voice', label: 'Soft Voice'),
          JapaneseAsmrTag(slug: 'voice-one', label: 'Voice One'),
          JapaneseAsmrTag(slug: 'voice-one-jp', label: 'Voice One 【声優一】'),
        ],
      );
      final observed = await catalog.cache.observeDetailTags(
        archive: archive,
        detail: detail,
      );
      expect(observed.written, 1);
      await catalog.cache.writeTagDirectory(const [
        JapaneseAsmrTag(slug: 'healing', label: 'Healing'),
        JapaneseAsmrTag(slug: 'soft-voice', label: 'Soft Voice'),
        JapaneseAsmrTag(slug: 'voice-one', label: 'Voice One 【声優一】'),
      ]);

      await catalog.prepareCardTags(
        allowNetwork: false,
        voiceActors: archive.voiceActors,
        archiveTagTokens: archive.archiveTagTokens,
      );

      expect(catalog.cardTags(archive), ['Healing', 'Soft Voice', '声优一']);
      expect(catalog.displayVoiceActors(archive), ['声優一']);
      expect(catalog.displayVoiceActors(detail), ['声優一']);
    },
  );

  test(
    'archive cards localize every CV from matching bilingual tag slugs',
    () async {
      final catalog = controllerFor((request) async {
        expect(request.url.path, '/tags/');
        return _html('''
<html><body><main class="site-main"><div class="site-column-content">
  <div class="entry-content"><div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/voice-one/"><span class="tag-groups-label">Voice One 【声優一】</span></a></span>
    <span class="tag-groups-tag"><a href="/tag/voice-two/"><span class="tag-groups-label">Voice Two 【声優二】</span></a></span>
    <span class="tag-groups-tag"><a href="/tag/voice-three/"><span class="tag-groups-label">Voice Three 【声優三】</span></a></span>
  </div></div>
</div></main></body></html>
''');
      }).japaneseAsmr!;
      const entry = JapaneseAsmrEntry(
        postId: 'archive-cv',
        title: 'Three voice actors',
        voiceActors: ['Voice One', 'Voice Two', 'Voice Three'],
        archiveTagTokens: ['voice-one', 'voice-two', 'voice-three'],
      );

      await catalog.prepareCardTags(
        allowNetwork: true,
        voiceActors: entry.voiceActors,
      );

      final metadata = jsonDecode(
        catalog.cardFor(entry).metadataJson!,
      ) as Map<String, dynamic>;
      expect(metadata['cv'], ['声優一', '声優二', '声優三']);
      expect(metadata['cvSource'], entry.voiceActors);
    },
  );

  test('a failed tag-directory fetch can be retried', () async {
    var directoryRequests = 0;
    final catalog = controllerFor((request) async {
      expect(request.url.path, '/tags/');
      directoryRequests++;
      if (directoryRequests == 1) {
        return http.Response(
          'temporarily unavailable',
          503,
          headers: const {'content-type': 'text/html'},
        );
      }
      return _html(_directory);
    }).japaneseAsmr!;
    const entry = JapaneseAsmrEntry(
      postId: 'tag-retry',
      title: 'Whispering work',
      archiveTagTokens: ['whispering'],
    );

    await catalog.prepareCardTags(allowNetwork: true);
    expect(catalog.cardTags(entry), ['whispering']);

    await catalog.prepareCardTags(allowNetwork: true);

    expect(directoryRequests, 2);
    expect(catalog.cardTags(entry), ['ささやき']);
  });

  test('Japanese ASMR search includes every card CV name', () async {
    final controller = controllerFor((request) async {
      expect(request.url.path, anyOf('/', '/tags/'));
      if (request.url.path == '/tags/') return _html(_directory);
      return _html(
        _archive([
          '''
<li class="site-archive-post post-90">
  <h2 class="entry-title"><a href="/90/">Quiet work RJ000090</a></h2>
  <p><strong>CV:</strong> Voice One、Voice Two、Voice Three</p>
</li>
''',
        ]),
      );
    });

    await controller.loadFeed();
    await controller.japaneseAsmr!.prepareCardTags(
      allowNetwork: false,
      voiceActors: const ['Voice One', 'Voice Two', 'Voice Three'],
    );
    await controller.search('Voice Three');

    expect(controller.results.map((work) => work.sourceId), ['90']);
  });

  test(
    'Japanese ASMR search requests the remote query and keeps its pagination',
    () async {
      final requests = <Uri>[];
      final controller = controllerFor((request) async {
        requests.add(request.url);
        if (request.url.path == '/tags/') return _html(_directory);
        final query = request.url.queryParameters['s'];
        if (query == null) {
          return _html(_archive([_card('100', 'Home result')]));
        }
        if (query == '耳かき' && request.url.path == '/') {
          return _html(
            _archive([
              _card('101', 'Remote result'),
            ], next: '/page/2/?s=%E8%80%B3%E3%81%8B%E3%81%8D'),
          );
        }
        if (query == '耳かき' && request.url.path == '/page/2/') {
          return _html(_archive([_card('102', 'Remote page two')]));
        }
        fail('Unexpected Japanese ASMR URL: ${request.url}');
      });

      await controller.loadFeed();
      await controller.search('  耳かき  ');

      expect(controller.results.map((work) => work.sourceId), ['101']);
      expect(
        requests,
        contains(
          Uri.parse('https://japaneseasmr.com/?s=%E8%80%B3%E3%81%8B%E3%81%8D'),
        ),
      );
      expect(controller.hasNextPage, isTrue);

      await controller.loadMore();
      expect(controller.results.map((work) => work.sourceId), ['101', '102']);
      expect(
        requests,
        contains(
          Uri.parse(
            'https://japaneseasmr.com/page/2/?s=%E8%80%B3%E3%81%8B%E3%81%8D',
          ),
        ),
      );

      await controller.search('');
      expect(controller.query, isEmpty);
      expect(controller.results.map((work) => work.sourceId), ['100']);
    },
  );

  test('clearing a Japanese tag search restores the previous archive without refetching', () async {
    final requests = <Uri>[];
    final controller = controllerFor((request) async {
      requests.add(request.url);
      if (request.url.path == '/tags/') return _html(_directory);
      if (request.url.path == '/tag/whispering/') {
        return _html(_archive([_card('111', 'Tagged result')]));
      }
      return _html(_archive([_card('110', 'Home result')]));
    });

    await controller.loadFeed();
    expect(controller.results.single.title, 'Home result');
    await controller.setJapaneseTagArchive('whispering');
    expect(controller.results.single.title, 'Tagged result');
    await controller.search('');

    expect(controller.results.single.title, 'Home result');
    expect(controller.japaneseArchiveQuery.tagSlug, isNull);
    expect(
      requests.where((uri) => uri.path == '/tag/whispering/'),
      hasLength(1),
    );
  });

  test('refreshing an active Japanese ASMR search does not return to the home page', () async {
    final requests = <Uri>[];
    final controller = controllerFor((request) async {
      requests.add(request.url);
      if (request.url.queryParameters['s'] == 'whisper') {
        return _html(_archive([_card('111', 'Search result')]));
      }
      if (request.url.path == '/tags/') return _html(_directory);
      return _html(_archive([_card('110', 'Home result')]));
    });

    await controller.loadFeed();
    await controller.search('whisper');
    await controller.refreshHomePage(DiscoverHomePage.warehouse);

    expect(controller.results.map((work) => work.sourceId), ['111']);
    expect(
      requests.where((uri) => uri.queryParameters['s'] == 'whisper'),
      hasLength(2),
    );
    expect(
      requests.where((uri) => uri.path == '/' && uri.queryParameters.isEmpty),
      hasLength(1),
    );
  });

  test(
    'a stale Japanese ASMR search response cannot replace a newer query',
    () async {
      final firstResponse = Completer<http.Response>();
      final firstSent = Completer<void>();
      final controller = controllerFor((request) async {
        final query = request.url.queryParameters['s'];
        if (query == 'first') {
          firstSent.complete();
          return firstResponse.future;
        }
        if (query == 'second') {
          return _html(_archive([_card('122', 'Second result')]));
        }
        if (request.url.path == '/tags/') return _html(_directory);
        return _html(_archive([_card('120', 'Home result')]));
      });

      await controller.loadFeed();
      final firstSearch = controller.search('first');
      await firstSent.future;
      await controller.search('second');

      expect(controller.results.map((work) => work.sourceId), ['122']);
      firstResponse.complete(_html(_archive([_card('121', 'First result')])));
      await firstSearch;
      expect(controller.results.map((work) => work.sourceId), ['122']);
    },
  );

  test('the next archive page localizes its newly seen CVs', () async {
    await works.upsertCatalogTermCatalog(
      sourceKey: 'asmr-one',
      termsByKind: const {
        CatalogTermKind.circle: [],
        CatalogTermKind.tag: [
          CatalogTermRecord(
            sourceKey: 'asmr-one',
            kind: CatalogTermKind.tag,
            sourceTermId: 'category-healing',
            names: [
              CatalogTermName(locale: 'en', value: 'Healing'),
              CatalogTermName(locale: 'ja', value: '癒し'),
              CatalogTermName(locale: 'zh-Hans', value: '治愈'),
            ],
          ),
        ],
        CatalogTermKind.voiceActor: [
          CatalogTermRecord(
            sourceKey: 'asmr-one',
            kind: CatalogTermKind.voiceActor,
            sourceTermId: 'cv-92',
            names: [
              CatalogTermName(locale: 'en', value: 'Voice Three'),
              CatalogTermName(locale: 'ja', value: '声優三'),
            ],
          ),
        ],
      },
    );
    final controller = controllerFor((request) async {
      return switch (request.url.path) {
        '/' => _html(_archive([_card('91', 'First work')], next: '/page/2/')),
        '/tags/' => _html(_directory),
        '/page/2/' => _html(
          _archive([
            '''
<li class="site-archive-post post-92">
  <h2 class="entry-title"><a href="/92/">Second work</a></h2>
  <p class="entry-tagline"><a href="/category/healing/">Healing</a></p>
  <p><strong>CV:</strong> Voice One, Voice Two, Voice Three</p>
</li>
''',
          ]),
        ),
        _ => fail('Unexpected request ${request.url.path}'),
      };
    });
    await controller.loadFeed();
    await controller.japaneseAsmr!.prepareCardTags(allowNetwork: true);
    await controller.loadMore();

    final nextCard = controller.results.singleWhere(
      (work) => work.sourceId == '92',
    );
    final metadata = jsonDecode(nextCard.metadataJson!) as Map<String, dynamic>;
    expect(metadata['cv'], ['Voice One', 'Voice Two', '声優三']);
    expect(metadata['categories'], ['治愈']);
  });

  test(
    'a CF refresh keeps cached pages usable without requesting more HTML',
    () async {
      final second = japaneseAsmrHomeUri.resolve('/page/2/');
      final third = japaneseAsmrHomeUri.resolve('/page/3/');
      await cache.writePage(
        japaneseAsmrHomeUri,
        JapaneseAsmrPage(
          items: const [JapaneseAsmrEntry(postId: '51', title: 'Cached item')],
          nextPage: second,
        ),
      );
      await cache.writePage(
        second,
        JapaneseAsmrPage(
          items: const [JapaneseAsmrEntry(postId: '52', title: 'Cached next')],
          nextPage: third,
        ),
      );
      final sent = Completer<void>();
      final reply = Completer<http.Response>();
      final requests = <Uri>[];
      final controller = controllerFor((request) {
        requests.add(request.url);
        sent.complete();
        return reply.future;
      });

      final refreshing = controller.refreshHomePage(DiscoverHomePage.warehouse);
      await sent.future;
      expect(controller.results.single.title, 'Cached item');
      reply.complete(
        http.Response('', 403, headers: {'cf-mitigated': 'challenge'}),
      );
      await refreshing;
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: false);
      expect(controller.japaneseNotice, contains('自动验证未完成'));
      expect(controller.japaneseNotice, contains('缓存'));
      expect(controller.results.single.title, 'Cached item');

      await controller.loadMore();
      expect(controller.results.map((card) => card.title), [
        'Cached item',
        'Cached next',
      ]);
      await controller.loadMore();
      expect(controller.hasNextPage, isFalse);
      expect(requests, [japaneseAsmrHomeUri]);
      expect(
        (await cache.readPage(japaneseAsmrHomeUri))!.value.items.single.postId,
        '51',
      );
    },
  );

  test(
    'retry resumes the challenged next page without reloading page one',
    () async {
      final requests = <String>[];
      var pageTwoAttempts = 0;
      final controller = controllerFor((request) async {
        requests.add(request.url.path);
        return switch (request.url.path) {
          '/' => _html(_archive([_card('51', 'First')], next: '/page/2/')),
          '/page/2/' when pageTwoAttempts++ == 0 => http.Response(
            '',
            403,
            headers: {'cf-mitigated': 'challenge'},
          ),
          '/page/2/' => _html(_archive([_card('52', 'Second')])),
          '/tags/' => _html(_directory),
          _ => fail('Unexpected request ${request.url.path}'),
        };
      });

      await controller.loadFeed();
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: true);
      await controller.loadMore();
      expect(controller.results.map((card) => card.sourceId), ['51']);
      expect(controller.japaneseNotice, contains('自动验证未完成'));
      expect(controller.hasNextPage, isFalse);
      await controller.loadMore();
      expect(pageTwoAttempts, 1, reason: 'Auto-preload must remain paused');

      await controller.retryAction!();
      expect(
        requests,
        unorderedEquals(['/', '/tags/', '/page/2/', '/page/2/']),
      );
      expect(controller.results.map((card) => card.sourceId), ['51', '52']);
      expect(controller.japaneseNotice, isNull);
    },
  );

  for (final keepsCursor in [true, false]) {
    test('retry replaces the displayed cached page with '
        '${keepsCursor ? 'the same' : 'a new'} continuation', () async {
      await cache.writePage(
        japaneseAsmrHomeUri.resolve('/page/2/'),
        JapaneseAsmrPage(
          items: const [
            JapaneseAsmrEntry(postId: '52', title: 'Cached second page'),
          ],
          nextPage: japaneseAsmrHomeUri.resolve('/page/3/'),
        ),
      );
      await cache.writePage(
        japaneseAsmrHomeUri.resolve('/page/3/'),
        const JapaneseAsmrPage(
          items: [JapaneseAsmrEntry(postId: '53', title: 'Cached third page')],
        ),
      );
      await database.database.update(
        'japanese_asmr_cache_v1',
        {'stored_at': 0},
        where: 'kind = ? AND cache_key = ?',
        whereArgs: ['page', 'https://japaneseasmr.com/page/2/'],
      );

      final requestedPages = <String>[];
      var pageTwoAttempts = 0;
      final controller = controllerFor((request) async {
        if (request.url.path != '/tags/') requestedPages.add(request.url.path);
        return switch (request.url.path) {
          '/' => _html(_archive([_card('51', 'First')], next: '/page/2/')),
          '/page/2/' when pageTwoAttempts++ == 0 => http.Response(
            '',
            403,
            headers: {'cf-mitigated': 'challenge'},
          ),
          '/page/2/' => _html(
            _archive([
              _card('54', 'Fresh second page'),
            ], next: keepsCursor ? '/page/3/' : '/page/4/'),
          ),
          '/page/4/' => _html(_archive([_card('55', 'New continuation')])),
          '/tags/' => _html(_directory),
          _ => fail('Unexpected request ${request.url.path}'),
        };
      });

      await controller.loadFeed();
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: true);
      await controller.loadMore();
      await controller.loadMore();
      expect(controller.results.map((card) => card.sourceId), [
        '51',
        '52',
        '53',
      ]);
      expect(controller.japaneseNotice, contains('自动验证未完成'));

      await controller.retryAction!();
      expect(controller.results.map((card) => card.sourceId), [
        '51',
        '54',
        if (keepsCursor) '53',
      ]);
      expect(controller.japaneseNotice, isNull);
      expect(controller.hasNextPage, !keepsCursor);

      if (!keepsCursor) {
        await controller.loadMore();
        expect(controller.results.map((card) => card.sourceId), [
          '51',
          '54',
          '55',
        ]);
      }
      expect(requestedPages, [
        '/',
        '/page/2/',
        '/page/2/',
        if (!keepsCursor) '/page/4/',
      ]);
    });
  }

  test(
    'a cached tag directory is usable while the first page refresh is pending',
    () async {
      await cache.writeTagDirectory(const [
        JapaneseAsmrTag(slug: 'whispering', label: 'Whispering 【ささやき】'),
      ]);
      await cache.writePage(
        japaneseAsmrHomeUri,
        const JapaneseAsmrPage(
          items: [
            JapaneseAsmrEntry(
              postId: '51',
              title: 'Cached item',
              archiveTagTokens: ['whispering'],
            ),
          ],
        ),
      );
      final reply = Completer<http.Response>();
      final sent = Completer<void>();
      final controller = controllerFor((request) {
        expect(request.url.path, '/');
        sent.complete();
        return reply.future;
      });

      final refreshing = controller.refreshHomePage(DiscoverHomePage.warehouse);
      addTearDown(() async {
        if (!reply.isCompleted) {
          reply.complete(_html(_archive([_card('52', 'New')])));
        }
        await refreshing;
      });
      await sent.future;
      await controller.japaneseAsmr!.prepareCardTags(allowNetwork: false);
      await Future<void>.delayed(Duration.zero);
      expect(controller.results.single.tags, ['ささやき']);

      reply.complete(_html(_archive([_card('52', 'New')])));
      await refreshing;
      expect(controller.results.single.tags, ['ささやき']);
    },
  );

  test(
    'detail opening localizes tags without guessing numeric aliases',
    () async {
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: const {
          CatalogTermKind.circle: [],
          CatalogTermKind.voiceActor: [],
          CatalogTermKind.tag: [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: '209',
              names: [
                CatalogTermName(locale: 'ja', value: 'ささやき'),
                CatalogTermName(locale: 'zh-Hans', value: '耳语'),
              ],
            ),
          ],
        },
      );
      final requests = <String>[];
      final controller = controllerFor((request) async {
        requests.add(request.url.path);
        return switch (request.url.path) {
          '/' => _html(_archive([_card('46', '夜の部屋 RJ000046')])),
          '/tags/' => _html(_directory),
          '/46/' => _html(_detail),
          _ => fail('Unexpected request ${request.url.path}'),
        };
      });

      await controller.loadFeed();
      final catalog = controller.japaneseAsmr!;
      await catalog.prepareCardTags(allowNetwork: true);
      final card = controller.results.single;
      expect(card.tags, ['耳语']);
      expect(requests, unorderedEquals(['/', '/tags/']));
      expect(await cache.readTagObservations(['8291']), isEmpty);

      final detail = await catalog.refreshDetail(
        controller.japaneseEntryFor(card)!,
      );
      expect(detail.description, contains('静かな部屋。'));
      expect(catalog.displayTags(detail), ['耳语', '癒し']);
      expect(await cache.readTagObservations(['8291']), isEmpty);
      final work = await works.getWork('RJ000046');
      expect(work?.sourceWorks.single.sourceId, '46');
      expect(work?.sourceWorks.single.tracks, isEmpty);
      expect(await works.getWork('RJ46'), isNull);
      expect(
        (await cache.readDetail('46'))?.value.description,
        detail.description,
      );
      expect(requests.where((path) => path == '/46/'), hasLength(1));
    },
  );

  test(
    'detail refresh keeps archive CV tags when detail already has an RJ',
    () async {
      final controller = controllerFor((request) async {
        if (request.url.path == '/tags/') {
          return _html('''
<html><body><div class="site-column-content"><div class="entry-content">
  <div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/voice-one/"><span class="tag-groups-label">Voice One 【声優一】</span></a></span>
    <span class="tag-groups-tag"><a href="/tag/voice-two/"><span class="tag-groups-label">Voice Two 【声優二】</span></a></span>
  </div>
</div></div></body></html>
''');
        }
        expect(request.url.path, '/46/');
        return _html('''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Voice ensemble RJ000046</h1>
<div class="entry-content"><p id="voice_actors">CV: Voice One, Voice Two</p></div>
</div></main></body></html>
''');
      });
      final catalog = controller.japaneseAsmr!;
      const archive = JapaneseAsmrEntry(
        postId: '46',
        title: 'Voice ensemble RJ000046',
        rj: 'RJ000046',
        voiceActors: ['Voice One', 'Voice Two'],
        archiveTagTokens: ['voice-one', 'voice-two'],
      );
      await catalog.prepareCardTags(
        allowNetwork: true,
        voiceActors: archive.voiceActors,
      );

      final detail = await catalog.refreshDetail(archive);

      expect(detail.rj, 'RJ000046');
      expect(detail.archiveTagTokens, archive.archiveTagTokens);
      expect(catalog.displayVoiceActors(detail), ['声優一', '声優二']);
    },
  );

  test(
    'detail refresh uses the archive RJ when the detail page omits it',
    () async {
      final controller = controllerFor((request) async {
        expect(request.url.path, '/46/');
        return _html('''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋</h1>
<div class="entry-content"><p>作品紹介</p>
<section class="c-productContent"><img src="/wp-content/uploads/story-image.jpg"></section>
</div>
</div></main></body></html>
''');
      });
      final catalog = controller.japaneseAsmr!;
      const archive = JapaneseAsmrEntry(
        postId: '46',
        title: '夜の部屋 RJ000046',
        rj: 'RJ000046',
      );

      final detail = await catalog.refreshDetail(archive);

      expect(detail.rj, 'RJ000046');
      expect(detail.descriptionImages, [
        'https://japaneseasmr.com/wp-content/uploads/story-image.jpg',
      ]);
      expect((await cache.readDetail('46'))?.value.rj, 'RJ000046');
      final work = await works.getWork('RJ000046');
      expect(work?.sourceWorks.single.sourceId, '46');
    },
  );

  test(
    'cached detail restores the archive RJ when legacy cache omitted it',
    () async {
      await cache.writeDetail(
        const JapaneseAsmrEntry(postId: '46', title: '夜の部屋'),
      );
      final catalog = controllerFor(
        (_) async => fail('A cached detail must not need the network'),
      ).japaneseAsmr!;
      const archive = JapaneseAsmrEntry(
        postId: '46',
        title: '夜の部屋 RJ000046',
        rj: 'RJ000046',
      );

      final cached = await catalog.readDetail(archive);

      expect(cached?.rj, 'RJ000046');
    },
  );

  test('detail refresh never uses the archive RJ when detail RJ evidence conflicts', () async {
    final controller = controllerFor((request) async {
      expect(request.url.path, '/46/');
      return _html('''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content"><!-- rjcode='RJ000999' --><p>作品紹介</p></div>
</div></main></body></html>
''');
    });
    const archive = JapaneseAsmrEntry(
      postId: '46',
      title: '夜の部屋 RJ000046',
      rj: 'RJ000046',
    );

    final detail = await controller.japaneseAsmr!.refreshDetail(archive);

    expect(detail.rj, isNull);
    expect(await works.getWork('RJ000046'), isNull);
    expect(await works.getWork('RJ000999'), isNull);
  });

  test(
    'detail refresh imports one audio track with unique chapter markers',
    () async {
      const detailWithPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <div id="select-id" class="select-class">
    <p class="select-p">
      <a id="player-1" class="select-a active">Player 1</a>
      <a id="player-2" class="select-a">Player 2</a>
      <a id="download-1" class="select-a">Download</a>
    </p>
  </div>
  <section class="cleanPlayer" id="cleanp_audio">
    <video preload="metadata"><source src="https://v.weeab0o.xyz/fixture-track.m3u8"></video>
  </section>
  <section class="audio_main" id="audioplayer">
    <audio id="audio" src="https://v.weeab0o.xyz/fixture-track.m3u8"></audio>
  </section>
  <table id="basic-chapter-playlist">
    <tr><td><a data-track-title="Intro" data-value="0" href="#">0:00</a></td></tr>
    <tr><td><a data-track-title="Track 1" data-value="325" href="#">5:25</a></td></tr>
  </table>
  <table id="plyr-chapter-playlist">
    <tr><td><a data-track-title="Intro" data-value="0" href="#">0:00</a></td></tr>
    <tr><td><a data-track-title="Track 1" data-value="325" href="#">5:25</a></td></tr>
  </table>
  <p><strong>Tags:</strong> <a href="/tag/whispering/" rel="tag">Whispering</a></p>
</div></div></main></body></html>
''';
      final requests = <String>[];
      final controller = controllerFor((request) async {
        requests.add(request.url.path);
        return switch (request.url.path) {
          '/46/' => _html(detailWithPlayer),
          _ => fail('Unexpected request ${request.url.path}'),
        };
      });
      const archive = JapaneseAsmrEntry(postId: '46', title: 'Night RJ000046');
      final detail = await controller.japaneseAsmr!.refreshDetail(archive);

      expect(detail.audioUrl, 'https://v.weeab0o.xyz/fixture-track.m3u8');
      expect(detail.chapters.map((chapter) => (chapter.title, chapter.start)), [
        ('Intro', Duration.zero),
        ('Track 1', const Duration(seconds: 325)),
      ]);
      final work = await works.getWork('RJ000046');
      final tracks = work!.sourceWorks.single.tracks;
      expect(tracks, hasLength(1));
      expect(tracks.single.trackKey, 'main-audio');
      expect(tracks.single.type, 'audio');
      expect(tracks.single.streamUrl, detail.audioUrl);
      expect(jsonDecode(tracks.single.extraJson!), {
        'chapters': [
          {'title': 'Intro', 'startMilliseconds': 0},
          {'title': 'Track 1', 'startMilliseconds': 325000},
        ],
      });
      final cached = await controller.japaneseAsmr!.readDetail(archive);
      expect(cached?.audioUrl, detail.audioUrl);
      expect(cached?.chapters.map((chapter) => chapter.start.inSeconds), [
        0,
        325,
      ]);
      expect(
        controller.japaneseAsmr!
            .sourceForDetail(
              const JapaneseAsmrEntry(
                postId: 'no-rj',
                title: 'Unlinked',
                audioUrl: 'https://v.weeab0o.xyz/unlinked.m3u8',
              ),
            )
            .tracks,
        hasLength(1),
      );
      expect(
        controller.japaneseAsmr!
            .sourceForDetail(
              const JapaneseAsmrEntry(
                postId: 'no-rj',
                title: 'Unlinked',
                audioUrl: 'https://v.weeab0o.xyz/unlinked.m3u8',
              ),
            )
            .rj,
        isEmpty,
      );
      expect(requests, ['/46/']);
    },
  );

  test(
    'detail refresh keeps cached duration for the same HLS audio URL',
    () async {
      const detailWithPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Night RJ000046</h1>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
''';
      final playlistRequests = <Uri>[];
      final controller = controllerFor((request) async {
        if (request.url.path == '/46/') return _html(detailWithPlayer);
        if (request.url.path == '/audio/main.m3u8') {
          playlistRequests.add(request.url);
          return http.Response(
            '#EXTM3U\n#EXTINF:12.5,\nsegment.ts\n#EXT-X-ENDLIST\n',
            200,
          );
        }
        throw StateError('Unexpected Japanese ASMR request: ${request.url}');
      });
      const archive = JapaneseAsmrEntry(postId: '46', title: 'Night RJ000046');
      final catalog = controller.japaneseAsmr!;

      final firstDetail = await catalog.refreshDetail(archive);
      final duration = await catalog.resolveAudioDuration(firstDetail);
      final refreshedDetail = await catalog.refreshDetail(archive);

      expect(duration, const Duration(milliseconds: 12500));
      expect(refreshedDetail.duration, duration);
      expect(playlistRequests, [
        Uri.parse('https://v.weeab0o.xyz/audio/main.m3u8'),
      ]);
    },
  );

  test('detail refresh replaces stale metadata and tags when source fields disappear', () async {
    const detailWithMetadata = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <div class="c-productContent"><p>旧简介</p><img src="/story-image.jpg"></div>
  <p id="voice_actors">CV: Sakura Tange</p>
  <p><a href="/tag/old-tag/" rel="tag">Old Tag</a></p>
</div>
<div class="entry-tagline"><a href="/category/rating/extreme/">Extreme</a></div>
</div></main></body></html>
''';
    const detailWithoutMetadata = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content"><p>普通の本文</p></div>
</div></main></body></html>
''';
    var body = detailWithMetadata;
    final controller = controllerFor((request) async {
      expect(request.url.path, '/46/');
      return _html(body);
    });
    const archive = JapaneseAsmrEntry(postId: '46', title: '夜の部屋 RJ000046');
    final catalog = controller.japaneseAsmr!;

    await catalog.refreshDetail(archive);
    final initialWork = (await works.getWork('RJ000046'))!;
    final initialMetadata = jsonDecode(
      initialWork.sourceWorks.single.metadataJson!,
    ) as Map<String, dynamic>;
    expect(initialMetadata['description'], '旧简介');
    expect(initialMetadata['descriptionImages'], [
      'https://japaneseasmr.com/story-image.jpg',
    ]);
    expect(initialMetadata['cv'], ['Sakura Tange']);
    expect(initialWork.sourceWorks.single.tags, isNotEmpty);

    body = detailWithoutMetadata;
    await catalog.refreshDetail(archive);

    final refreshedSource = (await works.getWork('RJ000046'))!
        .sourceWorks
        .single;
    expect(refreshedSource.tags, isEmpty);
    expect(jsonDecode(refreshedSource.metadataJson!), {
      'description': null,
      'descriptionImages': [],
    });
  });

  test(
    'detail refresh clears stale Japanese ASMR audio when media disappears',
    () async {
      const detailWithPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/fixture-track.mp3"></video>
  </section>
</div></div></main></body></html>
''';
      const detailWithoutPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content"><p>作品简介</p></div>
</div></main></body></html>
''';
      var body = detailWithPlayer;
      final controller = controllerFor((request) async {
        expect(request.url.path, '/46/');
        return _html(body);
      });
      const archive = JapaneseAsmrEntry(postId: '46', title: '夜の部屋 RJ000046');

      await controller.japaneseAsmr!.refreshDetail(archive);
      expect(
        (await works.getWork('RJ000046'))!.sourceWorks.single.tracks,
        hasLength(1),
      );

      body = detailWithoutPlayer;
      final refreshed = await controller.japaneseAsmr!.refreshDetail(archive);

      expect(refreshed.audioUrl, isNull);
      expect(
        (await works.getWork('RJ000046'))!.sourceWorks.single.tracks,
        isEmpty,
      );
    },
  );

  test(
    'detail refresh clears a cached duration when its HLS audio disappears',
    () async {
      var body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Night RJ000046</h1>
<div class="entry-content">
  <section class="cleanPlayer" id="cleanp_audio">
    <video><source src="https://v.weeab0o.xyz/audio/main.m3u8"></video>
  </section>
</div></div></main></body></html>
''';
      final controller = controllerFor((request) async {
        if (request.url.path == '/46/') return _html(body);
        if (request.url.path == '/audio/main.m3u8') {
          return http.Response(
            '#EXTM3U\n#EXTINF:12.5,\nsegment.ts\n#EXT-X-ENDLIST\n',
            200,
          );
        }
        throw StateError('Unexpected Japanese ASMR request: ${request.url}');
      });
      const archive = JapaneseAsmrEntry(
        postId: '46',
        title: 'Night RJ000046',
        rj: 'RJ000046',
      );
      final catalog = controller.japaneseAsmr!;

      final initial = await catalog.refreshDetail(archive);
      expect(
        await catalog.resolveAudioDuration(initial),
        const Duration(milliseconds: 12500),
      );
      expect(
        (await works.getWork('RJ000046'))!.sourceWorks.single.duration,
        const Duration(milliseconds: 12500),
      );

      body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">Night RJ000046</h1>
<div class="entry-content"><p>Audio removed</p></div>
</div></main></body></html>
''';
      final refreshed = await catalog.refreshDetail(archive);

      expect(refreshed.duration, isNull);
      expect(
        (await works.getWork('RJ000046'))!.sourceWorks.single.duration,
        isNull,
      );
    },
  );

  test('detail refresh preserves tracks when a player exposes an unresolved blob URL', () async {
    const detailWithPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <section class="audio_main" id="audioplayer">
    <audio src="https://v.weeab0o.xyz/fixture-track.mp3"></audio>
  </section>
</div></div></main></body></html>
''';
    const detailWithBlobPlayer = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <section class="audio_main" id="audioplayer">
    <audio src="blob:https://japaneseasmr.com/opaque-player-url"></audio>
  </section>
</div></div></main></body></html>
''';
    var body = detailWithPlayer;
    final controller = controllerFor((request) async {
      expect(request.url.path, '/46/');
      return _html(body);
    });
    const archive = JapaneseAsmrEntry(postId: '46', title: '夜の部屋 RJ000046');
    final catalog = controller.japaneseAsmr!;

    await catalog.refreshDetail(archive);
    body = detailWithBlobPlayer;
    final refreshed = await catalog.refreshDetail(archive);

    expect(refreshed.audioUrl, isNull);
    expect(refreshed.hasUnresolvedAudioSource, isTrue);
    final tracks = (await works.getWork('RJ000046'))!.sourceWorks.single.tracks;
    expect(tracks, hasLength(1));
    expect(tracks.single.streamUrl, 'https://v.weeab0o.xyz/fixture-track.mp3');
  });

  test(
    'multiline detail CVs are localized and preserved in both caches',
    () async {
      const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/47/"></head>
<body><main class="site-main"><div class="site-column-content">
  <h1 class="page-title">Ensemble RJ000047</h1>
  <div class="entry-content">
    <p id="voice_actors">CV: <span>Sakura Tange</span><br><span>Korisu</span>、Voice Three; Voice Four</p>
    <p><strong>Tags:</strong>
      <a href="/tag/voice-three/" rel="tag">Voice Three 【声優三】</a>
      <a href="/tag/korisu/" rel="tag">Korisu 【こりす】</a>
      <a href="/tag/sakura-tange/" rel="tag">Sakura Tange 【丹下桜】</a>
      <a href="/tag/other/" rel="tag">Other Tag 【他のタグ】</a>
    </p>
  </div>
</div></main></body></html>
''';
      const archive = JapaneseAsmrEntry(postId: '47', title: 'Ensemble');
      final catalog = controllerFor((request) async {
        expect(request.url.path, '/47/');
        return _html(body);
      }).japaneseAsmr!;
      const sourceNames = [
        'Sakura Tange',
        'Korisu',
        'Voice Three',
        'Voice Four',
      ];
      const displayNames = ['丹下桜', 'こりす', '声優三', 'Voice Four'];

      final detail = await catalog.refreshDetail(archive);
      expect(detail.voiceActors, sourceNames);

      final storedWork = await works.getWork('RJ000047');
      final storedMetadata = jsonDecode(
        storedWork!.sourceWorks.single.metadataJson!,
      ) as Map<String, dynamic>;
      expect(storedMetadata['cv'], displayNames);
      expect(storedMetadata['cvSource'], sourceNames);

      final offlineCatalog = controllerFor(
        (_) async => fail('Cached detail must not need the network'),
      ).japaneseAsmr!;
      final cached = await offlineCatalog.readDetail(archive);
      expect(cached?.voiceActors, sourceNames);
      expect(offlineCatalog.displayVoiceActors(cached!), displayNames);
    },
  );

  test(
    'detail refresh removes a Chinese mapping that is now ambiguous',
    () async {
      Future<void> putTag(String id, String chinese) =>
          works.upsertCatalogTermCatalog(
            sourceKey: 'asmr-one',
            termsByKind: {
              CatalogTermKind.circle: [],
              CatalogTermKind.voiceActor: [],
              CatalogTermKind.tag: [
                CatalogTermRecord(
                  sourceKey: 'asmr-one',
                  kind: CatalogTermKind.tag,
                  sourceTermId: id,
                  names: [
                    const CatalogTermName(locale: 'ja', value: 'ささやき'),
                    CatalogTermName(locale: 'zh-Hans', value: chinese),
                  ],
                ),
              ],
            },
          );
      await putTag('209', '耳语');
      final controller = controllerFor((request) async {
        expect(request.url.path, '/46/');
        return _html(_detail);
      });
      final catalog = controller.japaneseAsmr!;
      const archive = JapaneseAsmrEntry(postId: '46', title: 'Night');
      final detail = await catalog.refreshDetail(archive);
      expect(catalog.displayTags(detail), ['耳语', '癒し']);

      await putTag('210', '低语');
      expect(await cache.loadChineseTagNames(['ささやき']), isEmpty);
      final refreshed = await catalog.refreshDetail(archive);
      expect(catalog.displayTags(refreshed), ['ささやき', '癒し']);
    },
  );
}

http.Response _html(String html) => http.Response.bytes(
  utf8.encode(html),
  200,
  headers: {'content-type': 'text/html; charset=UTF-8'},
);

String _archive(List<String> rows, {String? next}) =>
    '''
<html><body><main class="site-main"><div class="site-column-content">
<ul class="site-archive-posts">${rows.join()}</ul>
${next == null ? '' : '<nav class="navigation pagination"><a class="next page-numbers" href="$next">Next</a></nav>'}
</div></main></body></html>
''';

String _card(String id, String title) =>
    '''
<li class="site-archive-post post-$id tag-whispering tag-8291">
  <h2 class="entry-title"><a rel="bookmark" href="/$id/">$title</a></h2>
</li>
''';

const _directory = '''
<html><body><div class="site-column-content"><div class="entry-content">
  <div class="tag-groups-cloud">
    <span class="tag-groups-tag"><a href="/tag/whispering/"><span class="tag-groups-label">Whispering 【ささやき】</span></a></span>
  </div>
</div></div></body></html>
''';

const _detail = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/46/"></head>
<body class="single-post"><main class="site-main"><div class="site-column-content">
<h1 class="page-title">夜の部屋 RJ000046</h1>
<div class="entry-content">
  <section class="c-productContent"><h3 class="headline__title">STORY</h3><p>静かな部屋。</p></section>
  <p><strong>Tags:</strong> <a href="/tag/whispering/" rel="tag">Whispering 【ささやき】</a>
  <a href="/tag/%e7%99%92%e3%81%97/" rel="tag">癒し</a></p>
</div></div></main></body></html>
''';
