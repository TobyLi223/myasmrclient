import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> saveToken(String token) async {}
}

void main() {
  setUpAll(sqfliteFfiInit);

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          if (call.method == 'getTemporaryDirectory') {
            return Directory.systemTemp.path;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  late AppDatabase database;
  late WorkRepository works;
  late AsmrOneAccountController account;
  late AppSettingsController settings;
  late http.Client client;
  var similarRequests = 0;
  var detailRequests = 0;
  var failSimilarRequests = false;

  const original = Work(
    rj: 'RJ001111',
    title: 'Original work',
    sourceWorks: [
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '101',
        rj: 'RJ001111',
        title: 'Original work',
      ),
    ],
    isFavorite: false,
  );

  const similarResponse = {
    'works': [
      {
        'id': 202,
        'original_workno': 'RJ002222',
        'title': 'Similar work',
        'mainCoverUrl': 'https://covers.test/202.jpg',
      },
      {
        'id': 303,
        'original_workno': 'RJ003333',
        'title': 'Different work',
        'mainCoverUrl': 'https://covers.test/303.jpg',
      },
    ],
    'pagination': {'currentPage': 1, 'pageSize': 20, 'totalCount': 1},
  };

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    works = WorkRepository(database: database);
    similarRequests = 0;
    detailRequests = 0;
    failSimilarRequests = false;
    client = MockClient((request) async {
      if (request.url.path == '/api/recommender/item-neighbors') {
        similarRequests++;
        expect(request.headers['authorization'], 'Bearer sample-token');
        expect(jsonDecode(request.body)['itemId'], '101');
        return failSimilarRequests
            ? http.Response('Unavailable', 503)
            : http.Response(jsonEncode(similarResponse), 200);
      }
      if (request.url.path == '/api/tracks/202') {
        return http.Response('[]', 200);
      }
      if (request.url.path == '/api/work/202') {
        detailRequests++;
        return http.Response(
          jsonEncode({
            'id': 202,
            'original_workno': 'RJ002222',
            'title': 'Similar detail work',
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });
    final remote = AsmrOneRepository(
      baseUri: Uri.parse('https://api.test'),
      client: client,
    );
    account = AsmrOneAccountController(
      repository: remote,
      sessionStore: _TokenStore(),
      works: works,
      database: database,
    )..token = 'sample-token';
    settings = AppSettingsController(AppSettingsRepository(database: database));
  });

  tearDown(() async {
    account.dispose();
    settings.dispose();
    client.close();
    await database.close();
  });

  Future<void> pumpDetail(
    WidgetTester tester, {
    bool similarWorksEnabled = true,
  }) async {
    settings.settings = AppSettings(showSimilarWorks: similarWorksEnabled);
    await tester.pumpWidget(
      MaterialApp(
        home: AppSettingsScope(
          controller: settings,
          child: WorkDetailScreen(
            work: original,
            repository: works,
            onChanged: () async {},
            account: account,
            favoriteSourceKey: 'asmr-one',
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('loads similar works using the ASMR.ONE source item id', (
    tester,
  ) async {
    await pumpDetail(tester);

    expect(similarRequests, 1);
    expect(find.text('相似作品'), findsOneWidget);
    expect(find.text('Similar work'), findsOneWidget);
    expect(find.byKey(const ValueKey('similar-work-RJ002222')), findsOneWidget);
  });

  testWidgets('setting hides the similar works section and request', (
    tester,
  ) async {
    await pumpDetail(tester, similarWorksEnabled: false);

    expect(similarRequests, 0);
    expect(find.text('相似作品'), findsNothing);
  });

  testWidgets(
    'global keyword filter updates similar works without refetching',
    (tester) async {
      await pumpDetail(tester);
      expect(find.text('Similar work'), findsOneWidget);
      expect(find.text('Different work'), findsOneWidget);

      settings.settings = const AppSettings(globalFilterText: 'similar');
      settings.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.text('Similar work'), findsOneWidget);
      expect(find.text('Different work'), findsNothing);
      expect(similarRequests, 1);

      settings.settings = const AppSettings();
      settings.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.text('Similar work'), findsOneWidget);
      expect(find.text('Different work'), findsOneWidget);
      expect(similarRequests, 1);
    },
  );

  testWidgets('shows a retry action when similar works cannot load', (
    tester,
  ) async {
    failSimilarRequests = true;
    await pumpDetail(tester);

    expect(find.text('相似作品暂时无法加载'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(similarRequests, 1);
  });

  testWidgets('tapping a similar work opens its ASMR.ONE detail', (
    tester,
  ) async {
    await pumpDetail(tester);
    await tester.tap(find.byKey(const ValueKey('similar-work-RJ002222')));

    final destinationHeading = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('RJ002222'),
    );
    for (
      var attempt = 0;
      attempt < 20 && destinationHeading.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pumpAndSettle();
    }
    expect(destinationHeading, findsOneWidget);
    expect(detailRequests, 1);
    final cachedSimilar = await tester.runAsync(
      () => works.getWork('RJ002222'),
    );
    expect(cachedSimilar?.title, 'Similar detail work');
  });
}
