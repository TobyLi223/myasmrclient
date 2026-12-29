import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/app/route_names.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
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

class _RecordingNavigatorObserver extends NavigatorObserver {
  final pushedRouteNames = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRouteNames.add(route.settings.name);
    super.didPush(route, previousRoute);
  }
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
  late _RecordingNavigatorObserver navigatorObserver;
  var similarRequests = 0;
  var tracksRequests = 0;
  var detailRequests = 0;
  var failSimilarRequests = false;
  Completer<void>? releaseSimilarTracks;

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
    tracksRequests = 0;
    detailRequests = 0;
    failSimilarRequests = false;
    releaseSimilarTracks = null;
    navigatorObserver = _RecordingNavigatorObserver();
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
        tracksRequests++;
        await releaseSimilarTracks?.future;
        return http.Response('[]', 200);
      }
      if (request.url.path == '/api/work/202') {
        detailRequests++;
        await releaseSimilarTracks?.future;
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
        navigatorObservers: [navigatorObserver],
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

  Future<void> scrollToSimilarWorks(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('相似作品'), 180);
    await tester.pumpAndSettle();
  }

  testWidgets('loads similar works using the ASMR.ONE source item id', (
    tester,
  ) async {
    await pumpDetail(tester);
    await scrollToSimilarWorks(tester);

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
    'shows Eara recommendations for an Eara-only work without login',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const earaOnly = Work(
        rj: 'RJ009999',
        title: 'Eara-only work',
        sourceWorks: [
          SourceWork(
            sourceKey: 'eara',
            sourceId: 'eara-999',
            rj: 'RJ009999',
            title: 'Eara-only work',
          ),
        ],
        isFavorite: false,
      );
      settings.settings = const AppSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: AppSettingsScope(
            controller: settings,
            child: WorkDetailScreen(
              work: earaOnly,
              repository: works,
              onChanged: () async {},
              onLoadSimilarWorks: (work) async {
                expect(work.rj, 'RJ009999');
                return const [
                  SourceWork(
                    sourceKey: 'eara',
                    sourceId: 'RJ008888',
                    rj: 'RJ008888',
                    title: 'Eara recommended work',
                    coverUrl: 'https://covers.test/eara-recommendation.jpg',
                  ),
                ];
              },
              favoriteSourceKey: 'eara',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('相似作品'), findsOneWidget);
      expect(find.text('Eara recommended work'), findsOneWidget);
      expect(similarRequests, 0);
    },
  );

  testWidgets('ignores stale similar results after switching works', (
    tester,
  ) async {
    const first = Work(
      rj: 'RJ009991',
      title: 'First work',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-first',
          rj: 'RJ009991',
          title: 'First work',
        ),
      ],
      isFavorite: false,
    );
    const second = Work(
      rj: 'RJ009992',
      title: 'Second work',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-second',
          rj: 'RJ009992',
          title: 'Second work',
        ),
      ],
      isFavorite: false,
    );
    final firstResult = Completer<List<SourceWork>>();
    final secondResult = Completer<List<SourceWork>>();
    var loadCalls = 0;

    Future<List<SourceWork>> loadSimilar(Work work) {
      loadCalls++;
      return work.rj == first.rj ? firstResult.future : secondResult.future;
    }

    Future<void> pumpWork(Work work) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AppSettingsScope(
            controller: settings,
            child: WorkDetailScreen(
              key: const ValueKey('reused-detail'),
              work: work,
              repository: works,
              onChanged: () async {},
              onLoadSimilarWorks: loadSimilar,
              favoriteSourceKey: 'eara',
            ),
          ),
        ),
      );
      await tester.pump();
    }

    settings.settings = const AppSettings();
    await pumpWork(first);
    expect(loadCalls, 1);
    await pumpWork(second);
    expect(loadCalls, 2);

    secondResult.complete(const [
      SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-new-similar',
        rj: 'RJ009993',
        title: 'Second similar work',
      ),
    ]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Second similar work'), 180);
    expect(find.text('Second similar work'), findsOneWidget);

    firstResult.complete(const [
      SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-old-similar',
        rj: 'RJ009994',
        title: 'Stale first similar work',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Second similar work'), findsOneWidget);
    expect(find.text('Stale first similar work'), findsNothing);
  });

  testWidgets(
    'global keyword filter updates similar works without refetching',
    (tester) async {
      await pumpDetail(tester);
      await scrollToSimilarWorks(tester);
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
    await scrollToSimilarWorks(tester);

    expect(find.text('相似作品暂时无法加载'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(similarRequests, 1);
  });

  testWidgets('tapping a similar work opens its ASMR.ONE detail', (
    tester,
  ) async {
    await pumpDetail(tester);
    await scrollToSimilarWorks(tester);
    final similarWork = find.byKey(const ValueKey('similar-work-RJ002222'));
    await tester.ensureVisible(similarWork);
    await tester.pumpAndSettle();
    await tester.tap(similarWork);

    await tester.pump(const Duration(milliseconds: 500));
    expect(navigatorObserver.pushedRouteNames, contains(workDetailRouteName));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    for (var attempt = 0; attempt < 20 && detailRequests == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(navigatorObserver.pushedRouteNames, contains(workDetailRouteName));
    expect(detailRequests, 1);
    final cachedSimilar = await tester.runAsync(() async {
      for (var attempt = 0; attempt < 20; attempt++) {
        final cached = await works.getWork('RJ002222');
        if (cached?.title == 'Similar detail work') return cached;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      return null;
    });
    expect(cachedSimilar?.title, 'Similar detail work');
    await tester.pump();
    Navigator.of(tester.element(find.byType(WorkDetailScreen).last)).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('opens a similar work before its detail requests finish', (
    tester,
  ) async {
    await pumpDetail(tester);
    await scrollToSimilarWorks(tester);
    final similarWork = find.byKey(const ValueKey('similar-work-RJ002222'));
    await tester.ensureVisible(similarWork);
    await tester.pumpAndSettle();
    final releaseTracks = Completer<void>();
    releaseSimilarTracks = releaseTracks;

    await tester.tap(similarWork);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();

    expect(tracksRequests, 1);
    final routeOpenedBeforeTrackLoad = navigatorObserver.pushedRouteNames
        .contains(workDetailRouteName);

    releaseTracks.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    for (var attempt = 0; attempt < 20 && detailRequests == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(routeOpenedBeforeTrackLoad, isTrue);
    expect(detailRequests, 1);
    final cachedSimilar = await tester.runAsync(() async {
      for (var attempt = 0; attempt < 20; attempt++) {
        final cached = await works.getWork('RJ002222');
        if (cached != null) return cached;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      return null;
    });
    expect(cachedSimilar?.title, 'Similar detail work');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    Navigator.of(tester.element(find.byType(WorkDetailScreen).last)).pop();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'detail shows only its current source and ASMR.ONE while retaining cached sources',
    (tester) async {
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '202',
        rj: 'RJ002222',
        title: 'Similar work',
      );
      final tracks = Completer<SourceWork>();
      const earaTrack = TrackNode(
        trackKey: 'eara-track',
        parentKey: null,
        title: 'Cached Eara track',
        type: 'audio',
        sortOrder: 0,
      );
      const japaneseTrack = TrackNode(
        trackKey: 'main-audio',
        parentKey: null,
        title: 'Cached Japanese ASMR track',
        type: 'audio',
        streamUrl: 'https://v.weeab0o.xyz/fixture-track.m3u8',
        sortOrder: 0,
      );
      await tester.runAsync(() async {
        await works.upsertSourceWork(
          const SourceWork(
            sourceKey: 'eara',
            sourceId: 'cached-eara-202',
            rj: 'RJ002222',
            title: 'Cached Eara edition',
            tracks: [earaTrack],
          ),
        );
        await works.upsertSourceWork(
          const SourceWork(
            sourceKey: 'japanese-asmr',
            sourceId: 'cached-japanese-202',
            rj: 'RJ002222',
            title: 'Japanese ASMR edition',
            metadataJson:
                '{"description":"Japanese ASMR description",'
                '"descriptionImages":["https://images.test/ja-description.jpg"]}',
            tracks: [japaneseTrack],
          ),
        );
        await works.setFavorite('RJ002222', true, sourceKey: 'asmr-one');
      });
      final cachedWork = await tester.runAsync(() => works.getWork('RJ002222'));
      expect(
        cachedWork?.sourceWorks
            .firstWhere((cachedSource) => cachedSource.sourceKey == 'eara')
            .tracks
            .single
            .title,
        'Cached Eara track',
        reason: 'the fixture should persist the Eara track',
      );
      expect(
        cachedWork?.sourceWorks
            .firstWhere(
              (cachedSource) => cachedSource.sourceKey == 'japanese-asmr',
            )
            .tracks
            .single
            .streamUrl,
        'https://v.weeab0o.xyz/fixture-track.m3u8',
        reason: 'the fixture should persist the Japanese ASMR audio track',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: const Work(
              rj: 'RJ002222',
              title: 'Similar work',
              sourceWorks: [source],
              isFavorite: false,
            ),
            repository: works,
            onChanged: () async {},
            initialSourceKey: 'asmr-one',
            onLoadSourceTracks: (_) => tracks.future,
            favoriteSourceKey: 'asmr-one',
          ),
        ),
      );
      await tester.pump();

      final favoriteIcon = find.descendant(
        of: find.byKey(const ValueKey('work-detail-favorite-scrim')),
        matching: find.byType(Icon),
      );
      var favoriteRestored = false;
      for (var attempt = 0; attempt < 20 && !favoriteRestored; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        favoriteRestored =
            favoriteIcon.evaluate().length == 1 &&
            tester.widget<Icon>(favoriteIcon).icon == Icons.bookmark;
      }
      expect(
        favoriteRestored,
        isTrue,
        reason: 'the cached favorite should be restored before source lookup',
      );
      try {
        expect(
          find.byKey(const ValueKey('work-detail-source-header-asmr-one')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('work-detail-source-header-eara')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('work-detail-source-header-japanese-asmr')),
          findsNothing,
        );
        expect(find.text('Cached Eara track'), findsNothing);
        expect(find.text('Cached Japanese ASMR track'), findsNothing);
        expect(find.text('Japanese ASMR description'), findsNothing);

        final cachedAfterDetail = await tester.runAsync(
          () => works.getWorkSummary('RJ002222'),
        );
        expect(
          cachedAfterDetail?.sourceWorks.map(
            (cachedSource) => cachedSource.sourceKey,
          ),
          containsAll(['eara', 'japanese-asmr']),
        );
      } finally {
        tracks.complete(source);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
