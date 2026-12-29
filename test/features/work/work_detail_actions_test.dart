import 'dart:async';
import 'dart:convert';

import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/data/remote/eara_parser.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/media/media_file_service.dart';
import 'package:asmr_client/features/media/image_viewer_screen.dart';
import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/playback_controller.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
import 'package:asmr_client/widgets/cached_cover_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DetailTokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> saveToken(String token) async {}
}

Future<void> _waitForCondition(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
}) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for $description');
}

Future<void> _ensureTrackTileBelowAppBar(
  WidgetTester tester,
  Finder trackTile,
) async {
  await tester.scrollUntilVisible(trackTile, 120);
  await tester.pumpAndSettle();

  final list = find.byType(ListView).first;
  final tileTop = tester.getRect(trackTile).top;
  final safeTop = tester.getRect(find.byType(AppBar).first).bottom + 12;
  if (tileTop < safeTop) {
    await tester.drag(list, Offset(0, safeTop - tileTop + 16));
    await tester.pumpAndSettle();
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('long pressing favorite opens the local folder selector', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    final collectionId = await tester.runAsync(() async {
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-collection',
          rj: 'RJ000099',
          title: 'Folder selection work',
        ),
      );
      await repository.setFavorite('RJ000099', true, sourceKey: 'eara');
      final id = await repository.createSavedCollection('雨声精选');
      await repository.setSavedCollectionMembership(id, 'RJ000099', true);
      return id;
    });
    final work = (await tester.runAsync(() => repository.getWork('RJ000099')))!;

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
          favoriteSourceKey: 'eara',
        ),
      ),
    );
    await tester.pump();

    await tester.longPress(find.byKey(const ValueKey('favorite-RJ000099')));
    await _waitForCondition(
      tester,
      () => find.text('管理收藏位置').evaluate().isNotEmpty,
      description: 'local favorite collections dialog',
    );
    await tester.pumpAndSettle();

    expect(find.text('管理收藏位置'), findsOneWidget);
    expect(find.text('本地收藏'), findsOneWidget);
    expect(find.text('雨声精选'), findsOneWidget);
    expect(find.byKey(const ValueKey('favorite-target-local')), findsOneWidget);
    expect(
      find.byKey(ValueKey('favorite-target-collection-$collectionId')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('favorite-dialog-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(database.close);
  });

  testWidgets(
    'long pressing ASMR.ONE favorite exposes the official favourites folder',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final requests = <http.Request>[];
      final account = AsmrOneAccountController(
        repository: AsmrOneRepository(
          baseUri: Uri.parse('https://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 200);
          }),
        ),
        sessionStore: _DetailTokenStore(),
        works: repository,
        database: database,
      )..token = 'session-token';
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '239',
        rj: 'RJ000239',
        title: 'Official folder target',
      );
      await tester.runAsync(() => repository.upsertSourceWork(source));
      final work = (await tester.runAsync(
        () => repository.getWork('RJ000239'),
      ))!;

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: work,
            repository: repository,
            onChanged: () async {},
            account: account,
            favoriteSourceKey: 'asmr-one',
          ),
        ),
      );
      await tester.longPress(find.byKey(const ValueKey('favorite-RJ000239')));
      await _waitForCondition(
        tester,
        () => find.text('官方收藏夹').evaluate().isNotEmpty,
        description: 'official favourites option',
      );
      await tester.pumpAndSettle();

      final officialTarget = find.byKey(
        const ValueKey('favorite-target-official-favourites'),
      );
      expect(find.text('官方收藏夹'), findsOneWidget);
      expect(find.text('ASMR.ONE 云端歌单'), findsNothing);
      await tester.tap(find.text('官方收藏夹'));
      await tester.pump();
      expect(tester.widget<CheckboxListTile>(officialTarget).value, isTrue);
      await tester.tap(find.byKey(const ValueKey('favorite-dialog-confirm')));
      await _waitForCondition(
        tester,
        () => requests.any((request) => request.url.path == '/api/review'),
        description: 'official favorite request',
      );
      await tester.pumpAndSettle();

      final reviewRequests = requests
          .where((request) => request.url.path == '/api/review')
          .toList();
      expect(reviewRequests, hasLength(1));
      expect(jsonDecode(reviewRequests.single.body), {
        'work_id': 239,
        'progress': 'marked',
      });
      expect(
        (await tester.runAsync(() => repository.getWork('RJ000239')))!
            .localFavoriteSources,
        isEmpty,
      );
      account.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'detail stays open while source files load and shows them after',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final tracksCompleter = Completer<SourceWork>();
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-async',
        rj: 'RJ000100',
        title: 'Async files',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: const Work(
              rj: 'RJ000100',
              title: 'Async files',
              sourceWorks: [source],
              isFavorite: false,
            ),
            repository: repository,
            onChanged: () async {},
            initialSourceKey: 'eara',
            onLoadSourceTracks: (_) => tracksCompleter.future,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('来源与文件'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('work-detail-track-loading')),
        findsOneWidget,
      );
      expect(find.text('暂无文件列表'), findsNothing);

      tracksCompleter.complete(
        source.copyWith(
          tracks: const [
            TrackNode(
              trackKey: 'voice',
              parentKey: null,
              title: 'Loaded voice.mp3',
              type: 'audio',
              sortOrder: 0,
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Loaded voice.mp3'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('work-detail-track-loading')),
        findsNothing,
      );
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'Eara detail shows only Eara and ASMR.ONE while retaining other cached sources',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      var lookupRj = '';
      const eara = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-777',
        rj: 'RJ000777',
        title: 'Eara edition',
        tracks: [
          TrackNode(
            trackKey: 'eara-track',
            parentKey: null,
            title: 'Eara voice.mp3',
            type: 'audio',
            sortOrder: 0,
          ),
        ],
      );
      const otherSource = SourceWork(
        sourceKey: 'japanese-asmr',
        sourceId: 'ja-777',
        rj: 'RJ000777',
        title: 'Other source edition',
      );
      const asmrOne = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '42',
        rj: 'RJ000777',
        title: 'ASMR.ONE edition',
        tracks: [
          TrackNode(
            trackKey: 'asmr-track',
            parentKey: null,
            title: 'ASMR.ONE voice.mp3',
            type: 'audio',
            sortOrder: 0,
          ),
        ],
      );
      await tester.runAsync(() => repository.upsertSourceWork(otherSource));

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: const Work(
              rj: 'RJ000777',
              title: 'Eara edition',
              sourceWorks: [eara, otherSource],
              isFavorite: false,
            ),
            repository: repository,
            onChanged: () async {},
            initialSourceKey: 'eara',
            onLoadSourceTracks: (source) async => source,
            onFindAsmrOneWorkByRj: (rj) async {
              lookupRj = rj;
              return asmrOne;
            },
          ),
        ),
      );
      await _waitForCondition(
        tester,
        () => lookupRj.isNotEmpty,
        description: 'ASMR.ONE RJ lookup',
      );
      final asmrOneHeader = find.byKey(
        const ValueKey('work-detail-source-header-asmr-one'),
      );
      final otherSourceHeader = find.byKey(
        const ValueKey('work-detail-source-header-japanese-asmr'),
      );
      await tester.scrollUntilVisible(asmrOneHeader, 260);
      await tester.pumpAndSettle();

      expect(lookupRj, 'RJ000777');
      expect(
        find.byKey(const ValueKey('work-detail-source-header-eara')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('work-detail-source-header-asmr-one')),
        findsOneWidget,
      );
      expect(otherSourceHeader, findsNothing);
      expect(find.text('ASMR.ONE voice.mp3'), findsOneWidget);
      final cached = await tester.runAsync(
        () => repository.getWorkSummary('RJ000777'),
      );
      expect(
        cached?.sourceWorks.map((source) => source.sourceKey),
        contains('japanese-asmr'),
      );

      await tester.runAsync(database.close);
    },
  );

  testWidgets('detail duration keeps clock format with a tight schedule icon', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000001',
      title: 'Duration detail',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'RJ000001',
          rj: 'RJ000001',
          title: 'Duration detail',
          tracks: [
            TrackNode(
              trackKey: 'track',
              parentKey: null,
              title: 'Track',
              type: 'audio',
              duration: Duration(hours: 1, minutes: 2),
              streamUrl: 'https://media.test/track.mp3',
              sortOrder: 0,
            ),
          ],
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('总时长：1:02:00'), findsOneWidget);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
    expect(tester.getSize(find.byIcon(Icons.schedule)).width, lessThan(20));

    await tester.runAsync(database.close);
  });

  testWidgets('detail hero lets the title surface overlap the cover', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000003',
      title: 'Hero detail title',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'hero',
          rj: 'RJ000003',
          title: 'Hero detail title',
          coverUrl: 'https://media.test/cover.jpg',
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.pump();

    final cover = find.byKey(const ValueKey('work-detail-hero-cover'));
    final title = find.byKey(const ValueKey('work-detail-hero-title'));
    final titleSurface = find.byKey(
      const ValueKey('work-detail-hero-title-surface'),
    );
    expect(cover, findsOneWidget);
    expect(find.byType(CachedCoverImage), findsOneWidget);
    expect(title, findsOneWidget);
    expect(titleSurface, findsOneWidget);
    final coverRect = tester.getRect(cover);
    final titleSurfaceRect = tester.getRect(titleSurface);
    expect(titleSurfaceRect.top, lessThan(coverRect.bottom));
    expect(titleSurfaceRect.bottom, greaterThan(coverRect.bottom));
    expect(tester.getSize(cover).width, greaterThan(160));
    expect(tester.widget<Text>(title).style?.fontSize ?? 0, lessThan(30));

    await tester.runAsync(database.close);
  });

  testWidgets('detail hero keeps a poster-scale cover on portrait screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000004',
      title: 'Poster scale hero',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'poster',
          rj: 'RJ000004',
          title: 'Poster scale hero',
          coverUrl: 'https://media.test/poster.jpg',
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.pump();

    final cover = find.byKey(const ValueKey('work-detail-hero-cover'));
    final coverSize = tester.getSize(cover);
    expect(coverSize.height, greaterThanOrEqualTo(coverSize.width * 0.75));

    await tester.runAsync(database.close);
  });

  testWidgets(
    'detail page translation covers Japanese title and filenames and can be undone',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'japanese-detail',
        rj: 'RJ000049',
        title: '雨音の夜',
        tracks: [
          TrackNode(
            trackKey: 'track-japanese-title',
            parentKey: null,
            title: '01_雨音の夜.mp3',
            type: 'audio',
            streamUrl: 'https://media.test/track.mp3',
            sortOrder: 0,
          ),
        ],
      );
      const work = Work(
        rj: 'RJ000049',
        title: '雨音の夜',
        sourceWorks: [source],
        isFavorite: false,
      );
      final translations = TranslationService(
        settingsReader: () => const AppSettings(),
        credentials: TranslationCredentialStore(),
        providerFactory: (_) async => _PrefixTranslationProvider(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TranslationServiceScope(
            service: translations,
            child: WorkDetailScreen(
              work: work,
              repository: repository,
              onChanged: () async {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(
        find.byKey(const ValueKey('work-detail-translate-page-button')),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('译:雨音の夜'), findsOneWidget);
      expect(find.text('01_译:雨音の夜.mp3'), findsOneWidget);

      await tester.longPress(
        find.byKey(const ValueKey('work-detail-hero-title')),
      );
      await tester.pump();
      expect(find.text('雨音の夜'), findsOneWidget);
      expect(find.text('01_译:雨音の夜.mp3'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('work-detail-translate-page-button')),
      );
      await tester.pump();
      expect(find.text('雨音の夜'), findsOneWidget);
      expect(find.text('01_雨音の夜.mp3'), findsOneWidget);
      await tester.runAsync(database.close);
    },
  );

  testWidgets('detail header follows the Eara album layout', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000007',
      title: 'Eara album header',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-header',
          rj: 'RJ000007',
          title: 'Eara album header',
          pageUrl: 'https://eara.test/RJ000007',
          metadataJson: '{"circle":"绵冥子スプリング","cvs":"みもりあいの,春乃つくし"}',
          tags: ['舔耳', '梦莉', '处女'],
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('work-detail-language-button')),
      findsNothing,
    );
    final favoriteScrim = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('work-detail-favorite-scrim')),
    );
    expect(
      (favoriteScrim.decoration as BoxDecoration).color,
      Colors.black.withValues(alpha: 0.34),
    );
    expect(
      find.byKey(const ValueKey('work-detail-info-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('work-detail-action-bar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('work-detail-source-header-eara')),
      findsOneWidget,
    );
    expect(find.text('绵冥子スプリング'), findsOneWidget);
    expect(find.text('みもりあいの、春乃つくし'), findsOneWidget);
    expect(find.text('#舔耳'), findsOneWidget);
    expect(find.text('打开网页'), findsOneWidget);

    final actionBar = tester.getRect(
      find.byKey(const ValueKey('work-detail-action-bar')),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('work-detail-action-bar')),
        matching: find.byIcon(Icons.translate),
      ),
      findsNothing,
    );
    expect(actionBar.width, greaterThan(300));
    expect(actionBar.height, greaterThanOrEqualTo(48));

    await tester.runAsync(database.close);
  });

  testWidgets('tapping the unique detail cover opens an image viewer', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    const work = Work(
      rj: 'RJ000005',
      title: 'Static detail cover',
      sourceWorks: [
        SourceWork(
          sourceKey: 'eara',
          sourceId: 'static-cover',
          rj: 'RJ000005',
          title: 'Static detail cover',
          coverUrl: 'https://media.test/static-cover.jpg',
        ),
      ],
      isFavorite: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: work,
          repository: repository,
          onChanged: () async {},
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('work-detail-hero-cover')));
    await tester.pump();
    await tester.pump();

    expect(find.byType(ImageViewerScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(database.close);
  });

  testWidgets(
    'track folder gestures leave the detail list vertically scrollable',
    (tester) async {
      tester.view.physicalSize = const Size(420, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final repository = WorkRepository(database: database);
      final audio = _TrackSelectionAudioService();
      final playback = PlaybackController(works: repository, audio: audio);
      final source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'scrolling-tracks',
        rj: 'RJ000006',
        title: 'Scrollable track tree',
        tracks: [
          const TrackNode(
            trackKey: 'volume',
            parentKey: null,
            title: 'Vol. 1',
            type: 'folder',
            sortOrder: 0,
          ),
          const TrackNode(
            trackKey: 'nested',
            parentKey: 'volume',
            title: 'Nested Voice',
            type: 'audio',
            streamUrl: 'https://media.test/nested.mp3',
            sortOrder: 0,
          ),
          for (var index = 0; index < 8; index++)
            TrackNode(
              trackKey: 'root-$index',
              parentKey: null,
              title: 'Root track $index',
              type: 'audio',
              streamUrl: 'https://media.test/root-$index.mp3',
              sortOrder: index + 1,
            ),
        ],
      );
      final work = Work(
        rj: 'RJ000006',
        title: 'Scrollable track tree',
        sourceWorks: [source],
        isFavorite: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: work,
            repository: repository,
            onChanged: () async {},
            playback: playback,
          ),
        ),
      );
      final volumeTile = find.text('Vol. 1');
      final nestedTile = find.byKey(const ValueKey('track-eara-nested'));
      await _ensureTrackTileBelowAppBar(tester, volumeTile);
      await tester.tap(find.text('Vol. 1'));
      await tester.pumpAndSettle();
      expect(find.text('Nested Voice'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('track-ink-material-eara-nested')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _ensureTrackTileBelowAppBar(tester, nestedTile);

      final list = find.byType(ListView).first;
      final listScrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(listScrollable).position;
      final offsetBeforeDrag = position.pixels;
      await tester.drag(find.text('Nested Voice'), const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(offsetBeforeDrag));

      await _ensureTrackTileBelowAppBar(tester, volumeTile);
      await tester.tap(volumeTile);
      await tester.pumpAndSettle();
      expect(find.text('Nested Voice'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(playback.dispose);
      await tester.runAsync(audio.dispose);
      await tester.runAsync(database.close);
    },
  );

  test('uses the matching subtitle track supplied by the work source', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9876',
      rj: 'RJ009876',
      title: 'Whisper work',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: null,
          title: '01 Whisper.mp3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/hash',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'subtitle',
          parentKey: null,
          title: '01 Whisper.lrc',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/subtitle',
          sortOrder: 1,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue.single.lyrics, isNull);
    expect(
      queue.single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/subtitle',
    );
  });

  test('associates extensionless ASMR.ONE WebVTT tracks by MIME type', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9877',
      rj: 'RJ009877',
      title: 'Captioned work',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'folder',
          title: '01 Voice.mp3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/audio-hash',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'caption',
          parentKey: 'folder',
          title: 'Japanese captions',
          type: 'text/vtt',
          mimeType: 'text/vtt; charset=utf-8',
          streamUrl: 'https://api.asmr.one/api/media/stream/vtt-hash',
          sortOrder: 1,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/vtt-hash',
    );
  });

  test(
    'matches double-extension WebVTT files beside multiple audio tracks',
    () {
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '9879',
        rj: 'RJ009879',
        title: 'Captioned work',
        tracks: [
          TrackNode(
            trackKey: 'audio-one',
            parentKey: 'folder',
            title: '01 Voice.mp3',
            type: 'audio',
            streamUrl: 'https://api.asmr.one/api/media/stream/audio-one',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'audio-two',
            parentKey: 'folder',
            title: '02 Voice.mp3',
            type: 'audio',
            streamUrl: 'https://api.asmr.one/api/media/stream/audio-two',
            sortOrder: 1,
          ),
          TrackNode(
            trackKey: 'caption-one',
            parentKey: 'folder',
            title: '01 Voice.mp3.vtt',
            type: 'text/plain',
            streamUrl: 'https://api.asmr.one/api/media/stream/caption-one',
            sortOrder: 2,
          ),
          TrackNode(
            trackKey: 'caption-two',
            parentKey: 'folder',
            title: '02 Voice.mp3.vtt',
            type: 'text/plain',
            streamUrl: 'https://api.asmr.one/api/media/stream/caption-two',
            sortOrder: 3,
          ),
        ],
      );

      final queue = audioTracksForSource(source);

      expect(queue.map((track) => track.lyricsUrl).toList(), [
        'https://api.asmr.one/api/media/stream/caption-one',
        'https://api.asmr.one/api/media/stream/caption-two',
      ]);
    },
  );

  test('keeps all matching LRC, VTT, and TXT subtitle choices', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9880',
      rj: 'RJ009880',
      title: 'Multiple subtitle formats',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'folder',
          title: 'Voice.MP3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/audio',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'lrc',
          parentKey: 'folder',
          title: 'Voice.lrc',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/lrc',
          sortOrder: 1,
        ),
        TrackNode(
          trackKey: 'vtt',
          parentKey: 'folder',
          title: 'Voice.MP3.VTT',
          type: 'application/octet-stream',
          streamUrl: 'https://api.asmr.one/api/media/stream/vtt',
          sortOrder: 2,
        ),
        TrackNode(
          trackKey: 'txt',
          parentKey: 'folder',
          title: 'Voice.txt',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/txt',
          sortOrder: 3,
        ),
        TrackNode(
          trackKey: 'notes',
          parentKey: 'folder',
          title: 'Readme.txt',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/notes',
          sortOrder: 4,
        ),
      ],
    );

    final track = audioTracksForSource(source).single;

    expect(track.lyricsUrl, 'https://api.asmr.one/api/media/stream/lrc');
    expect(
      track.subtitleAttachments.map((attachment) => attachment.title).toList(),
      ['Voice.lrc', 'Voice.MP3.VTT', 'Voice.txt'],
    );
  });

  test('associates ASMR.ONE TXT subtitle tracks', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '9878',
      rj: 'RJ009878',
      title: 'Text caption work',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'folder',
          title: '01 Voice.mp3',
          type: 'audio',
          streamUrl: 'https://api.asmr.one/api/media/stream/audio-hash',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'caption',
          parentKey: 'folder',
          title: 'captions.txt',
          type: 'text/plain',
          streamUrl: 'https://api.asmr.one/api/media/stream/txt-hash',
          sortOrder: 1,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.lyricsUrl,
      'https://api.asmr.one/api/media/stream/txt-hash',
    );
  });

  test('Eara playback attaches matching lyrics and subtitle tracks', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '1',
      rj: 'RJ001234',
      title: 'Rain Work',
      tracks: [
        TrackNode(
          trackKey: 'a',
          parentKey: null,
          title: 'Voice',
          type: 'audio',
          streamUrl: 'https://cdn.test/track/a.mp3',
          extraJson: '{"lyrics":"line one\\nline two"}',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'lyric',
          parentKey: null,
          title: 'a.lrc',
          type: 'text/plain',
          streamUrl: 'https://cdn.test/track/a.lrc',
          sortOrder: 5,
        ),
        TrackNode(
          trackKey: 'v',
          parentKey: null,
          title: 'Clip',
          type: 'video',
          streamUrl: 'https://cdn.test/a.mp4',
          sortOrder: 1,
        ),
        TrackNode(
          trackKey: 'i',
          parentKey: null,
          title: 'Cover',
          type: 'image',
          streamUrl: 'https://cdn.test/a.jpg',
          sortOrder: 2,
        ),
        TrackNode(
          trackKey: 'f',
          parentKey: null,
          title: 'Folder',
          type: 'folder',
          streamUrl: 'https://cdn.test/a.mp3',
          sortOrder: 3,
        ),
        TrackNode(
          trackKey: 'u',
          parentKey: null,
          title: 'Unknown',
          type: 'future_kind',
          streamUrl: 'https://cdn.test/a.zzz',
          sortOrder: 4,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(queue.single.trackKey, 'a');
    expect(queue.single.album, 'Rain Work');
    expect(queue.single.workTitle, 'Rain Work');
    expect(
      audioTracksForSource(
        source,
        workTitle: 'Canonical work title',
      ).single.workTitle,
      'Canonical work title',
    );
    expect(queue.single.lyrics, 'line one\nline two');
    expect(queue.single.lyricsUrl, 'https://cdn.test/track/a.lrc');
  });

  testWidgets('tapping a non-first track keeps its index for both sources', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);

    for (final sourceKey in const ['eara', 'asmr-one']) {
      final audio = _TrackSelectionAudioService();
      final playback = PlaybackController(works: repository, audio: audio);
      final sourceId = sourceKey == 'eara' ? 'RJ000200' : '200';
      final selectedSource = SourceWork(
        sourceKey: sourceKey,
        sourceId: sourceId,
        rj: 'RJ000200',
        title: 'Two tracks',
        tracks: [
          TrackNode(
            trackKey: 'first',
            parentKey: null,
            title: 'First track.mp3',
            type: 'audio',
            streamUrl: sourceKey == 'eara'
                ? 'https://media.earaasmr.com/first.mp3'
                : 'https://media.asmr.one/first.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'second',
            parentKey: null,
            title: 'Second track.mp3',
            type: 'audio',
            streamUrl: sourceKey == 'eara'
                ? 'https://media.earaasmr.com/second.mp3'
                : 'https://media.asmr.one/second.mp3',
            sortOrder: 1,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkDetailScreen(
            work: Work(
              rj: 'RJ000200',
              title: 'Two tracks',
              sourceWorks: [selectedSource],
              isFavorite: false,
            ),
            repository: repository,
            onChanged: () async {},
            playback: playback,
            initialSourceKey: sourceKey,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('播放'), findsNothing);
      final secondTrack = find.byKey(ValueKey('track-$sourceKey-second'));
      await tester.ensureVisible(secondTrack);
      await tester.pumpAndSettle();
      await tester.tap(secondTrack);
      await tester.pumpAndSettle();

      expect(audio.initialIndex, 1, reason: '$sourceKey second track');
      expect(audio.items.map((item) => item.id).toList(), [
        '$sourceKey:$sourceId:first',
        '$sourceKey:$sourceId:second',
      ]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(playback.dispose);
      await tester.runAsync(audio.dispose);
    }

    await tester.runAsync(database.close);
  });

  testWidgets('does not offer playback for a track without a playable URL', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final repository = WorkRepository(database: database);
    final audio = _TrackSelectionAudioService();
    final playback = PlaybackController(works: repository, audio: audio);
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: 'eara-invalid',
      rj: 'RJ000201',
      title: 'Invalid media',
      tracks: [
        TrackNode(
          trackKey: 'invalid-audio',
          parentKey: null,
          title: 'Invalid audio.mp3',
          type: 'audio',
          streamUrl: 'https://japaneseasmr.com/RJ000201/page.mp3',
          downloadUrl: 'https://japaneseasmr.com/RJ000201/page.mp3',
          sortOrder: 0,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WorkDetailScreen(
          work: const Work(
            rj: 'RJ000201',
            title: 'Invalid media',
            sourceWorks: [source],
            isFavorite: false,
          ),
          repository: repository,
          onChanged: () async {},
          playback: playback,
          initialSourceKey: 'eara',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Invalid audio.mp3'), findsOneWidget);
    expect(find.byTooltip('播放'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(playback.dispose);
    await tester.runAsync(audio.dispose);
    await tester.runAsync(database.close);
  });

  test(
    'Eara playback prefers its media download URL except for chapter URLs',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-1',
        rj: 'RJ001235',
        title: 'Eara work',
        tracks: [
          TrackNode(
            trackKey: 'regular',
            parentKey: null,
            title: 'Regular.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream/regular.mp3',
            downloadUrl: 'https://media.earaasmr.com/download/regular.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'chapter',
            parentKey: null,
            title: 'Chapter.mp3',
            type: 'audio',
            streamUrl:
                'https://media.earaasmr.com/stream/chapter.mp3#eara-chapter=1',
            downloadUrl: 'https://media.earaasmr.com/download/chapter.mp3',
            sortOrder: 1,
          ),
          TrackNode(
            trackKey: 'fallback',
            parentKey: null,
            title: 'Fallback.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream/fallback.mp3',
            sortOrder: 2,
          ),
        ],
      );

      expect(audioTracksForSource(source).map((track) => track.uri).toList(), [
        'https://media.earaasmr.com/download/regular.mp3',
        'https://media.earaasmr.com/stream/chapter.mp3#eara-chapter=1',
        'https://media.earaasmr.com/stream/fallback.mp3',
      ]);
    },
  );

  test('Eara playback selects the download candidate from parsed fields', () {
    final track = const EaraParser().parseTracks('''
          [{
            "id":"regular",
            "type":"audio",
            "title":"Regular.mp3",
            "streamUrl":"https://media.test/stream.mp3",
            "mediaUrl":"https://media.test/download.mp3"
          }]
        ''').single;

    expect(
      playbackUrlForTrack(track, sourceKey: 'eara'),
      'https://media.test/download.mp3',
    );
  });

  test('Eara chapters keep the verified v.weeab0o.xyz playback URL', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '153256',
      rj: 'RJ01778894',
      title: 'Eara work',
      tracks: [
        TrackNode(
          trackKey: 'chapter-1',
          parentKey: 'folder',
          title: '01_施術をはじめます.m4a',
          type: 'audio',
          streamUrl: 'https://v.weeab0o.xyz/RJ01778894.m3u8#eara-chapter=0,190000&file=01.m4a',
          sortOrder: 0,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(Uri.parse(queue.single.uri).host, 'v.weeab0o.xyz');
    expect(queue.single.uri, contains('#eara-chapter=0,190000'));
  });

  test('Eara M4A chapters backed by HLS playlists enter the audio queue', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: '153256',
      rj: 'RJ01778894',
      title: 'Eara work',
      tracks: [
        TrackNode(
          trackKey: 'chapter-2',
          parentKey: 'folder',
          title: 'Chapter 2',
          type: 'file',
          mimeType: 'application/x-mpegURL',
          streamUrl:
              'https://v.weeab0o.xyz/RJ01778894.m3u8'
              '#eara-chapter=190000,1355000&file=02.m4a',
          sortOrder: 0,
        ),
      ],
    );

    final queue = audioTracksForSource(source);

    expect(queue, hasLength(1));
    expect(queue.single.trackKey, 'chapter-2');
    expect(queue.single.uri, contains('.m3u8#eara-chapter=190000,1355000'));
  });

  test('Eara playback refuses JapaneseASMR page URLs as media targets', () {
    const track = TrackNode(
      trackKey: 'bad',
      parentKey: null,
      title: 'Track.mp3',
      type: 'audio',
      streamUrl: 'https://japaneseasmr.com/153256/track.mp3',
      sortOrder: 0,
    );

    expect(playbackUrlForTrack(track, sourceKey: 'eara'), isNull);
  });

  test('ASMR.ONE uses the low-quality stream for data-saving playback', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '101',
      rj: 'RJ001236',
      title: 'ASMR.ONE work',
      tracks: [
        TrackNode(
          trackKey: 'one',
          parentKey: null,
          title: 'Track.mp3',
          type: 'audio',
          streamUrl: 'https://media.asmr.one/stream.mp3',
          downloadUrl: 'https://media.asmr.one/download.mp3',
          extraJson: '{"low_quality_stream_url":"https://media.asmr.one/stream-low.mp3"}',
          sortOrder: 0,
        ),
      ],
    );

    expect(
      audioTracksForSource(source).single.uri,
      'https://media.asmr.one/stream.mp3',
    );
    expect(
      audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
      'https://media.asmr.one/stream-low.mp3',
    );
  });

  test('ASMR.ONE data-saving playback falls back when no variant exists', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '102',
      rj: 'RJ001237',
      title: 'ASMR.ONE work without variant',
      tracks: [
        TrackNode(
          trackKey: 'one',
          parentKey: null,
          title: 'Track.mp3',
          type: 'audio',
          streamUrl: 'https://media.asmr.one/stream.mp3',
          extraJson: '{"lowQualityStreamUrl":" "}',
          sortOrder: 0,
        ),
      ],
    );

    expect(
      audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
      'https://media.asmr.one/stream.mp3',
    );
  });

  test(
    'other sources keep their existing stream with low-quality metadata',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-2',
        rj: 'RJ001238',
        title: 'Eara work',
        tracks: [
          TrackNode(
            trackKey: 'one',
            parentKey: null,
            title: 'Track.mp3',
            type: 'audio',
            streamUrl: 'https://media.earaasmr.com/stream.mp3',
            downloadUrl: 'https://media.earaasmr.com/download.mp3',
            extraJson:
                '{"lowQualityStreamUrl":"https://media.earaasmr.com/low.mp3"}',
            sortOrder: 0,
          ),
        ],
      );

      expect(
        audioTracksForSource(source, playbackQuality: 'data-saving').single.uri,
        'https://media.earaasmr.com/download.mp3',
      );
    },
  );

  test('recognizes common text documents for in-app reading', () {
    const text = TrackNode(
      trackKey: 'readme',
      parentKey: null,
      title: 'Read me',
      type: 'unknown',
      streamUrl: 'https://cdn.test/readme.txt',
      sortOrder: 0,
    );
    const subtitle = TrackNode(
      trackKey: 'subtitle',
      parentKey: null,
      title: 'Subtitle',
      type: 'unknown',
      mimeType: 'text/plain; charset=utf-8',
      downloadUrl: 'https://cdn.test/caption',
      sortOrder: 1,
    );
    const binary = TrackNode(
      trackKey: 'binary',
      parentKey: null,
      title: 'Archive',
      type: 'unknown',
      streamUrl: 'https://cdn.test/archive.bin',
      sortOrder: 2,
    );

    expect(isTextDocumentTrack(text), isTrue);
    expect(isTextDocumentTrack(subtitle), isTrue);
    expect(isTextDocumentTrack(binary), isFalse);
  });

  test(
    'matches subtitles by basename and does not reuse ambiguous siblings',
    () {
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '2',
        rj: 'RJ005678',
        title: 'Two Tracks',
        tracks: [
          TrackNode(
            trackKey: 'audio-one',
            parentKey: 'folder',
            title: '001.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/001.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'audio-two',
            parentKey: 'folder',
            title: '002.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/002.mp3',
            sortOrder: 1,
          ),
          TrackNode(
            trackKey: 'subtitle-one',
            parentKey: 'folder',
            title: '001.lrc',
            type: 'text/plain',
            streamUrl: 'https://cdn.test/001.lrc',
            sortOrder: 2,
          ),
          TrackNode(
            trackKey: 'subtitle-two',
            parentKey: 'folder',
            title: '002.srt',
            type: 'text/plain',
            streamUrl: 'https://cdn.test/002.srt',
            sortOrder: 3,
          ),
        ],
      );

      final queue = audioTracksForSource(source);

      expect(queue.map((track) => track.lyricsUrl).toList(), [
        'https://cdn.test/001.lrc',
        'https://cdn.test/002.srt',
      ]);
    },
  );

  test('does not auto-match a subtitle from a different folder', () {
    const source = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'cross-folder',
      rj: 'RJ005679',
      title: 'Subtitle in another folder',
      tracks: [
        TrackNode(
          trackKey: 'audio',
          parentKey: 'audio-folder',
          title: '01 Voice.mp3',
          type: 'audio',
          streamUrl: 'https://cdn.test/01-voice.mp3',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'subtitle',
          parentKey: 'subtitle-folder',
          title: '01 Voice.lrc',
          type: 'text/plain',
          streamUrl: 'https://cdn.test/01-voice.lrc',
          sortOrder: 0,
        ),
      ],
    );

    expect(audioTracksForSource(source).single.lyricsUrl, isNull);
  });

  test(
    'does not match cross-folder subtitles to duplicate audio basenames',
    () {
      const source = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'ambiguous-cross-folder',
        rj: 'RJ005680',
        title: 'Duplicate names in different folders',
        tracks: [
          TrackNode(
            trackKey: 'audio-one',
            parentKey: 'folder-one',
            title: '01 Voice.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/one/01-voice.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'audio-two',
            parentKey: 'folder-two',
            title: '01 Voice.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/two/01-voice.mp3',
            sortOrder: 0,
          ),
          TrackNode(
            trackKey: 'subtitle',
            parentKey: 'subtitle-folder',
            title: '01 Voice.lrc',
            type: 'text/plain',
            streamUrl: 'https://cdn.test/subtitles/01-voice.lrc',
            sortOrder: 0,
          ),
        ],
      );

      expect(
        audioTracksForSource(source).map((track) => track.lyricsUrl).toList(),
        [null, null],
      );
    },
  );

  test(
    'audio queue follows track sort order even when source input is shuffled',
    () {
      const source = SourceWork(
        sourceKey: 'eara',
        sourceId: 'ordered',
        rj: 'RJ009877',
        title: 'Ordered work',
        tracks: [
          TrackNode(
            trackKey: 'second',
            parentKey: null,
            title: '02.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/02.mp3',
            sortOrder: 2,
          ),
          TrackNode(
            trackKey: 'first',
            parentKey: null,
            title: '01.mp3',
            type: 'audio',
            streamUrl: 'https://cdn.test/01.mp3',
            sortOrder: 0,
          ),
        ],
      );

      expect(audioTracksForSource(source).map((track) => track.trackKey), [
        'first',
        'second',
      ]);
    },
  );
}

class _PrefixTranslationProvider implements TranslationProvider {
  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async => '译:$text';
}

class _TrackSelectionAudioService implements AudioPlaybackService {
  final StreamController<Duration?> _durations =
      StreamController<Duration?>.broadcast();
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _bufferedPositions =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completions =
      StreamController<void>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<bool> _loading = StreamController<bool>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();
  final StreamController<int?> _indices = StreamController<int?>.broadcast();
  List<AudioQueueItem> items = const [];
  int? initialIndex;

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
  }) async {
    this.items = List.unmodifiable(items);
    this.initialIndex = initialIndex;
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {}
  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {}
  @override
  Future<void> seekToIndex(int index) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}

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
