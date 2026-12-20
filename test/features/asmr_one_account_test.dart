import 'dart:convert';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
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
    await tester.pumpAndSettle();

    expect(store.value, 'secure-token');
    expect(find.text('已登录：listener'), findsOneWidget);
    expect(find.byKey(const ValueKey('asmr-one-sync')), findsOneWidget);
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
