import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/features/discover/discover_controller.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/domain/catalog_filters.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _BlockingCardHydrationRepository extends WorkRepository {
  _BlockingCardHydrationRepository({required super.database});

  final hydrationStarted = Completer<void>();
  final releaseHydration = Completer<void>();
  final hydrationFinished = Completer<void>();
  bool _blockNextHydration = false;

  void blockNextHydration() => _blockNextHydration = true;

  @override
  Future<Map<(String, String), SourceWork>> upsertAndGetCachedSourceWorks(
    Iterable<SourceWork> sourceWorks,
  ) async {
    final items = sourceWorks.toList(growable: false);
    if (!_blockNextHydration) {
      return super.upsertAndGetCachedSourceWorks(items);
    }
    _blockNextHydration = false;
    hydrationStarted.complete();
    await releaseHydration.future;
    final result = await super.upsertAndGetCachedSourceWorks(items);
    hydrationFinished.complete();
    return result;
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase database;
  late WorkRepository works;

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    works = WorkRepository(database: database);
  });

  tearDown(() => database.close());

  test('unavailable Japanese ASMR never falls through to Eara', () async {
    final requests = <Uri>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response('{"items":[]}', 200);
        }),
      ),
      works: works,
    )..selectedSource = 'japanese-asmr';
    addTearDown(controller.dispose);

    await controller.loadFeed();
    expect(requests, isEmpty);
    expect(controller.error, isNotNull);
  });

  test('cross-source lookup resolves only an exact ASMR.ONE RJ', () async {
    final requests = <Uri>[];
    final currentSourceRequests = <Uri>[];
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          currentSourceRequests.add(request.url);
          return http.Response('{"items":[]}', 200);
        }),
      ),
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          requests.add(request.url);
          return switch (request.url.path) {
            '/api/search/RJ000777' => http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 41,
                    'source_id': 'RJ000778',
                    'title': 'A nearby but different work',
                  },
                  {
                    'id': 42,
                    'source_id': 'RJ000777',
                    'title': 'Exact ASMR.ONE edition',
                    'mainCoverUrl': 'https://covers.test/42.jpg',
                  },
                ],
                'pagination': {'currentPage': 1, 'pageSize': 20},
              }),
              200,
            ),
            '/api/tracks/42' => http.Response('[]', 200),
            '/api/work/42' => http.Response(
              '{"id":42,"source_id":"RJ000777",'
              '"title":"Exact ASMR.ONE edition",'
              '"mainCoverUrl":"https://covers.test/42.jpg"}',
              200,
            ),
            _ => throw StateError('Unexpected ASMR.ONE request ${request.url}'),
          };
        }),
      ),
    );
    addTearDown(controller.dispose);

    final match = await controller.findAsmrOneWorkByRj('rj000777');

    expect(match?.sourceKey, 'asmr-one');
    expect(match?.sourceId, '42');
    expect(match?.rj, 'RJ000777');
    expect(requests.map((uri) => uri.path), [
      '/api/search/RJ000777',
      '/api/tracks/42',
      '/api/work/42',
    ]);
    expect(currentSourceRequests, isEmpty);
    final stored = await works.getWorkSummary('RJ000777');
    expect(stored?.sourceWorks.map((source) => source.sourceKey), ['asmr-one']);
  });

  test('feed cards reuse the complete cached card object', () async {
    await works.upsertSourceWork(
      SourceWork(
        sourceKey: 'eara',
        sourceId: 'cached',
        rj: 'RJ000042',
        title: 'Old cached title',
        coverUrl: 'https://covers.test/card.jpg',
        thumbnailBytes: Uint8List.fromList([2, 4, 6, 8]),
        metadataJson:
            '{"circle":"Quiet Circle","language_editions":'
            '[{"lang":"CHI_HANS","workno":"RJ000042"}]}',
        tags: const ['Rain', 'Whispers'],
        duration: const Duration(minutes: 4),
      ),
    );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient(
          (_) async => http.Response(
            '{"items":[{"id":"cached","rj":"RJ000042",'
            '"title":"Fresh title","cover_url":"https://covers.test/card.jpg"}],'
            '"total":1,"limit":20,"offset":0}',
            200,
          ),
        ),
      ),
      works: works,
    );

    await controller.loadFeed();

    expect(controller.results.single.title, 'Fresh title');
    expect(controller.results.single.thumbnailBytes, [2, 4, 6, 8]);
    expect(controller.results.single.tags, ['Rain', 'Whispers']);
    expect(controller.results.single.duration, const Duration(minutes: 4));
    expect(controller.results.single.metadataJson, contains('Quiet Circle'));
    expect(
      controller.results.single.metadataJson,
      contains('language_editions'),
    );
    controller.dispose();
  });

  test(
    'feed cards are fully persisted when initial loading completes',
    () async {
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient(
            (_) async => http.Response(
              '{"items":[{"id":"whole-card","rj":"RJ000043",'
              '"title":"Whole card","cover_url":"/covers/whole.jpg",'
              '"tags":["Rain"],"duration_seconds":120}],'
              '"total":1,"limit":20,"offset":0}',
              200,
            ),
          ),
        ),
        works: works,
      );

      await controller.loadFeed();

      final stored = (await works.getWork('RJ000043'))!.sourceWorks.single;
      expect(stored.sourceId, 'whole-card');
      expect(stored.title, 'Whole card');
      expect(stored.coverUrl, 'https://backend.test/covers/whole.jpg');
      expect(stored.tags, ['Rain']);
      expect(stored.duration, const Duration(minutes: 2));
      expect(
        WorkCardMetadata.fromSourceWork(controller.results.single)
            .valueFor(CardTagCategory.duration),
        '2min',
      );
      expect(stored.thumbnailBytes, isNull);
      controller.dispose();
    },
  );

  test(
    'visible Eara cards load complete track duration and persist it',
    () async {
      final requests = <Uri>[];
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((request) async {
            requests.add(request.url);
            if (request.url.path == '/api/jp-asmr/tracks') {
              return http.Response(
                '[{"id":"folder","type":"folder","children":['
                '{"id":"voice-a","title":"Voice A.mp3","type":"audio",'
                '"duration_seconds":120},'
                '{"id":"voice-b","title":"Voice B.mp3","type":"audio",'
                '"duration_seconds":30}]}]',
                200,
              );
            }
            return http.Response(
              '{"items":[{"id":"eara-duration","rj":"RJ000047",'
              '"title":"Duration source"}],"total":1,"limit":20,"offset":0}',
              200,
            );
          }),
        ),
        works: works,
      );
      addTearDown(controller.dispose);

      await controller.loadFeed();
      final card = controller.results.single;
      final firstLoad = controller.ensureEaraCardDuration(card);
      final duplicateLoad = controller.ensureEaraCardDuration(card);

      expect(identical(firstLoad, duplicateLoad), isTrue);
      await Future.wait([firstLoad, duplicateLoad]);

      expect(
        requests.where((uri) => uri.path == '/api/jp-asmr/tracks'),
        hasLength(1),
      );
      expect(controller.results.single.duration, const Duration(seconds: 150));
      expect(
        WorkCardMetadata.fromSourceWork(controller.results.single)
            .valueFor(CardTagCategory.duration),
        '3min',
      );
      final stored = (await works.getWork('RJ000047'))!.sourceWorks.single;
      expect(stored.duration, const Duration(seconds: 150));

      await controller.loadFeed();
      expect(controller.results.single.duration, const Duration(seconds: 150));
    },
  );

  test(
    'visible Eara cards omit duration when any audio track duration is missing',
    () async {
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
                '{"id":"voice-b","title":"Voice B.mp3","type":"audio"}]',
                200,
              );
            }
            return http.Response(
              '{"items":[{"id":"eara-partial","rj":"RJ000048",'
              '"title":"Partial duration source"}],'
              '"total":1,"limit":20,"offset":0}',
              200,
            );
          }),
        ),
        works: works,
      );
      addTearDown(controller.dispose);

      await controller.loadFeed();
      await controller.ensureEaraCardDuration(controller.results.single);
      await controller.ensureEaraCardDuration(controller.results.single);

      expect(trackRequests, 1);
      expect(controller.results.single.duration, isNull);
      final stored = (await works.getWork('RJ000048'))!.sourceWorks.single;
      expect(stored.duration, isNull);
    },
  );

  test(
    'Eara card duration requests are limited to two concurrent requests',
    () async {
      final responses = List.generate(3, (_) => Completer<http.Response>());
      var trackRequests = 0;
      var activeTrackRequests = 0;
      var maxActiveTrackRequests = 0;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((request) async {
            if (request.url.path == '/api/jp-asmr/tracks') {
              final index = trackRequests++;
              activeTrackRequests++;
              if (activeTrackRequests > maxActiveTrackRequests) {
                maxActiveTrackRequests = activeTrackRequests;
              }
              final response = await responses[index].future;
              activeTrackRequests--;
              return response;
            }
            return http.Response(
              '{"items":['
              '{"id":"eara-one","rj":"RJ000051","title":"One"},'
              '{"id":"eara-two","rj":"RJ000052","title":"Two"},'
              '{"id":"eara-three","rj":"RJ000053","title":"Three"}'
              '],"total":3,"limit":20,"offset":0}',
              200,
            );
          }),
        ),
        works: works,
      );
      addTearDown(controller.dispose);

      await controller.loadFeed();
      final loads = controller.results
          .map(controller.ensureEaraCardDuration)
          .toList(growable: false);

      await _waitUntil(() => trackRequests == 2);
      expect(maxActiveTrackRequests, 2);
      responses[0].complete(
        http.Response(
          '[{"id":"voice-1","title":"Voice.mp3","type":"audio",'
          '"duration_seconds":60}]',
          200,
        ),
      );
      await _waitUntil(() => trackRequests == 3);
      expect(maxActiveTrackRequests, 2);
      responses[1].complete(
        http.Response(
          '[{"id":"voice-2","title":"Voice.mp3","type":"audio",'
          '"duration_seconds":60}]',
          200,
        ),
      );
      responses[2].complete(
        http.Response(
          '[{"id":"voice-3","title":"Voice.mp3","type":"audio",'
          '"duration_seconds":60}]',
          200,
        ),
      );
      await Future.wait(loads);

      expect(trackRequests, 3);
      expect(maxActiveTrackRequests, 2);
      expect(controller.results.map((work) => work.duration), [
        const Duration(minutes: 1),
        const Duration(minutes: 1),
        const Duration(minutes: 1),
      ]);
    },
  );

  test('shows the ASMR.ONE first page while its card cache is busy', () async {
    final repository = _BlockingCardHydrationRepository(database: database);
    await repository.upsertSourceWork(
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '44',
        rj: 'RJ000044',
        title: 'Cached title',
        coverUrl: 'https://covers.test/card.jpg',
        thumbnailBytes: Uint8List.fromList([2, 4, 6, 8]),
        tags: const ['Rain'],
      ),
    );
    repository.blockNextHydration();
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: repository,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient(
          (_) async => http.Response(
            '{"works":[{"id":44,"source_id":"RJ000044","title":"Fresh title",'
            '"mainCoverUrl":"https://covers.test/card.jpg"}],'
            '"pagination":{"currentPage":1,"pageSize":20,"totalCount":1}}',
            200,
          ),
        ),
      ),
    )..selectedSource = 'asmr-one';
    addTearDown(controller.dispose);

    final loading = controller.loadFeed();
    try {
      await repository.hydrationStarted.future.timeout(
        const Duration(seconds: 2),
      );
      expect(controller.results.map((work) => work.title), ['Fresh title']);
      expect(controller.isLoading, isFalse);
    } finally {
      repository.releaseHydration.complete();
      await loading;
      await controller.waitForPendingCardHydrations();
    }

    expect(controller.results.single.thumbnailBytes, [2, 4, 6, 8]);
    expect(controller.results.single.tags, ['Rain']);
    final stored = (await repository.getWork('RJ000044'))!.sourceWorks.single;
    expect(stored.title, 'Fresh title');
    expect(stored.thumbnailBytes, [2, 4, 6, 8]);
  });

  for (final page in [
    DiscoverHomePage.popular,
    DiscoverHomePage.personalized,
  ]) {
    test(
      'shows ${page.name} recommendations while card cache is busy',
      () async {
        final repository = _BlockingCardHydrationRepository(database: database)
          ..blockNextHydration();
        final remote = AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient(
            (_) async => http.Response(
              '{"works":[{"id":45,"source_id":"RJ000045",'
              '"title":"Recommendation","tags":["Rain"]}],'
              '"pagination":{"currentPage":1,"pageSize":20,"totalCount":1}}',
              200,
            ),
          ),
        );
        final settings = AppSettingsController(
          AppSettingsRepository(database: database),
        )..settings = const AppSettings(recommenderUuid: 'recommend-user');
        final account = _account(remote, repository, database)
          ..token = 'session-token';
        final controller = DiscoverController(
          source: EaraRepository(
            backendBaseUri: Uri.parse('https://backend.test'),
            client: MockClient((_) async => http.Response('{"items":[]}', 200)),
          ),
          works: repository,
          asmrOneSource: remote,
          account: account,
          settings: settings,
        )..selectedSource = 'asmr-one';
        addTearDown(() {
          controller.dispose();
          account.dispose();
          settings.dispose();
        });

        final loading = controller.refreshHomePage(page);
        try {
          await repository.hydrationStarted.future.timeout(
            const Duration(seconds: 2),
          );
          final visible = page == DiscoverHomePage.popular
              ? controller.popularWorks
              : controller.personalizedWorks;
          final isLoading = page == DiscoverHomePage.popular
              ? controller.isLoadingPopular
              : controller.isLoadingPersonalized;
          expect(visible.map((work) => work.title), ['Recommendation']);
          expect(isLoading, isFalse);
        } finally {
          repository.releaseHydration.complete();
          await loading;
          await controller.waitForPendingCardHydrations();
        }

        final stored = (await repository.getWork('RJ000045'))!
            .sourceWorks
            .single;
        expect(stored.title, 'Recommendation');
        expect(stored.tags, ['Rain']);
      },
    );
  }

  test('submitting an empty query reloads the first Eara feed page', () async {
    final requests = <Uri>[];
    final source = EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((request) async {
        requests.add(request.url);
        final title = request.url.queryParameters['q']!.isEmpty
            ? 'Latest work'
            : 'Search result';
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'jp-42', 'rj': 'RJ001234', 'title': title},
            ],
            'total': 1,
            'limit': 20,
            'offset': 0,
          }),
          200,
        );
      }),
    );
    final controller = DiscoverController(source: source, works: works);

    await controller.search('rain');
    await controller.search('  ');

    expect(requests, hasLength(2));
    expect(requests.last.queryParameters, {
      'q': '',
      'limit': '20',
      'offset': '0',
      'sort': 'release',
    });
    expect(controller.results.single.title, 'Latest work');
    controller.dispose();
  });

  test(
    'exiting search restores loaded feed pages and pagination progress',
    () async {
      final requestedOffsets = <String?>[];
      final source = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          final query = request.url.queryParameters['q'];
          requestedOffsets.add(request.url.queryParameters['offset']);
          if (query == 'rain') {
            return http.Response(
              '{"items":[{"id":"search-rain","rj":"RJ000900",'
              '"title":"Search result"}],"total":1,"limit":20,"offset":0}',
              200,
            );
          }
          final offset = int.parse(request.url.queryParameters['offset']!);
          final items = [
            for (var index = offset; index < offset + 20; index++)
              {
                'id': 'feed-$index',
                'rj': 'RJ${index.toString().padLeft(6, '0')}',
                'title': 'Feed work $index',
              },
          ];
          return http.Response(
            jsonEncode({
              'items': items,
              'total': 60,
              'limit': 20,
              'offset': offset,
            }),
            200,
          );
        }),
      );
      final controller = DiscoverController(source: source, works: works);

      await controller.loadFeed();
      await controller.loadMore();
      expect(controller.results, hasLength(40));
      expect(controller.hasNextPage, isTrue);

      await controller.search('rain');
      expect(controller.results.single.title, 'Search result');
      await controller.search('');

      expect(controller.query, isEmpty);
      expect(controller.results, hasLength(40));
      expect(controller.results.first.title, 'Feed work 0');
      expect(controller.results.last.title, 'Feed work 39');
      expect(controller.hasNextPage, isTrue);
      expect(requestedOffsets, ['0', '20', '0']);

      await controller.loadMore();
      expect(requestedOffsets, ['0', '20', '0', '40']);
      expect(controller.results, hasLength(60));
      controller.dispose();
      await controller.waitForPendingCardHydrations();
    },
  );

  test(
    'exiting search prevents a pending search from replacing the feed',
    () async {
      final searchStarted = Completer<void>();
      final searchResponse = Completer<http.Response>();
      final controller =
          DiscoverController(
              source: EaraRepository(
                backendBaseUri: Uri.parse('https://backend.test'),
                client: MockClient((request) {
                  if (request.url.queryParameters['q'] == 'rain') {
                    if (!searchStarted.isCompleted) searchStarted.complete();
                    return searchResponse.future;
                  }
                  return Future.value(http.Response('{"items":[]}', 200));
                }),
              ),
              works: works,
            )
            ..results = [
              const SourceWork(
                sourceKey: 'eara',
                sourceId: 'browse-before-search',
                rj: 'RJ000901',
                title: 'Browse before search',
              ),
            ];

      final pendingSearch = controller.search('rain');
      await searchStarted.future;
      await controller.search('');
      searchResponse.complete(
        http.Response(
          '{"items":[{"id":"late-search","rj":"RJ000902",'
          '"title":"Late search result"}],"total":1,"limit":20,"offset":0}',
          200,
        ),
      );
      await pendingSearch;

      expect(controller.query, isEmpty);
      expect(controller.results.single.title, 'Browse before search');
      controller.dispose();
    },
  );

  test(
    'coalesces concurrent feed loads and reuses the cached first page',
    () async {
      final response = Completer<http.Response>();
      var requestCount = 0;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) {
            requestCount++;
            return response.future;
          }),
        ),
        works: works,
      );

      final first = controller.loadFeed();
      final second = controller.loadFeed();
      await Future<void>.delayed(Duration.zero);
      expect(requestCount, 1);

      response.complete(
        http.Response(
          '{"items":[{"id":"cached","rj":"RJ000042","title":"Cached"}],'
          '"total":1,"limit":20,"offset":0}',
          200,
        ),
      );
      await Future.wait([first, second]);
      await controller.loadFeed();

      expect(requestCount, 1);
      expect(controller.results.single.title, 'Cached');
      controller.dispose();
    },
  );

  test(
    'reloads a stale in-flight first page after switching A to B to A',
    () async {
      final staleResponse = Completer<http.Response>();
      var earaRequests = 0;
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async {
            earaRequests++;
            if (earaRequests == 1) return staleResponse.future;
            return http.Response(
              '{"items":[{"id":"fresh","rj":"RJ000002","title":"Fresh A"}],'
              '"total":1,"limit":20,"offset":0}',
              200,
            );
          }),
        ),
        works: works,
        asmrOneSource: AsmrOneRepository(
          baseUri: Uri.parse('https://asmr-one.test'),
          client: MockClient((_) async => http.Response('{"works":[]}', 200)),
        ),
      );

      Future<void> waitForFeedIdle() async {
        final completed = Completer<void>();
        void onChanged() {
          if (!controller.isLoading && !completed.isCompleted) {
            completed.complete();
          }
        }

        controller.addListener(onChanged);
        try {
          onChanged();
          await completed.future.timeout(const Duration(seconds: 5));
        } finally {
          controller.removeListener(onChanged);
        }
      }

      final initialA = controller.loadFeed();
      await Future<void>.delayed(Duration.zero);
      expect(earaRequests, 1);

      try {
        controller.selectSource('asmr-one');
        await waitForFeedIdle();
        controller.selectSource('eara');
        await waitForFeedIdle();

        expect(earaRequests, 2);
        expect(controller.results.map((work) => work.title), ['Fresh A']);

        staleResponse.complete(
          http.Response(
            '{"items":[{"id":"stale","rj":"RJ000001","title":"Stale A"}],'
            '"total":1,"limit":20,"offset":0}',
            200,
          ),
        );
        await initialA;

        expect(controller.results.map((work) => work.title), ['Fresh A']);
      } finally {
        if (!staleResponse.isCompleted) {
          staleResponse.complete(
            http.Response(
              '{"items":[{"id":"stale","rj":"RJ000001","title":"Stale A"}],'
              '"total":1,"limit":20,"offset":0}',
              200,
            ),
          );
        }
        await initialA.catchError((_) {});
        controller.dispose();
      }
    },
  );

  test(
    'Eara ignores subtitle flags and does not search extra pages for them',
    () async {
      final requests = <http.Request>[];
      final source = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((request) async {
          requests.add(request);
          final offset = int.parse(request.url.queryParameters['offset']!);
          final items = offset == 0
              ? [
                  for (var index = 1; index <= 20; index++)
                    {
                      'id': 'eara-$index',
                      'rj': 'RJ${index.toString().padLeft(6, '0')}',
                      'title': 'Eara work $index',
                      'has_subtitle': false,
                    },
                ]
              : [
                  {
                    'id': 'eara-21',
                    'rj': 'RJ000021',
                    'title': 'Later Eara work',
                    'has_subtitle': true,
                  },
                ];
          return http.Response(
            jsonEncode({
              'items': items,
              'limit': 20,
              'offset': offset,
              'total': 21,
            }),
            200,
          );
        }),
      );
      final controller = DiscoverController(source: source, works: works);

      await controller.setFilters(const CatalogFilters(hasSubtitle: true));

      expect(controller.results, hasLength(20));
      expect(controller.results.first.title, 'Eara work 1');
      expect(requests, hasLength(1));
      expect(requests.first.url.queryParameters, {
        'q': '',
        'limit': '20',
        'offset': '0',
        'sort': 'release',
      });
      expect(controller.hasNextPage, isTrue);
      controller.dispose();
    },
  );

  test('recommendation toggles load or clear only their own shelf', () async {
    final paths = <String>[];
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        paths.add(request.url.path);
        return http.Response('{"works":[]}', 200);
      }),
    );
    final settings =
        AppSettingsController(AppSettingsRepository(database: database))
          ..settings = const AppSettings(
            showWeeklyPopular: false,
            showPersonalizedRecommendations: false,
            recommenderUuid: 'recommend-user',
          );
    final account = _account(remote, works, database)..token = 'token';
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: remote,
      account: account,
      settings: settings,
    )..selectedSource = 'asmr-one';

    await controller.loadFeed();
    await _waitUntil(() => paths.length == 1);
    expect(paths, ['/api/works']);
    settings.settings = const AppSettings(
      showWeeklyPopular: true,
      showPersonalizedRecommendations: false,
      recommenderUuid: 'recommend-user',
    );
    settings.notifyListeners();
    await _waitUntil(() => paths.length == 2);
    expect(paths, ['/api/works', '/api/recommender/popular']);
    settings.settings = const AppSettings(
      showWeeklyPopular: false,
      showPersonalizedRecommendations: true,
      recommenderUuid: 'recommend-user',
    );
    settings.notifyListeners();
    await _waitUntil(() => paths.length == 3);
    expect(paths, [
      '/api/works',
      '/api/recommender/popular',
      '/api/recommender/recommend-for-user',
    ]);
    expect(controller.popularWorks, isEmpty);
    expect(controller.isLoadingPopular, isFalse);
    expect(controller.personalizedWorks, isEmpty);
    controller.dispose();
    account.dispose();
    settings.dispose();
  });

  test('hot and personalized pages keep independent API pagination', () async {
    final requestPages = <String, List<int>>{};
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        final page = jsonDecode(request.body)['page'] as int;
        final pages = requestPages.putIfAbsent(request.url.path, () => []);
        pages.add(page);
        final isPopular = request.url.path == '/api/recommender/popular';
        final idBase = isPopular ? 100 : 200;
        final title = isPopular ? 'Hot' : 'Personalized';
        final itemId = isPopular ? idBase + 1 : idBase + page;
        return http.Response(
          jsonEncode({
            'works': [
              {
                'id': itemId,
                'original_workno': 'RJ$itemId',
                'title': '$title ${isPopular ? 1 : page}',
              },
            ],
            'pagination': {'currentPage': page, 'pageSize': 1, 'totalCount': 2},
          }),
          200,
        );
      }),
    );
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    )..settings = const AppSettings(recommenderUuid: 'recommend-user');
    final account = _account(remote, works, database)..token = 'session-token';
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: remote,
      account: account,
      settings: settings,
    );

    await controller.loadFeed();
    for (
      var attempt = 0;
      attempt < 20 &&
          (controller.isLoadingPopular || controller.isLoadingPersonalized);
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(controller.popularWorks.single.title, 'Hot 1');
    expect(controller.personalizedWorks.single.title, 'Personalized 1');
    expect(controller.hasNextPopularPage, isTrue);
    expect(controller.hasNextPersonalizedPage, isTrue);

    await controller.loadMoreForPage(DiscoverHomePage.popular);
    expect(controller.popularWorks.map((work) => work.title), ['Hot 1']);
    expect(controller.personalizedWorks.map((work) => work.title), [
      'Personalized 1',
    ]);
    await controller.loadMoreForPage(DiscoverHomePage.personalized);
    expect(controller.popularWorks.map((work) => work.title), ['Hot 1']);
    expect(controller.personalizedWorks.map((work) => work.title), [
      'Personalized 1',
      'Personalized 2',
    ]);
    expect(requestPages['/api/recommender/popular'], [1, 2]);
    expect(requestPages['/api/recommender/recommend-for-user'], [1, 2]);
    controller.dispose();
    account.dispose();
    settings.dispose();
  });

  test(
    'each recommendation page keeps its own search and subtitle filter',
    () async {
      final requests = <http.Request>[];
      final remote = AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/works') {
            return http.Response('{"works":[]}', 200);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final isPopular = request.url.path == '/api/recommender/popular';
          final title = isPopular ? 'Popular' : 'Personalized';
          final hasSubtitle = body['subtitle'] == 1;
          return http.Response(
            jsonEncode({
              'works': [
                {
                  'id': isPopular ? 101 : 201,
                  'original_workno': isPopular ? 'RJ000101' : 'RJ000201',
                  'title':
                      '$title ${body['keyword']} '
                      '${hasSubtitle ? 'subtitle' : 'all'}',
                  'has_subtitle': hasSubtitle,
                },
              ],
              'pagination': {
                'currentPage': body['page'],
                'pageSize': 20,
                'totalCount': 1,
              },
            }),
            200,
          );
        }),
      );
      final settings = AppSettingsController(
        AppSettingsRepository(database: database),
      )..settings = const AppSettings(recommenderUuid: 'recommend-user');
      final account = _account(remote, works, database)..token = 'token';
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: works,
        asmrOneSource: remote,
        account: account,
        settings: settings,
      )..selectedSource = 'asmr-one';

      await controller.loadFeed();
      await _waitUntil(
        () =>
            !controller.isLoadingPopular &&
            !controller.isLoadingPersonalized &&
            requests.length == 3,
      );
      await controller.selectHomePage(DiscoverHomePage.popular);
      await controller.search('storm');
      await controller.setFilters(const CatalogFilters(hasSubtitle: true));
      expect(controller.query, 'storm');
      expect(controller.filters.hasSubtitle, isTrue);
      expect(controller.popularWorks.single.title, 'Popular storm subtitle');

      await controller.selectHomePage(DiscoverHomePage.personalized);
      expect(controller.query, isEmpty);
      expect(controller.filters.hasSubtitle, isFalse);
      await controller.search('quiet rain');
      await controller.setFilters(const CatalogFilters(hasSubtitle: false));
      expect(
        controller.personalizedWorks.single.title,
        'Personalized quiet rain all',
      );

      await controller.selectHomePage(DiscoverHomePage.warehouse);
      expect(controller.query, isEmpty);
      expect(controller.filters, const CatalogFilters());
      await controller.search('warehouse');
      expect(controller.query, 'warehouse');

      await controller.selectHomePage(DiscoverHomePage.popular);
      expect(controller.query, 'storm');
      expect(controller.filters.hasSubtitle, isTrue);
      await controller.selectHomePage(DiscoverHomePage.personalized);
      expect(controller.query, 'quiet rain');
      expect(controller.filters.hasSubtitle, isFalse);

      final popularRequest = requests.lastWhere(
        (request) => request.url.path == '/api/recommender/popular',
      );
      final popularBody =
          jsonDecode(popularRequest.body) as Map<String, dynamic>;
      expect(popularBody['keyword'], 'storm');
      expect(popularBody['subtitle'], 1);
      final personalizedRequest = requests.lastWhere(
        (request) => request.url.path == '/api/recommender/recommend-for-user',
      );
      final personalizedBody =
          jsonDecode(personalizedRequest.body) as Map<String, dynamic>;
      expect(personalizedBody['keyword'], 'quiet rain');
      expect(personalizedBody['subtitle'], 0);
      expect(personalizedRequest.headers['authorization'], 'Bearer token');

      controller.dispose();
      account.dispose();
      settings.dispose();
    },
  );

  test(
    'in-flight shelf response after disposal does not notify listeners',
    () async {
      final shelfRequestStarted = Completer<void>();
      final shelfResponse = Completer<http.Response>();
      final remote = AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/recommender/popular') {
            shelfRequestStarted.complete();
            return shelfResponse.future;
          }
          return http.Response('{"works":[]}', 200);
        }),
      );
      final settings =
          AppSettingsController(AppSettingsRepository(database: database))
            ..settings = const AppSettings(
              showWeeklyPopular: true,
              showPersonalizedRecommendations: false,
            );
      final account = _account(remote, works, database)..token = 'token';
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: works,
        asmrOneSource: remote,
        account: account,
        settings: settings,
      )..selectedSource = 'asmr-one';

      final feed = controller.loadFeed();
      await shelfRequestStarted.future;
      await feed;
      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.dispose();
      shelfResponse.complete(http.Response('{"works":[]}', 200));
      await Future<void>.delayed(Duration.zero);

      expect(notifications, 0);
      account.dispose();
      settings.dispose();
    },
  );

  test(
    'account token change reloads enabled shelves without reloading feed',
    () async {
      final requests = <http.Request>[];
      final remote = AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"works":[]}', 200);
        }),
      );
      final settings = AppSettingsController(
        AppSettingsRepository(database: database),
      )..settings = const AppSettings(recommenderUuid: 'recommend-user');
      final account = _account(remote, works, database)..token = 'old-token';
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: works,
        asmrOneSource: remote,
        account: account,
        settings: settings,
      )..selectedSource = 'asmr-one';

      await controller.loadFeed();
      await _waitUntil(
        () =>
            requests
                .where(
                  (request) => request.url.path.startsWith('/api/recommender/'),
                )
                .length ==
            2,
      );
      expect(
        requests.where((request) => request.url.path == '/api/works'),
        hasLength(1),
      );
      expect(
        requests.where(
          (request) => request.url.path.startsWith('/api/recommender/'),
        ),
        hasLength(2),
      );
      account.token = 'new-token';
      account.notifyListeners();
      await _waitUntil(
        () =>
            requests
                .where(
                  (request) => request.url.path.startsWith('/api/recommender/'),
                )
                .length ==
            4,
      );

      expect(
        requests.where((request) => request.url.path == '/api/works'),
        hasLength(1),
      );
      final shelfRequests = requests
          .where((request) => request.url.path.startsWith('/api/recommender/'))
          .toList();
      expect(shelfRequests, hasLength(4));
      expect(
        shelfRequests
            .skip(2)
            .every(
              (request) =>
                  request.headers['authorization'] == 'Bearer new-token',
            ),
        isTrue,
      );
      account.token = null;
      account.notifyListeners();
      expect(controller.popularWorks, isEmpty);
      expect(controller.personalizedWorks, isEmpty);
      expect(controller.popularError, contains('登录'));
      expect(controller.personalizedError, contains('登录'));
      expect(controller.isLoadingPopular, isFalse);
      expect(controller.isLoadingPopularMore, isFalse);
      expect(
        requests.where(
          (request) => request.url.path.startsWith('/api/recommender/'),
        ),
        hasLength(4),
      );
      controller.dispose();
      account.dispose();
      settings.dispose();
    },
  );

  test('switching sources loads the selected latest feed and ignores stale results', () async {
    final earaRequest = Completer<http.Request>();
    final earaResponse = Completer<http.Response>();
    final eara = EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((request) async {
        earaRequest.complete(request);
        return earaResponse.future;
      }),
    );
    late http.Request asmrRequest;
    final asmrRequestStarted = Completer<void>();
    final asmrLoaded = Completer<void>();
    final asmr = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        asmrRequest = request;
        asmrRequestStarted.complete();
        return http.Response(
          jsonEncode({
            'works': [
              {
                'id': 17,
                'original_workno': 'RJ009876',
                'title': 'ASMR.ONE latest',
              },
            ],
            'pagination': {'currentPage': 1, 'pageSize': 20, 'totalCount': 1},
          }),
          200,
        );
      }),
    );
    final controller = DiscoverController(
      source: eara,
      works: works,
      asmrOneSource: asmr,
    );
    controller.addListener(() {
      if (!asmrLoaded.isCompleted &&
          controller.selectedSource == 'asmr-one' &&
          !controller.isLoading &&
          controller.results.isNotEmpty) {
        asmrLoaded.complete();
      }
    });

    final earaFeed = controller.loadFeed();
    final firstRequest = await earaRequest.future;
    expect(firstRequest.url.queryParameters, {
      'q': '',
      'limit': '20',
      'offset': '0',
      'sort': 'release',
    });

    controller.selectSource('asmr-one');
    earaResponse.complete(
      http.Response(
        jsonEncode({
          'items': [
            {'id': 'jp-42', 'rj': 'RJ001234', 'title': 'Stale Eara'},
          ],
          'total': 1,
        }),
        200,
      ),
    );
    await earaFeed;
    await Future.any([
      asmrLoaded.future,
      Future<void>.delayed(const Duration(milliseconds: 200)),
    ]);

    expect(asmrRequestStarted.isCompleted, isTrue);
    expect(asmrRequest.url.path, '/api/works');
    expect(asmrRequest.url.queryParameters, {
      'order': 'create_date',
      'sort': 'desc',
      'page': '1',
      'pageSize': '20',
      'subtitle': '0',
      'includeTranslationWorks': 'true',
    });
    expect(asmrRequest.headers.containsKey('authorization'), isFalse);
    expect(asmrLoaded.isCompleted, isTrue);
    expect(controller.results.single.title, 'ASMR.ONE latest');
    expect(controller.isLoading, isFalse);
    controller.dispose();
  });

  test('empty ASMR.ONE query reloads its public works feed', () async {
    final requests = <http.Request>[];
    final asmr = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('{"works":[]}', 200);
      }),
    );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: asmr,
    )..selectedSource = 'asmr-one';

    await controller.search('  ');

    expect(requests, hasLength(1));
    expect(requests.single.url.path, '/api/works');
    expect(requests.single.url.queryParameters, {
      'order': 'create_date',
      'sort': 'desc',
      'page': '1',
      'pageSize': '20',
      'subtitle': '0',
      'includeTranslationWorks': 'true',
    });
    expect(requests.single.headers.containsKey('authorization'), isFalse);
    controller.dispose();
  });

  test('an older ASMR.ONE search cannot replace a newer result', () async {
    final olderRequestStarted = Completer<void>();
    final olderResponse = Completer<http.Response>();
    final newerRequestStarted = Completer<void>();
    final newerResponse = Completer<http.Response>();
    final asmr = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/older')) {
          olderRequestStarted.complete();
          return olderResponse.future;
        }
        newerRequestStarted.complete();
        return newerResponse.future;
      }),
    );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: asmr,
    )..selectedSource = 'asmr-one';

    final olderSearch = controller.search('older');
    await olderRequestStarted.future;
    final newerSearch = controller.search('newer');
    await newerRequestStarted.future;
    newerResponse.complete(
      http.Response(
        '{"works":[{"id":18,"original_workno":"RJ000018","title":"Newer"}]}',
        200,
      ),
    );
    await newerSearch;
    olderResponse.complete(
      http.Response(
        '{"works":[{"id":17,"original_workno":"RJ000017","title":"Older"}]}',
        200,
      ),
    );
    await olderSearch;

    expect(controller.results.single.title, 'Newer');
    expect(controller.isLoading, isFalse);
    controller.dispose();
  });

  test('feed errors use a Chinese message', () async {
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('failed', 500)),
      ),
      works: works,
    );

    await controller.loadFeed();

    expect(controller.error, '获取信息流失败，请稍后重试');
    controller.dispose();
  });

  test('loads and appends the next ASMR.ONE page once', () async {
    final requests = <http.Request>[];
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        requests.add(request);
        final page = int.parse(request.url.queryParameters['page']!);
        final firstId = (page - 1) * 20 + 1;
        return http.Response(
          jsonEncode({
            'works': [
              for (var index = firstId; index < firstId + 20; index++)
                {
                  'id': index,
                  'original_workno': 'RJ${index.toString().padLeft(6, '0')}',
                  'title': 'Work $index',
                },
            ],
            'pagination': {
              'currentPage': page,
              'pageSize': 20,
              'totalCount': 40,
            },
          }),
          200,
        );
      }),
    );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: remote,
    )..selectedSource = 'asmr-one';

    await controller.loadFeed();
    expect(controller.results, hasLength(20));
    await controller.loadMore();
    await controller.loadMore();

    expect(requests, hasLength(2));
    expect(requests.last.url.queryParameters['page'], '2');
    expect(controller.results, hasLength(40));
    expect(controller.results.last.rj, 'RJ000040');
    controller.dispose();
    await controller.waitForPendingCardHydrations();
  });

  test(
    'appends a fetched page before its card cache transaction finishes',
    () async {
      final repository = _BlockingCardHydrationRepository(database: database);
      works = repository;
      final remote = AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) async {
          final page = int.parse(request.url.queryParameters['page']!);
          final firstId = (page - 1) * 20 + 1;
          return http.Response(
            jsonEncode({
              'works': [
                for (var index = firstId; index < firstId + 20; index++)
                  {
                    'id': index,
                    'original_workno': 'RJ${index.toString().padLeft(6, '0')}',
                    'title': 'Work $index',
                  },
              ],
              'pagination': {
                'currentPage': page,
                'pageSize': 20,
                'totalCount': 40,
              },
            }),
            200,
          );
        }),
      );
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: repository,
        asmrOneSource: remote,
      )..selectedSource = 'asmr-one';
      addTearDown(controller.dispose);

      await controller.loadFeed();
      expect(controller.results, hasLength(20));
      repository.blockNextHydration();

      final loading = controller.loadMore();
      try {
        await repository.hydrationStarted.future.timeout(
          const Duration(seconds: 1),
        );
        expect(controller.results, hasLength(40));
        expect(controller.isLoadingMore, isFalse);
      } finally {
        if (!repository.releaseHydration.isCompleted) {
          repository.releaseHydration.complete();
        }
        await loading;
      }
      await repository.hydrationFinished.future.timeout(
        const Duration(seconds: 1),
      );
    },
  );

  test('translation-only feed skips pages without translated works', () async {
    final requests = <http.Request>[];
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        requests.add(request);
        final page = int.parse(request.url.queryParameters['page']!);
        final translated = page == 2 || page == 4;
        return http.Response(
          jsonEncode({
            'works': [
              {
                'id': page,
                'original_workno': 'RJ${page.toString().padLeft(6, '0')}',
                'title': translated ? 'Translated $page' : 'Original $page',
                'translation_info': {'is_original': !translated},
              },
            ],
            'pagination': {
              'currentPage': page,
              'pageSize': 20,
              'totalCount': 80,
            },
          }),
          200,
        );
      }),
    );
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('{"items":[]}', 200)),
      ),
      works: works,
      asmrOneSource: remote,
    )..selectedSource = 'asmr-one';

    await controller.setFilters(const CatalogFilters(translationOnly: true));
    expect(controller.results.map((work) => work.title), ['Translated 2']);

    await controller.loadMore();
    expect(controller.results.map((work) => work.title), [
      'Translated 2',
      'Translated 4',
    ]);
    expect(requests.map((request) => request.url.queryParameters['page']), [
      '1',
      '2',
      '3',
      '4',
    ]);

    controller.dispose();
    await controller.waitForPendingCardHydrations();
  });

  test('search errors use a Chinese message', () async {
    final controller = DiscoverController(
      source: EaraRepository(
        backendBaseUri: Uri.parse('https://backend.test'),
        client: MockClient((_) async => http.Response('failed', 500)),
      ),
      works: works,
    );

    await controller.search('rain');

    expect(controller.error, '搜索失败，请检查网络后重试');
    controller.dispose();
  });

  test('switching back to Eara reloads its feed', () async {
    final earaRequests = <http.Request>[];
    final source = EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((request) async {
        earaRequests.add(request);
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'jp-42', 'rj': 'RJ001234', 'title': 'Latest Eara work'},
            ],
            'total': 1,
            'limit': 20,
            'offset': 0,
          }),
          200,
        );
      }),
    );
    final asmrRequestStarted = Completer<void>();
    final controller = DiscoverController(
      source: source,
      works: works,
      asmrOneSource: AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((_) async {
          asmrRequestStarted.complete();
          return http.Response(
            '{"works":[{"id":17,"original_workno":"RJ000017","title":"ASMR.ONE latest"}]}',
            200,
          );
        }),
      ),
    );
    final asmrLoaded = Completer<void>();
    final earaLoaded = Completer<void>();
    controller.addListener(() {
      if (!asmrLoaded.isCompleted &&
          controller.selectedSource == 'asmr-one' &&
          !controller.isLoading &&
          controller.results.isNotEmpty) {
        asmrLoaded.complete();
      }
      if (!earaLoaded.isCompleted &&
          controller.selectedSource == 'eara' &&
          !controller.isLoading &&
          controller.results.isNotEmpty) {
        earaLoaded.complete();
      }
    });

    controller.selectSource('asmr-one');
    await Future.any([
      asmrLoaded.future,
      Future<void>.delayed(const Duration(milliseconds: 200)),
    ]);
    expect(asmrRequestStarted.isCompleted, isTrue);
    expect(controller.results.single.title, 'ASMR.ONE latest');

    controller.selectSource('eara');
    await Future.any([
      earaLoaded.future,
      Future<void>.delayed(const Duration(milliseconds: 200)),
    ]);

    expect(earaLoaded.isCompleted, isTrue);
    expect(earaRequests, hasLength(1));
    expect(earaRequests.single.url.queryParameters['q'], '');
    expect(controller.results.single.title, 'Latest Eara work');
    controller.dispose();
  });

  test('ASMR.ONE discovery searches signed out and persists result with tracks on open', () async {
    final source = EaraRepository(
      backendBaseUri: Uri.parse('https://backend.test'),
      client: MockClient((_) async => http.Response('{"items":[]}', 200)),
    );
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://asmr-one.test'),
      client: MockClient((request) async {
        if (request.url.path.startsWith('/api/search/')) {
          return http.Response(
            '{"works":[{"id":17,"original_workno":"RJ001234","title":"Rain"}]}',
            200,
          );
        }
        if (request.url.path == '/api/work/17') {
          return http.Response(
            '{"id":17,"original_workno":"RJ001234","title":"Rain detailed"}',
            200,
          );
        }
        return http.Response(
          '[{"id":"t1","title":"Voice","type":"audio","streamUrl":"https://media.test/a.mp3"}]',
          200,
        );
      }),
    );
    final controller = DiscoverController(
      source: source,
      works: works,
      asmrOneSource: remote,
    )..selectSource('asmr-one');
    await controller.search('rain');
    expect(controller.results.single.title, 'Rain');
    await controller.openWork(controller.results.single);
    final stored = await works.getWork('RJ001234');
    expect(stored!.sourceWorks.single.title, 'Rain detailed');
    expect(stored.sourceWorks.single.tracks.single.title, 'Voice');
    controller.dispose();
  });

  test(
    'loads ASMR.ONE work details in parallel and reuses the completed request',
    () async {
      final trackResponse = Completer<http.Response>();
      final workResponse = Completer<http.Response>();
      final requestPaths = <String>[];
      final remote = AsmrOneRepository(
        baseUri: Uri.parse('https://asmr-one.test'),
        client: MockClient((request) {
          requestPaths.add(request.url.path);
          return switch (request.url.path) {
            '/api/tracks/17' => trackResponse.future,
            '/api/work/17' => workResponse.future,
            _ => Future.value(http.Response('{"works":[]}', 200)),
          };
        }),
      );
      final account = _account(remote, works, database)..token = 'token';
      final controller = DiscoverController(
        source: EaraRepository(
          backendBaseUri: Uri.parse('https://backend.test'),
          client: MockClient((_) async => http.Response('{"items":[]}', 200)),
        ),
        works: works,
        asmrOneSource: remote,
        account: account,
      );
      const result = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '17',
        rj: 'RJ001234',
        title: 'Rain',
      );

      final first = controller.openWork(result);
      final second = controller.openWork(result);
      await _waitUntil(() => requestPaths.length == 2);
      expect(requestPaths.toSet(), {'/api/tracks/17', '/api/work/17'});

      trackResponse.complete(
        http.Response(
          '[{"id":"voice","title":"Voice.mp3","type":"audio",'
          '"streamUrl":"https://media.test/voice.mp3"}]',
          200,
        ),
      );
      workResponse.complete(
        http.Response(
          '{"id":17,"original_workno":"RJ001234","title":"Rain detailed"}',
          200,
        ),
      );
      final details = await Future.wait([first, second]);
      final cached = await controller.openWork(result);

      expect(details.first.tracks.single.trackKey, 'root:0');
      expect(details.last.title, 'Rain detailed');
      expect(cached.title, 'Rain detailed');
      expect(requestPaths, hasLength(2));
      controller.dispose();
      account.dispose();
    },
  );
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(condition(), isTrue);
}

AsmrOneAccountController _account(
  AsmrOneRepository repository,
  WorkRepository works,
  AppDatabase database,
) => AsmrOneAccountController(
  repository: repository,
  sessionStore: _MemoryTokenStore(),
  works: works,
  database: database,
);

class _MemoryTokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}
  @override
  Future<String?> readToken() async => null;
  @override
  Future<void> saveToken(String token) async {}
}
