import 'dart:convert';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/account/asmr_one_account_screen.dart';
import 'package:asmr_client/app/main_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MemoryTokenStore implements AccountTokenStore {
  String? value;
  int clearCount = 0;

  @override
  Future<void> clear() async {
    clearCount++;
    value = null;
  }

  @override
  Future<String?> readToken() async => value;

  @override
  Future<void> saveToken(String token) async => value = token;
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

  AsmrOneAccountController controller({
    required AsmrOneRepository repository,
    _MemoryTokenStore? store,
  }) => AsmrOneAccountController(
    repository: repository,
    sessionStore: store ?? _MemoryTokenStore(),
    works: works,
    database: database,
  );

  testWidgets('account form stores login token and offers catalog sync', (
    tester,
  ) async {
    final store = _MemoryTokenStore();
    final account = controller(
      store: store,
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'token': 'secure-token',
              'user': {'name': 'listener'},
            }),
            200,
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AsmrOneAccountScreen(controller: account)),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('asmr-one-name')),
      'listener',
    );
    await tester.enterText(
      find.byKey(const ValueKey('asmr-one-password')),
      'secret',
    );
    await tester.tap(find.byKey(const ValueKey('asmr-one-login')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pumpAndSettle();

    expect(store.value, 'secure-token');
    expect(find.text('已登录：listener'), findsOneWidget);
    expect(find.byKey(const ValueKey('asmr-one-sync')), findsOneWidget);
    account.dispose();
  });

  test('startup automatically syncs the three local term catalogs', () async {
    final store = _MemoryTokenStore();
    final requests = <http.Request>[];
    final account = AsmrOneAccountController(
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          if (request.method == 'POST' && request.url.path == '/api/auth/me') {
            return http.Response(
              jsonEncode({
                'token': 'guest-token',
                'user': {'name': 'guest'},
              }),
              200,
            );
          }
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
              {'id': 'voice-id', 'name': '夜見ねむ', 'i18n': {}},
            ],
            _ => throw StateError('Unexpected path ${request.url.path}'),
          };
          return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        }),
      ),
      sessionStore: store,
      works: works,
      database: database,
      autoSyncCatalogTerms: true,
    );

    await account.loadSession();
    await account.syncCatalogTerms();

    expect(store.value, isNull);
    expect(requests.map((request) => request.url.path).toSet(), {
      '/api/auth/me',
      '/api/tags',
      '/api/circles',
      '/api/vas',
    });
    expect(
      await works.suggestCatalogTerms(
        sourceKey: 'asmr-one',
        kind: CatalogTermKind.tag,
        query: 'works',
      ),
      ['3D Works'],
    );
    final requestCount = requests.length;
    await account.syncCatalogTerms();
    expect(requests, hasLength(requestCount));
    account.dispose();
  });

  testWidgets('account fields expose Android autofill hints', (tester) async {
    final account = controller(
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AsmrOneAccountScreen(controller: account)),
      ),
    );

    final nameField = tester.widget<TextField>(
      find.byKey(const ValueKey('asmr-one-name')),
    );
    final passwordField = tester.widget<TextField>(
      find.byKey(const ValueKey('asmr-one-password')),
    );
    expect(nameField.autofillHints, contains(AutofillHints.username));
    expect(passwordField.autofillHints, contains(AutofillHints.password));
    account.dispose();
  });

  test(
    'startup session load reads local token without network validation',
    () async {
      final store = _MemoryTokenStore()..value = 'saved-token';
      var requests = 0;
      final account = controller(
        store: store,
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((_) async {
            requests++;
            return http.Response('offline', 503);
          }),
        ),
      );

      await account.loadSession();

      expect(account.token, 'saved-token');
      expect(requests, 0);
      account.dispose();
    },
  );

  testWidgets('MainShell loads saved token before the account sheet opens', (
    tester,
  ) async {
    final store = _MemoryTokenStore()..value = 'startup-token';
    var requests = 0;
    final account = controller(
      store: store,
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((_) async {
          requests++;
          return http.Response('offline', 503);
        }),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: MainShell(accountController: account)),
    );
    await tester.pump();
    expect(account.token, 'startup-token');
    expect(requests, 0);
  });

  test(
    'transient session validation failure preserves the saved token',
    () async {
      final store = _MemoryTokenStore()..value = 'saved-token';
      final account = controller(
        store: store,
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((_) async => http.Response('offline', 503)),
        ),
      );
      await account.loadSession();

      await account.validateSession();

      expect(account.token, 'saved-token');
      expect(store.value, 'saved-token');
      expect(store.clearCount, 0);
      expect(account.error, contains('无法验证'));
      account.dispose();
    },
  );

  test(
    'Eara favorite reuses the owned other-source playlist and saves locally',
    () async {
      final requests = <http.Request>[];
      final account =
          controller(
              repository: AsmrOneRepository(
                baseUri: Uri.parse('https://api.test'),
                client: MockClient((request) async {
                  requests.add(request);
                  if (request.url.path ==
                      '/api/playlist/add-works-to-playlist') {
                    return http.Response('{"success":true}', 200);
                  }
                  return http.Response('unexpected request', 500);
                }),
              ),
            )
            ..token = 'session-token'
            ..userName = 'listener'
            ..cloudPlaylists = const [
              AsmrOnePlaylist(
                id: 'other-source',
                name: '来自其他源',
                userName: 'listener',
              ),
            ];
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-17',
          rj: 'RJ001234',
          title: 'Eara work',
        ),
      );
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '17',
          rj: 'RJ001234',
          title: 'ASMR.ONE work',
        ),
      );

      final added = await account.setEaraFavorite('RJ001234', true);

      expect(added, isTrue);
      expect((await works.getWork('RJ001234'))!.localFavoriteSources, {'eara'});
      expect(requests.map((request) => request.url.path), [
        '/api/playlist/add-works-to-playlist',
      ]);
      expect(jsonDecode(requests.last.body), {
        'id': 'other-source',
        'works': ['17'],
      });
      account.dispose();
    },
  );

  test(
    'Eara favorite does not query membership or add twice when already synced',
    () async {
      final requests = <http.Request>[];
      final account =
          controller(
              repository: AsmrOneRepository(
                baseUri: Uri.parse('https://api.test'),
                client: MockClient((request) async {
                  requests.add(request);
                  if (request.url.path ==
                      '/api/playlist/add-works-to-playlist') {
                    return http.Response('{"success":true}', 200);
                  }
                  return http.Response('unexpected request', 500);
                }),
              ),
            )
            ..token = 'session-token'
            ..userName = 'listener'
            ..cloudPlaylists = const [
              AsmrOnePlaylist(
                id: 'other-source',
                name: '来自其他源',
                userName: 'listener',
              ),
            ];
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-19',
          rj: 'RJ001236',
          title: 'Eara work',
        ),
      );
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '19',
          rj: 'RJ001236',
          title: 'ASMR.ONE work',
        ),
      );

      expect(await account.setEaraFavorite('RJ001236', true), isTrue);
      expect(await account.setEaraFavorite('RJ001236', true), isFalse);

      expect(requests.map((request) => request.url.path), [
        '/api/playlist/add-works-to-playlist',
      ]);
      account.dispose();
    },
  );

  test(
    'Eara favorite remains local and silent when cloud lookup fails',
    () async {
      final account = controller(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((_) async => http.Response('offline', 503)),
        ),
      )..token = 'session-token';
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-18',
          rj: 'RJ001235',
          title: 'Offline Eara work',
        ),
      );

      final added = await account.setEaraFavorite('RJ001235', true);

      expect(added, isFalse);
      expect((await works.getWork('RJ001235'))!.localFavoriteSources, {'eara'});
      account.dispose();
    },
  );

  test(
    'ASMR.ONE favorite is persisted locally before official sync can fail',
    () async {
      final account =
          controller(
              repository: AsmrOneRepository(
                baseUri: Uri.parse('https://api.test'),
                client: MockClient((_) async => http.Response('offline', 503)),
              ),
            )
            ..token = 'session-token'
            ..userName = 'listener'
            ..cloudPlaylists = const [
              AsmrOnePlaylist(
                id: 'liked',
                name: '__SYS_PLAYLIST_LIKED',
                userName: 'listener',
              ),
            ];
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '19',
          rj: 'RJ001236',
          title: 'ASMR.ONE work',
        ),
      );

      expect(await account.setAsmrOneFavorite('RJ001236', true), isFalse);

      expect((await works.getWork('RJ001236'))!.localFavoriteSources, {
        'local',
      });
      account.dispose();
    },
  );

  test('ASMR.ONE favorite writes marked progress for the official review collection', () async {
    final requests = <http.Request>[];
    final account = controller(
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      ),
    )..token = 'session-token';
    await works.upsertSourceWork(
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '27',
        rj: 'RJ001237',
        title: 'Cloud favourite',
      ),
    );

    expect(await account.setAsmrOneFavorite('RJ001237', true), isTrue);
    expect(requests.map((request) => request.url.path), ['/api/review']);
    expect(requests.single.method, 'PUT');
    expect(jsonDecode(requests.single.body), {
      'work_id': 27,
      'progress': 'marked',
    });
    expect(
      (await works.getWork('RJ001237'))!.localFavoriteSources,
      contains('local'),
    );
    expect(account.hasOfficialFavourite('RJ001237'), isTrue);
    account.dispose();
  });

  test(
    'official favourite can be removed without removing local favorite',
    () async {
      final requests = <http.Request>[];
      final account = controller(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
      )..token = 'session-token';
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '29',
          rj: 'RJ001239',
          title: 'Official folder only',
        ),
      );
      await works.setFavorite('RJ001239', true, sourceKey: 'local');

      expect(
        await account.setAsmrOneOfficialFavourite('RJ001239', true),
        isTrue,
      );
      expect(
        await account.setAsmrOneOfficialFavourite('RJ001239', false),
        isTrue,
      );

      expect(requests.map((request) => request.method), ['PUT', 'DELETE']);
      expect(requests.map((request) => request.url.path), [
        '/api/review',
        '/api/review',
      ]);
      expect(jsonDecode(requests.first.body), {
        'work_id': 29,
        'progress': 'marked',
      });
      expect(account.hasOfficialFavourite('RJ001239'), isFalse);
      expect(
        (await works.getWork('RJ001239'))!.localFavoriteSources,
        contains('local'),
      );
      account.dispose();
    },
  );

  test(
    'unfavoriting preserves a personal review in official favourites',
    () async {
      final requests = <http.Request>[];
      final account = controller(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
      )..token = 'session-token';
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '28',
          rj: 'RJ001238',
          title: 'Reviewed cloud work',
        ),
      );
      await works.setFavorite('RJ001238', true);
      await works.setPersonalReview(
        'RJ001238',
        rating: 4,
        reviewText: 'Keep this note.',
      );

      expect(await account.setAsmrOneFavorite('RJ001238', false), isTrue);

      expect(jsonDecode(requests.single.body), {
        'work_id': 28,
        'progress': null,
      });
      final work = await works.getWork('RJ001238');
      expect(work!.localFavoriteSources, isNot(contains('local')));
      expect(work.personalReview, 'Keep this note.');
      account.dispose();
    },
  );

  test('personal reviews import and save with ASMR.ONE', () async {
    final requests = <http.Request>[];
    final account = controller(
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/review' && request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'works': [
                  {
                    'id': 1234,
                    'original_workno': 'RJ001234',
                    'title': 'Reviewed work',
                    'rating': 4.5,
                    'review_text': 'Good atmosphere.',
                  },
                ],
                'pagination': {
                  'currentPage': 1,
                  'pageSize': 100,
                  'totalCount': 1,
                },
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      ),
    )..token = 'session-token';

    await account.syncPersonalReviews();
    final imported = await works.getWork('RJ001234');
    expect(imported?.personalRating, 4.5);
    expect(imported?.personalReview, 'Good atmosphere.');

    final synced = await account.setPersonalReview(
      'RJ001234',
      rating: 3.5,
      reviewText: 'Still a good listen.',
    );
    expect(synced, isTrue);
    expect((await works.getWork('RJ001234'))?.personalRating, 3.5);
    expect(requests.map((request) => request.method), ['GET', 'PUT']);
    expect(jsonDecode(requests.last.body), {
      'work_id': 1234,
      'rating': 3.5,
      'review_text': 'Still a good listen.',
      'progress': null,
    });
    account.dispose();
  });

  test(
    'editing an official favorite review keeps it in the review collection',
    () async {
      final requests = <http.Request>[];
      final account = controller(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
      )..token = 'session-token';
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '38',
          rj: 'RJ001238',
          title: 'Reviewed official favorite',
        ),
      );

      await account.setAsmrOneOfficialFavourite('RJ001238', true);
      await account.setPersonalReview(
        'RJ001238',
        rating: 4,
        reviewText: 'Still a favorite.',
      );

      expect(jsonDecode(requests.last.body), {
        'work_id': 38,
        'rating': 4,
        'review_text': 'Still a favorite.',
        'progress': 'marked',
      });
      account.dispose();
    },
  );

  test(
    'cloud favorites load unfiltered review-route results from every page',
    () async {
      final loadedFavouritePages = <int>[];
      final favouriteFilters = <String?>[];
      final loadedPlaylistPages = <int>[];
      final account =
          controller(
              repository: AsmrOneRepository(
                baseUri: Uri.parse('https://api.test'),
                client: MockClient((request) async {
                  if (request.url.path == '/api/playlist/get-playlists') {
                    final page = int.parse(
                      request.url.queryParameters['page']!,
                    );
                    loadedPlaylistPages.add(page);
                    return http.Response(
                      jsonEncode({
                        'playlists': [
                          page == 1
                              ? {
                                  'id': 'night',
                                  'name': 'Night sounds',
                                  'userName': 'listener',
                                }
                              : {
                                  'id': 'liked',
                                  'name': '__SYS_PLAYLIST_LIKED',
                                  'userName': 'listener',
                                },
                        ],
                        'pagination': {
                          'currentPage': page,
                          'pageSize': 100,
                          'totalCount': 101,
                        },
                      }),
                      200,
                    );
                  }
                  if (request.url.path == '/api/review') {
                    final page = int.parse(
                      request.url.queryParameters['page']!,
                    );
                    loadedFavouritePages.add(page);
                    favouriteFilters.add(request.url.queryParameters['filter']);
                    return http.Response(
                      jsonEncode({
                        'works': [
                          {
                            'id': page == 1 ? 801 : 802,
                            'original_workno': page == 1
                                ? 'RJ008001'
                                : 'RJ008002',
                            'title': page == 1
                                ? 'First favorite'
                                : 'Last favorite',
                            'rating': page == 1 ? 4.5 : null,
                            'review_text': page == 1 ? 'A cloud review' : null,
                            if (page == 2) 'progress': 'listening',
                          },
                        ],
                        'pagination': {
                          'currentPage': page,
                          'pageSize': 20,
                          'totalCount': 21,
                        },
                      }),
                      200,
                    );
                  }
                  return http.Response('{}', 200);
                }),
              ),
            )
            ..token = 'session-token'
            ..userName = 'listener';

      await works.cacheAccountPlaylists('asmr-one', [
        {
          'playlist_id': 'night',
          'name': 'Night sounds',
          'metadata_json':
              '{"id":"night","name":"Night sounds","userName":"listener"}',
        },
      ]);
      await account.loadCloudPlaylists();

      expect(account.selectedCloudPlaylistId, '__OFFICIAL_FAVOURITES__');
      expect(account.cloudPlaylists.map((playlist) => playlist.id), [
        'night',
        'liked',
      ]);
      expect(loadedPlaylistPages, [1, 2]);
      expect(loadedFavouritePages, [1, 2]);
      expect(favouriteFilters, [null, null]);
      expect(account.cloudPlaylistWorks.map((work) => work.rj).toList(), [
        'RJ008001',
        'RJ008002',
      ]);
      expect(account.cloudPlaylistWorks.first.personalRating, 4.5);
      expect(account.cloudPlaylistWorks.first.personalReview, 'A cloud review');
      account.dispose();
    },
  );

  test(
    'failed catalog page resumes there and keeps local favorite state',
    () async {
      final seenPages = <int>[];
      var failSecondPage = true;
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/me') {
            return http.Response(jsonEncode({'name': 'listener'}), 200);
          }
          if (request.url.path == '/api/works') {
            final page = int.parse(request.url.queryParameters['page']!);
            seenPages.add(page);
            if (page == 2 && failSecondPage) {
              return http.Response('offline', 503);
            }
            return http.Response(
              jsonEncode({
                'works': page == 1
                    ? [
                        {
                          'id': 17,
                          'original_workno': 'RJ001234',
                          'title': 'Rainy Evening',
                        },
                      ]
                    : [],
                'pagination': {
                  'currentPage': page,
                  'pageSize': 1,
                  'totalCount': 2,
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/tracks/17') {
            return http.Response('[]', 200);
          }
          if (request.url.path == '/api/work/17') {
            return http.Response(
              jsonEncode({
                'id': 17,
                'original_workno': 'RJ001234',
                'title': 'Rainy Evening',
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      final store = _MemoryTokenStore()..value = 'session-token';
      final account = controller(repository: repository, store: store);
      await account.loadSession();
      await works.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'jp-17',
          rj: 'RJ001234',
          title: 'Local Eara copy',
        ),
      );
      await works.setFavorite('RJ001234', true);

      await account.syncCatalog();

      var work = await works.getWork('RJ001234');
      expect(account.error, contains('第 2 页'));
      expect(work!.isFavorite, isTrue);
      expect(work.sourceWorks, hasLength(2));
      var runs = await database.database.query(
        'sync_runs',
        where: "source_key = 'asmr-one' AND status = 'failed'",
      );
      expect(runs.single['cursor'], '2');

      failSecondPage = false;
      await account.syncCatalog();

      expect(seenPages, [1, 2, 2]);
      runs = await database.database.query(
        'sync_runs',
        where: "source_key = 'asmr-one' AND status = 'completed'",
      );
      expect(runs, hasLength(1));
      expect(runs.single['cursor'], '3');
      work = await works.getWork('RJ001234');
      expect(work!.isFavorite, isTrue);
      expect(work.sourceWorks, hasLength(2));

      await account.syncCatalog();

      expect(seenPages, [1, 2, 2, 1, 2]);
      runs = await database.database.query(
        'sync_runs',
        where: "source_key = 'asmr-one' AND status = 'failed'",
      );
      expect(runs, isEmpty);
      account.dispose();
    },
  );
}
