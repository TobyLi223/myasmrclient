import 'dart:convert';

import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/catalog_filters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('AsmrOneRepository', () {
    test('uses a selected ASMR.ONE API mirror', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        client: MockClient((request) async {
          sent = request;
          return http.Response('{"works":[]}', 200);
        }),
      );

      repository.setServer('api.asmr-200.com');
      await repository.listPublicWorks();

      expect(sent.url.host, 'api.asmr-200.com');
      expect(sent.url.path, '/api/works');
    });

    test('ignores unsupported API server names', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response('{"works":[]}', 200);
        }),
      );

      repository.setServer('invalid.example');
      await repository.listPublicWorks();

      expect(sent.url.host, 'api.test');
    });

    test('posts credentials and returns the bearer token', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'token': 'session-token',
              'user': {'name': 'listener'},
            }),
            200,
          );
        }),
      );

      final session = await repository.login('listener', 'secret');

      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/auth/me');
      expect(jsonDecode(sent.body), {'name': 'listener', 'password': 'secret'});
      expect(session.token, 'session-token');
      expect(session.user['name'], 'listener');
    });

    test(
      'loads localized tags, circles, and voice actors by source ID',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            final body = switch (request.url.path) {
              '/api/tags' => [
                {
                  'id': 509,
                  'name': '3D作品',
                  'i18n': {
                    'en-us': {'name': '3D Works'},
                    'ja-jp': {'name': '3D作品'},
                    'zh-cn': {'name': '3D作品'},
                  },
                },
              ],
              '/api/circles' => [
                {'id': 37739, 'name': '072LABO', 'i18n': {}},
              ],
              '/api/vas' => [
                {
                  'id': 'voice-id',
                  'name': 'Yorumi Nemu',
                  'i18n': {
                    'en-us': {'name': 'Yorumi Nemu'},
                    'ja-jp': {'name': '夜見ねむ'},
                    'zh-cn': {'name': '夜见眠'},
                  },
                },
              ],
              _ => throw StateError('Unexpected path ${request.url.path}'),
            };
            return http.Response.bytes(
              utf8.encode(jsonEncode(body)),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );

        final tags = await repository.listCatalogTerms(
          'catalog-token',
          CatalogTermKind.tag,
        );
        final circles = await repository.listCatalogTerms(
          'catalog-token',
          CatalogTermKind.circle,
        );
        final voices = await repository.listCatalogTerms(
          'catalog-token',
          CatalogTermKind.voiceActor,
        );

        expect(requests.map((request) => request.url.path), [
          '/api/tags',
          '/api/circles',
          '/api/vas',
        ]);
        expect(
          requests.every(
            (request) =>
                request.headers['authorization'] == 'Bearer catalog-token',
          ),
          isTrue,
        );
        expect(tags.single.sourceTermId, '509');
        expect(
          tags.single.names.map((name) => (name.locale, name.value)),
          containsAll([
            ('en', '3D Works'),
            ('ja', '3D作品'),
            ('zh-Hans', '3D作品'),
          ]),
        );
        expect(circles.single.sourceTermId, '37739');
        expect(
          circles.single.names,
          contains(
            isA<CatalogTermName>()
                .having((name) => name.locale, 'locale', 'romaji')
                .having((name) => name.value, 'value', '072LABO'),
          ),
        );
        expect(voices.single.sourceTermId, 'voice-id');
        expect(
          voices.single.names.map((name) => (name.locale, name.value)),
          containsAll([
            ('en', 'Yorumi Nemu'),
            ('ja', '夜見ねむ'),
            ('zh-Hans', '夜见眠'),
          ]),
        );
      },
    );

    test('filters known search syntax without dropping other dollar-prefixed names', () async {
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          final body = switch (request.url.path) {
            '/api/tags' => [
              {'id': 1, 'name': r'$age:general$'},
              {'id': 2, 'name': r'$-age:adult$'},
              {'id': 3, 'name': r'$-duration:60$'},
              {'id': 4, 'name': r'$limited edition$'},
              {'id': 5, 'name': 'Whispers'},
            ],
            _ => <Map<String, dynamic>>[],
          };
          return http.Response(jsonEncode(body), 200);
        }),
      );

      final terms = await repository.listCatalogTerms(
        'catalog-token',
        CatalogTermKind.tag,
      );

      expect(
        terms.map((term) => (term.sourceTermId, term.names.single.value)),
        [('4', r'$limited edition$'), ('5', 'Whispers')],
      );
    });

    test(
      'lists account reviews with Kikoeru sorting and progress filters',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 17,
                    'original_workno': 'RJ001234',
                    'title': 'Reviewed work',
                    'userRating': 4,
                    'review_text': 'A lovely recording.',
                    'progress': 'listening',
                  },
                ],
                'pagination': {
                  'currentPage': 2,
                  'pageSize': 12,
                  'totalCount': 25,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.listReviews(
          'session-token',
          order: 'userRating',
          sort: 'desc',
          page: 2,
          filter: 'listening',
        );

        expect(sent.method, 'GET');
        expect(sent.url.path, '/api/review');
        expect(sent.url.queryParameters, {
          'order': 'userRating',
          'sort': 'desc',
          'page': '2',
          'filter': 'listening',
        });
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(page.page, 2);
        expect(page.pageSize, 12);
        expect(page.totalCount, 25);
        expect(page.items.single.sourceId, '17');
        expect(page.items.single.metadataJson, contains('"review_text"'));
      },
    );

    test(
      'saves and deletes an account review with the web API contract',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        );

        await repository.saveReview(
          'session-token',
          workId: 17,
          rating: 4,
          reviewText: 'A lovely recording.',
          progress: 'listening',
        );
        await repository.deleteReview('session-token', workId: 17);

        expect(requests[0].method, 'PUT');
        expect(requests[0].url.path, '/api/review');
        expect(requests[0].headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(requests[0].body), {
          'work_id': 17,
          'rating': 4,
          'review_text': 'A lovely recording.',
          'progress': 'listening',
        });
        expect(requests[1].method, 'DELETE');
        expect(requests[1].url.path, '/api/review');
        expect(requests[1].url.queryParameters, {'work_id': '17'});
      },
    );

    test('exports an account review group into a playlist', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(jsonEncode({'rowCount': 7}), 200);
        }),
      );

      final count = await repository.exportReviewsToPlaylist(
        'session-token',
        type: 'reviewed',
        playlistId: 'playlist-1',
      );

      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/review/export-review-works-to-playlist');
      expect(sent.headers['authorization'], 'Bearer session-token');
      expect(jsonDecode(sent.body), {
        'type': 'reviewed',
        'playlistID': 'playlist-1',
      });
      expect(count, 7);
    });

    test('validates a stored session with the bearer header', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(jsonEncode({'name': 'listener'}), 200);
        }),
      );

      final user = await repository.getCurrentUser('session-token');

      expect(sent.method, 'GET');
      expect(sent.url.path, '/api/auth/me');
      expect(sent.headers['authorization'], 'Bearer session-token');
      expect(user['name'], 'listener');
    });

    test(
      'lists works with one-based pagination and parses the RJ identity',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 17,
                    'source_id': 'rj001234',
                    'original_workno': 'RJ009999',
                    'title': 'Rainy Evening',
                    'mainCoverUrl': '/covers/17-main.jpg',
                    'thumbnailCoverUrl': '/covers/17-240x240.jpg',
                    'main_cover_url_small': '/covers/17.jpg',
                    'tags': [
                      {'name': 'Whispers', 'id': 1},
                      'Sleep',
                    ],
                    'duration': '3600',
                  },
                  {'id': 18, 'title': 'No RJ, do not import'},
                ],
                'pagination': {
                  'currentPage': 2,
                  'pageSize': 100,
                  'totalCount': 101,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.listWorks('session-token', page: 2);

        expect(sent.url.path, '/api/works');
        expect(sent.url.queryParameters, {
          'page': '2',
          'pageSize': '100',
          'order': 'create_date',
          'sort': 'desc',
          'subtitle': '0',
          'includeTranslationWorks': 'true',
          'seed': '21',
        });
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(page.page, 2);
        expect(page.pageSize, 100);
        expect(page.totalCount, 101);
        expect(page.items, hasLength(1));
        expect(page.items.single.sourceKey, 'asmr-one');
        expect(page.items.single.sourceId, '17');
        expect(page.items.single.rj, 'RJ001234');
        expect(
          page.items.single.coverUrl,
          'https://api.test/covers/17-main.jpg',
        );
        expect(
          page.items.single.thumbnailCoverUrl,
          'https://api.test/covers/17-240x240.jpg',
        );
        expect(page.items.single.tags, ['Whispers', 'Sleep']);
        expect(page.items.single.duration, const Duration(hours: 1));
        expect(page.items.single.metadataJson, contains('"id":17'));
      },
    );

    test('uses main_cover_url_small as the card cover when no thumbnail alias exists', () async {
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient(
          (_) async => http.Response(
            '{"works":[{"id":17,"source_id":"RJ001234",'
            '"mainCoverUrl":"/covers/17-main.jpg",'
            '"main_cover_url_small":"/covers/17-small.jpg"}],'
            '"pagination":{"currentPage":1,"pageSize":20,"totalCount":1}}',
            200,
          ),
        ),
      );

      final page = await repository.listPublicWorks();

      expect(page.items.single.coverUrl, 'https://api.test/covers/17-main.jpg');
      expect(
        page.items.single.thumbnailCoverUrl,
        'https://api.test/covers/17-small.jpg',
      );
      expect(
        page.items.single.cardCoverUrl,
        page.items.single.thumbnailCoverUrl,
      );
    });

    test(
      'treats ASMR.ONE duration as seconds and leaves zero or missing unknown',
      () async {
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 17,
                    'original_workno': 'RJ001234',
                    'title': 'Seconds',
                    'duration': 90,
                  },
                  {
                    'id': 18,
                    'original_workno': 'RJ001235',
                    'title': 'Zero',
                    'duration': 0,
                  },
                  {'id': 19, 'original_workno': 'RJ001236', 'title': 'Missing'},
                  {
                    'id': 20,
                    'original_workno': 'RJ001237',
                    'title': 'Minutes',
                    'duration': {'value': 2, 'unit': 'minutes'},
                  },
                ],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 20,
                  'totalCount': 4,
                },
              }),
              200,
            ),
          ),
        );

        final page = await repository.listPublicWorks();

        expect(page.items[0].duration, const Duration(seconds: 90));
        expect(page.items[1].duration, isNull);
        expect(page.items[2].duration, isNull);
        expect(page.items[3].duration, const Duration(minutes: 2));
      },
    );

    test(
      'falls back to memo totalDuration when work duration is empty',
      () async {
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 17,
                    'original_workno': 'RJ001234',
                    'title': 'Memo duration',
                    'duration': 0,
                    'memo': {'totalDuration': 5432},
                  },
                ],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 20,
                  'totalCount': 1,
                },
              }),
              200,
            ),
          ),
        );

        final page = await repository.listPublicWorks();

        expect(page.items.single.duration, const Duration(seconds: 5432));
      },
    );

    test('parses explicit duration units without guessing', () async {
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient(
          (_) async => http.Response(
            '{"works":['
            '{"id":17,"original_workno":"RJ001234","title":"Millis","duration":{"value":12500,"unit":"ms"}},'
            '{"id":18,"original_workno":"RJ001235","title":"Clock","duration":"01:02"},'
            '{"id":20,"original_workno":"RJ001237","title":"Hours","duration":{"value":1.5,"unit":"hours"}},'
            '{"id":19,"original_workno":"RJ001236","title":"Unknown","duration":"n/a"}'
            '],"pagination":{"currentPage":1,"pageSize":20,"totalCount":4}}',
            200,
          ),
        ),
      );

      final page = await repository.listPublicWorks();

      expect(page.items[0].duration, const Duration(milliseconds: 12500));
      expect(page.items[1].duration, const Duration(seconds: 62));
      expect(page.items[2].duration, const Duration(minutes: 90));
      expect(page.items[3].duration, isNull);
    });

    test('loads the public works feed with selected catalog filters', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response('{"works":[]}', 200);
        }),
      );

      await repository.listPublicWorks(
        page: 3,
        filters: const CatalogFilters(
          sort: CatalogSortOption.sales,
          direction: SortDirection.ascending,
          hasSubtitle: true,
          translationOnly: true,
        ),
      );

      expect(sent.url.path, '/api/works');
      expect(sent.url.queryParameters, {
        'order': 'dl_count',
        'sort': 'asc',
        'page': '3',
        'pageSize': '20',
        'subtitle': '1',
        'includeTranslationWorks': 'true',
      });
      expect(sent.headers.containsKey('authorization'), isFalse);
    });

    test(
      'loads Kikoeru popular shelf with the authenticated recommender',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 17,
                    'original_workno': 'RJ001234',
                    'title': 'Popular work',
                  },
                ],
                'pagination': {
                  'currentPage': 2,
                  'pageSize': 20,
                  'totalCount': 21,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.listPopularWorks(
          'session-token',
          page: 2,
        );

        expect(sent.method, 'POST');
        expect(sent.url.path, '/api/recommender/popular');
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(sent.body), {
          'keyword': '',
          'page': 2,
          'subtitle': 0,
        });
        expect(page.items.single.title, 'Popular work');
        expect(page.page, 2);
        expect(page.totalCount, 21);
      },
    );

    test(
      'popular shelf sends the active keyword and subtitle filter',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final works = body['subtitle'] == 1
                ? [
                    {
                      'id': 17,
                      'original_workno': 'RJ001234',
                      'title': '${body['keyword']} subtitle result',
                      'has_subtitle': true,
                    },
                  ]
                : [
                    {
                      'id': 18,
                      'original_workno': 'RJ001235',
                      'title': '${body['keyword']} unfiltered result',
                      'has_subtitle': false,
                    },
                  ];
            return http.Response(
              jsonEncode({
                'works': works,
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

        final page = await repository.listPopularWorks(
          'session-token',
          keyword: 'rain',
          page: 3,
          subtitle: true,
        );

        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(sent.body), {
          'keyword': 'rain',
          'page': 3,
          'subtitle': 1,
        });
        expect(page.items.single.title, 'rain subtitle result');
        expect(page.items.single.metadataJson, contains('"has_subtitle":true'));
      },
    );

    test(
      'loads personalized recommendations with the recommender UUID',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 23,
                    'original_workno': 'RJ002345',
                    'title': 'Recommended work',
                  },
                ],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 20,
                  'totalCount': 1,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.listPersonalizedRecommendations(
          'session-token',
          recommenderUuid: '00000000-0000-4000-8000-000000000001',
          keyword: '雨の夜',
          page: 0,
          subtitle: true,
        );

        expect(sent.method, 'POST');
        expect(sent.url.path, '/api/recommender/recommend-for-user');
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(sent.body), {
          'keyword': '雨の夜',
          'page': 1,
          'subtitle': 1,
          'recommenderUuid': '00000000-0000-4000-8000-000000000001',
        });
        expect(page.items.single.title, 'Recommended work');
        expect(page.page, 1);
        expect(page.totalCount, 1);
      },
    );

    test(
      'loads similar works for an item without a recommender UUID',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 24,
                    'original_workno': 'RJ002346',
                    'title': 'Similar work',
                  },
                ],
                'pagination': {
                  'currentPage': 3,
                  'pageSize': 20,
                  'totalCount': 61,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.listSimilarWorks(
          'session-token',
          '23',
          page: 3,
        );

        expect(sent.method, 'POST');
        expect(sent.url.path, '/api/recommender/item-neighbors');
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(sent.body), {
          'keyword': '',
          'page': 3,
          'subtitle': 0,
          'itemId': '23',
        });
        expect(page.items.single.title, 'Similar work');
        expect(page.page, 3);
        expect(page.totalCount, 61);
      },
    );

    test(
      'falls back to a valid source id when original work number is invalid',
      () async {
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 19,
                    'original_workno': 'not-an-rj',
                    'source_id': 'rj765432',
                    'title': 'Fallback identity',
                  },
                ],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 20,
                  'totalCount': 1,
                },
              }),
              200,
            ),
          ),
        );

        final page = await repository.listWorks('session-token');

        expect(page.items, hasLength(1));
        expect(page.items.single.sourceId, '19');
        expect(page.items.single.rj, 'RJ765432');
      },
    );

    test(
      'searches an encoded keyword with the observed query contract',
      () async {
        late http.Request sent;
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'works': [],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 20,
                  'totalCount': 0,
                },
              }),
              200,
            );
          }),
        );

        final page = await repository.search(
          'session-token',
          'rain / 雨',
          page: 1,
        );

        expect(sent.method, 'GET');
        expect(sent.url.pathSegments.take(2), ['api', 'search']);
        expect(sent.url.pathSegments.last, 'rain / 雨');
        expect(sent.url.queryParameters, {
          'order': 'create_date',
          'sort': 'desc',
          'page': '1',
          'pageSize': '20',
          'subtitle': '0',
          'includeTranslationWorks': 'true',
        });
        expect(sent.headers['authorization'], 'Bearer session-token');
        expect(page.items, isEmpty);
      },
    );

    test('applies Kikoeru sort and discovery filters to search', () async {
      late http.Request sent;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(
            '{"works":[],"pagination":{"currentPage":2,"pageSize":20,"totalCount":40}}',
            200,
          );
        }),
      );

      await repository.search(
        null,
        '',
        page: 2,
        filters: const CatalogFilters(
          sort: CatalogSortOption.reviewCount,
          direction: SortDirection.ascending,
          hasSubtitle: true,
          translationOnly: true,
          randomSeed: 91,
        ),
      );

      expect(sent.url.queryParameters, {
        'order': 'review_count',
        'sort': 'asc',
        'page': '2',
        'pageSize': '20',
        'subtitle': '1',
        'includeTranslationWorks': 'true',
      });
    });

    test(
      'public search, detail and tracks omit authorization when signed out',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/search/rain') {
              return http.Response('{"works":[]}', 200);
            }
            if (request.url.path == '/api/work/17') {
              return http.Response(
                '{"id":17,"original_workno":"RJ001234","title":"Rain"}',
                200,
              );
            }
            return http.Response('[]', 200);
          }),
        );
        await repository.search(null, 'rain');
        await repository.getWork(null, '17');
        await repository.getTracks(null, '17');
        expect(
          requests.map(
            (request) => request.headers.containsKey('authorization'),
          ),
          everyElement(isFalse),
        );
      },
    );

    test(
      'retries public work details without an expired authorization token',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.headers.containsKey('authorization')) {
              return http.Response('expired', 401);
            }
            return http.Response(
              '{"id":17,"source_id":"RJ001234","title":"Rain"}',
              200,
            );
          }),
        );

        final work = await repository.getWork('expired-token', '17');

        expect(work.rj, 'RJ001234');
        expect(requests, hasLength(2));
        expect(requests.first.headers['authorization'], 'Bearer expired-token');
        expect(requests.last.headers.containsKey('authorization'), isFalse);
      },
    );

    test(
      'retries public tracks without an expired authorization token',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.headers.containsKey('authorization')) {
              return http.Response('expired', 403);
            }
            return http.Response(
              '[{"title":"Voice.mp3","type":"audio","streamUrl":"https://media.test/voice.mp3"}]',
              200,
            );
          }),
        );

        final tracks = await repository.getTracks('expired-token', '17');

        expect(tracks.single.title, 'Voice.mp3');
        expect(requests, hasLength(2));
        expect(requests.first.headers['authorization'], 'Bearer expired-token');
        expect(requests.last.headers.containsKey('authorization'), isFalse);
      },
    );

    test(
      'loads work details and flattens track nodes with a hash stream URL',
      () async {
        final requests = <http.Request>[];
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/work/17') {
              return http.Response(
                jsonEncode({
                  'id': 17,
                  'source_id': 'RJ001234',
                  'title': 'Rainy Evening',
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode([
                {
                  'title': 'Main',
                  'type': 'folder',
                  'children': [
                    {
                      'title': 'Whisper.mp3',
                      'fileType': 'audio',
                      'duration': 3600.5,
                      'hash': 'track-hash',
                    },
                  ],
                },
              ]),
              200,
            );
          }),
        );

        final work = await repository.getWork('session-token', '17');
        final tracks = await repository.getTracks('session-token', '17');

        expect(requests.first.url.queryParameters, {'v': '2'});
        expect(requests.first.headers['authorization'], 'Bearer session-token');
        expect(requests.last.url.path, '/api/tracks/17');
        expect(requests.last.headers['authorization'], 'Bearer session-token');
        expect(work.rj, 'RJ001234');
        expect(tracks, hasLength(2));
        expect(tracks.first.type, 'folder');
        expect(tracks.last.parentKey, tracks.first.trackKey);
        expect(tracks.last.type, 'audio');
        expect(tracks.last.duration, const Duration(milliseconds: 3600500));
        expect(
          tracks.last.streamUrl,
          'https://api.test/api/media/stream/track-hash',
        );
      },
    );

    test('accepts the API track tree as a root JSON list', () async {
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode([
              {
                'title': 'Voice',
                'type': 'audio',
                'streamUrl': 'https://media.test/voice.mp3',
              },
            ]),
            200,
          ),
        ),
      );

      final tracks = await repository.getTracks('session-token', '17');

      expect(tracks, hasLength(1));
      expect(tracks.single.title, 'Voice');
    });

    test(
      'parses millisecond durations and byte sizes from track aliases',
      () async {
        final repository = AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode([
                {
                  'title': 'Voice.mp3',
                  'type': 'file',
                  'mime_type': 'audio/mpeg',
                  'duration_ms': '12500',
                  'file_size': '2 KB',
                },
              ]),
              200,
            ),
          ),
        );

        final tracks = await repository.getTracks(null, '17');

        expect(tracks.single.duration, const Duration(milliseconds: 12500));
        expect(tracks.single.fileSizeBytes, 2048);
        expect(tracks.single.mimeType, 'audio/mpeg');
      },
    );

    test('rejects non-success responses', () async {
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((_) async => http.Response('offline', 503)),
      );

      await expectLater(
        repository.getCurrentUser('session-token'),
        throwsA(isA<AsmrOneHttpException>()),
      );
    });
  });
}
