import 'dart:async';
import 'dart:convert';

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
import 'package:asmr_client/domain/source_work.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase database;
  late WorkRepository works;

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    works = WorkRepository(database: database);
  });

  tearDown(() => database.close());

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
  });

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
