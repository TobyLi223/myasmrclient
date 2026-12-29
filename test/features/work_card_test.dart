import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/price_tag_color_scheme.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/discover/price_tag_palette.dart'
    hide priceTagColor, priceTagTextColor;
import 'package:asmr_client/features/discover/work_card.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MemoryTokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> saveToken(String token) async {}
}

class _RefreshingAccountController extends AsmrOneAccountController {
  _RefreshingAccountController({
    required super.repository,
    required super.sessionStore,
    required super.works,
    required super.database,
  });

  int playlistRefreshes = 0;

  @override
  Future<void> loadCloudPlaylists() async {
    playlistRefreshes++;
    cloudPlaylists = const [];
    cloudPlaylistError = null;
  }
}

class _CardTitleTranslationProvider implements TranslationProvider {
  _CardTitleTranslationProvider({this.failure});

  final Object? failure;
  int requestCount = 0;

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    requestCount++;
    if (failure case final error?) throw error;
    return '$text（译）';
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  test('phones keep Kikoeru-style two-column cards', () {
    expect(workCardColumnCount(330, 170), 2);
    expect(workCardColumnCount(390, 250), 2);
    expect(workCardColumnCount(350, 170), 2);
    expect(workCardColumnCount(800, 170), 4);
    expect(workCardColumnCount(800, 100), 6);
  });

  testWidgets(
    'Japanese card title menu copies the original and toggles translation',
    (tester) async {
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied =
                  (call.arguments as Map<Object?, Object?>)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final provider = _CardTitleTranslationProvider();
      final service = TranslationService(
        settingsReader: () => const AppSettings(),
        credentials: TranslationCredentialStore(),
        providerFactory: (_) async => provider,
      );
      const originalTitle = '日本語の作品名';
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'title-menu',
        rj: 'RJ000041',
        title: originalTitle,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TranslationServiceScope(
            service: service,
            child: const Scaffold(
              body: SizedBox(
                width: 220,
                child: WorkCard(work: work, onTap: null),
              ),
            ),
          ),
        ),
      );

      await tester.longPress(find.byKey(const ValueKey('work-card-title')));
      await tester.pumpAndSettle();
      expect(find.text('复制标题'), findsOneWidget);
      expect(find.text('翻译标题'), findsOneWidget);
      await tester.tap(find.text('复制标题'));
      await tester.pumpAndSettle();
      expect(copied, originalTitle);

      await tester.longPress(find.byKey(const ValueKey('work-card-title')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('翻译标题'));
      await tester.pumpAndSettle();
      expect(find.text('$originalTitle（译）'), findsOneWidget);
      expect(provider.requestCount, 1);

      await tester.longPress(find.byKey(const ValueKey('work-card-title')));
      await tester.pumpAndSettle();
      expect(find.text('显示原文'), findsOneWidget);
      await tester.tap(find.text('显示原文'));
      await tester.pumpAndSettle();
      expect(find.text(originalTitle), findsOneWidget);
    },
  );

  testWidgets('auto-translates Japanese titles when the setting is enabled', (
    tester,
  ) async {
    final database = await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    );
    final settings = AppSettingsController(
      AppSettingsRepository(database: database!),
    )..settings = const AppSettings(autoTranslateCardTitles: true);
    addTearDown(() async {
      settings.dispose();
      await database.close();
    });
    final provider = _CardTitleTranslationProvider();
    final service = TranslationService(
      settingsReader: () => settings.settings,
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'auto-title',
      rj: 'RJ000042',
      title: '雨の日の癒やし',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppSettingsScope(
          controller: settings,
          child: TranslationServiceScope(
            service: service,
            child: const Scaffold(
              body: SizedBox(
                width: 220,
                child: WorkCard(work: work, onTap: null),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('雨の日の癒やし（译）'), findsOneWidget);
    expect(provider.requestCount, 1);
  });

  testWidgets('non-Japanese card titles do not expose translation actions', (
    tester,
  ) async {
    final provider = _CardTitleTranslationProvider();
    final service = TranslationService(
      settingsReader: () => const AppSettings(autoTranslateCardTitles: true),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'english-title',
      rj: 'RJ000043',
      title: 'A quiet evening',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: service,
          child: const Scaffold(
            body: SizedBox(
              width: 220,
              child: WorkCard(work: work, onTap: null),
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.byKey(const ValueKey('work-card-title')));
    await tester.pumpAndSettle();

    expect(find.text('翻译标题'), findsNothing);
    expect(provider.requestCount, 0);
  });

  testWidgets('translation failures show a clear snack bar', (tester) async {
    final provider = _CardTitleTranslationProvider(
      failure: const TranslationProviderException('翻译服务不可用'),
    );
    final service = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'failed-title',
      rj: 'RJ000044',
      title: '雨の日の作品',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: service,
          child: const Scaffold(
            body: SizedBox(
              width: 220,
              child: WorkCard(work: work, onTap: null),
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.byKey(const ValueKey('work-card-title')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('翻译标题'));
    await tester.pumpAndSettle();

    expect(find.text('翻译服务不可用'), findsOneWidget);
    expect(find.text(work.title), findsOneWidget);
  });

  testWidgets('card omits category prefixes and marks ASMR.ONE with a dot', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '17',
      rj: 'RJ000017',
      title: '作品名',
      tags: ['耳かき'],
      metadataJson: '{"price":990}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 180,
              height: 320,
              child: WorkCard(work: work, onTap: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('耳かき'), findsOneWidget);
    expect(find.text('¥990'), findsOneWidget);
    expect(find.text('标签 · 耳かき'), findsNothing);
    expect(find.text('售价 · ¥990'), findsNothing);
    expect(find.text('ASMR.ONE'), findsNothing);
    expect(find.byKey(const ValueKey('asmr-one-source-dot')), findsOneWidget);
    expect(
      tester.getSize(find.byType(Chip).first).height,
      lessThanOrEqualTo(36),
    );
  });

  testWidgets('tapping the card RJ copies it without opening the work', (
    tester,
  ) async {
    String? copied;
    var openCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'copy-primary-rj',
      rj: 'RJ01688885',
      title: '作品名',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 220,
              child: WorkCard(work: work, onTap: () => openCount++),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('work-card-rj')));
    await tester.pumpAndSettle();

    expect(copied, 'RJ01688885');
    expect(openCount, 0);
  });

  testWidgets('ASMR.ONE source dot sits on the lower-left cover edge', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '18',
      rj: 'RJ000018',
      title: 'Cover edge marker',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: WorkCard(
                work: work,
                onTap: () {},
                homeFeedStyle: true,
                expandContent: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cover = tester.getRect(
      find.byKey(const ValueKey('cover-asmr-one-18')),
    );
    final dot = find.byKey(const ValueKey('asmr-one-source-dot'));
    final dotRect = tester.getRect(dot);
    final dotDecoration = tester.widget<DecoratedBox>(
      find.ancestor(of: dot, matching: find.byType(DecoratedBox)).first,
    );
    final decoration = dotDecoration.decoration as BoxDecoration;

    expect(dotRect.center.dx, closeTo(cover.left + 3.5, 1));
    expect(dotRect.top, greaterThan(cover.top));
    expect(dotRect.bottom, closeTo(cover.bottom - 1, 1));
    expect(dotRect.width, closeTo(5, 0.1));
    expect(decoration.border, isA<Border>());
    expect(decoration.boxShadow, isNotEmpty);
    expect(find.ancestor(of: dot, matching: find.byType(Wrap)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Eara source dot sits on the lower-left cover edge', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'eara-dot',
      rj: 'RJ000019',
      title: 'Eara cover marker',
      metadataJson: '{"has_subtitle":true}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: WorkCard(
                work: work,
                onTap: () {},
                homeFeedStyle: true,
                expandContent: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cover = tester.getRect(
      find.byKey(const ValueKey('cover-eara-eara-dot')),
    );
    final dot = find.byKey(const ValueKey('eara-source-dot'));
    expect(tester.getRect(dot).center.dx, closeTo(cover.left + 3.5, 1));
    expect(tester.getRect(dot).bottom, closeTo(cover.bottom - 1, 1));
    expect(
      tester
          .widget<Semantics>(
            find.ancestor(of: dot, matching: find.byType(Semantics)).first,
          )
          .properties
          .label,
      'Eara',
    );
    expect(find.byKey(const ValueKey('work-card-subtitle-cc')), findsNothing);
  });

  testWidgets('Eara circle metadata is visible as a card chip', (tester) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: '731',
      rj: 'RJ01234567',
      title: 'Rainy Evening',
      metadataJson: '{"circle":"Quiet Circle"}',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: WorkCard(work: work, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Quiet Circle'), findsOneWidget);
  });

  testWidgets(
    'home cover badges use translucent corners and unknown duration stays absent',
    (tester) async {
      const datedWork = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '1',
        rj: 'RJ000001',
        title: 'Dated work',
        duration: Duration(seconds: 90),
        metadataJson: '{"release":"2026-12-19","has_subtitle":true}',
      );
      const unknownDurationWork = SourceWork(
        sourceKey: 'eara',
        sourceId: '2',
        rj: 'RJ000002',
        title: 'Unknown duration',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      WorkCard(
                        work: datedWork,
                        onTap: () {},
                        homeFeedStyle: true,
                        visibleCategories: const {CardTagCategory.tags},
                      ),
                      WorkCard(
                        work: unknownDurationWork,
                        onTap: () {},
                        homeFeedStyle: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardRect = tester.getRect(find.byType(Card).first);
      final rjRect = tester.getRect(find.text('RJ000001'));
      final dateRect = tester.getRect(find.text('2026-12-19'));
      final dateBadgeRect = tester.getRect(
        find
            .ancestor(
              of: find.text('2026-12-19'),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      final ccBadgeRect = tester.getRect(
        find.byKey(const ValueKey('work-card-subtitle-cc')),
      );
      final durationRect = tester.getRect(
        find.byKey(const ValueKey('work-card-duration-overlay')),
      );
      expect(rjRect.left, lessThan(cardRect.center.dx));
      expect(rjRect.top, lessThan(dateRect.top));
      expect(dateRect.right, greaterThan(cardRect.center.dx));
      expect(dateBadgeRect.height, closeTo(ccBadgeRect.height, 1));
      expect(durationRect.bottom, lessThan(dateRect.top));
      expect(dateRect.top - durationRect.bottom, lessThanOrEqualTo(3));

      final rjMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('work-card-rj')),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(rjMaterial.color, Colors.black.withValues(alpha: 0.48));
      final dateBadge = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.text('2026-12-19'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        (dateBadge.decoration as BoxDecoration).color,
        Colors.black.withValues(alpha: 0.48),
      );
      expect(
        find.descendant(
          of: find.byType(Card).first,
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );

      expect(find.text('2min'), findsOneWidget);
      expect(
        find.ancestor(of: find.text('1 分钟 30 秒'), matching: find.byType(Stack)),
        findsNothing,
      );
      expect(find.text('0 秒'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'refresh rejects a stale default playlist with a clear message',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      addTearDown(database.close);
      final works = WorkRepository(database: database);
      final account =
          _RefreshingAccountController(
              repository: AsmrOneRepository(
                baseUri: Uri.parse('https://api.test'),
                client: MockClient((_) async => http.Response('{}', 200)),
              ),
              sessionStore: _MemoryTokenStore(),
              works: works,
              database: database,
            )
            ..token = 'test-token'
            ..userName = 'listener'
            ..cloudPlaylists = const [
              AsmrOnePlaylist(
                id: 'deleted-playlist',
                name: 'Previously cached playlist',
                userName: 'listener',
              ),
            ];
      addTearDown(account.dispose);
      await expectLater(
        refreshDefaultCloudPlaylist(account, 'deleted-playlist'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            '默认云端歌单不可用，请在设置中重新选择',
          ),
        ),
      );
      expect(account.playlistRefreshes, 1);
    },
  );

  testWidgets('Eara cards show total duration from their audio tracks', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'eara-duration',
      rj: 'RJ000003',
      title: 'Eara duration',
      tracks: [
        TrackNode(
          trackKey: 'track-1',
          parentKey: null,
          title: 'Track 1',
          type: 'audio',
          duration: Duration(minutes: 1, seconds: 20),
          streamUrl: 'https://cdn.test/track-1.mp3',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'track-2',
          parentKey: null,
          title: 'Track 2',
          type: 'audio',
          duration: Duration(seconds: 40),
          streamUrl: 'https://cdn.test/track-2.mp3',
          sortOrder: 1,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: WorkCard(work: work, onTap: () {}, homeFeedStyle: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2min'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('work-card-duration-overlay')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Eara cards show the duration badge when duration comes from work metadata',
    (tester) async {
      const work = SourceWork(
        sourceKey: 'eara',
        sourceId: 'eara-work-duration',
        rj: 'RJ000004',
        title: 'Eara work duration',
        duration: Duration(hours: 1, minutes: 30),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: WorkCard(work: work, onTap: () {}, homeFeedStyle: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1.5h'), findsOneWidget);
    },
  );

  testWidgets('special tag value can override its category color', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: '732',
      rj: 'RJ00000001',
      title: 'Rainy Evening',
      tags: ['ASMR'],
    );
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF526B62));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme, useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: WorkCard(
              work: work,
              onTap: () {},
              categoryColorKeys: const {CardTagCategory.tags: 'secondary'},
              valueColorKeys: const {'ASMR': 'error'},
            ),
          ),
        ),
      ),
    );

    final chip = tester.widget<Chip>(find.widgetWithText(Chip, 'ASMR'));
    expect(chip.backgroundColor, scheme.errorContainer.withValues(alpha: 0.82));
  });

  testWidgets('age grading can tint card with dynamic theme roles', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '18',
      rj: 'RJ000018',
      title: '成人向作品',
      metadataJson: '{"nsfw":true}',
    );
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF526B62));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme, useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 180,
            height: 320,
            child: WorkCard(work: work, onTap: () {}, colorCardsByAge: true),
          ),
        ),
      ),
    );

    expect(tester.widget<Card>(find.byType(Card)).color, scheme.errorContainer);
  });

  testWidgets('age chip invokes the age-specific handler', (tester) async {
    String? genericValue;
    String? ageValue;
    const work = SourceWork(
      sourceKey: 'japanese-asmr',
      sourceId: 'age-chip',
      rj: '',
      title: 'Age chip',
      metadataJson: '{"ageRating":"R-15"}',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkCard(
              work: work,
              onTap: () {},
              onTagTap: (value) => genericValue = value,
              onAgeTap: (value) => ageValue = value,
            ),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('R-15'));
    await tester.tap(find.text('R-15'));

    expect(ageValue, 'R-15');
    expect(genericValue, isNull);
  });

  testWidgets('age labels use a clear outlined color per rating', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'age-r15',
      rj: 'RJ000015',
      title: 'Age rating',
      metadataJson: '{"age_category_string":"R15"}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: WorkCard(work: work, onTap: () {}, onTagTap: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = tester.widget<ActionChip>(
      find.widgetWithText(ActionChip, 'R-15'),
    );
    final label = tester.widget<Text>(find.text('R-15'));
    const ageColor = Color(0xFF1976D2);
    final side = chip.side;
    expect(chip.backgroundColor, Colors.transparent);
    expect(side, isNotNull);
    expect(side!.color, ageColor);
    expect(side.width, greaterThan(0));
    expect(label.style?.color, ageColor);
  });

  testWidgets('all-ages label and outline use the screenshot green', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'age-all',
      rj: 'RJ000000',
      title: 'All ages',
      metadataJson: '{"age_category_string":"All ages"}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            height: 320,
            child: WorkCard(work: work, onTap: () {}, onTagTap: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = tester.widget<ActionChip>(
      find.widgetWithText(ActionChip, '全年龄'),
    );
    final label = tester.widget<Text>(find.text('全年龄'));
    const ageColor = Color(0xFF4CAF50);
    expect(chip.side?.color, ageColor);
    expect(label.style?.color, ageColor);
  });

  test('age levels use green, blue, orange, and red outline colors', () {
    expect(ageTagColor('全年龄'), const Color(0xFF4CAF50));
    expect(ageTagColor('R-15'), const Color(0xFF1976D2));
    expect(ageTagColor('R-18'), const Color(0xFFE67E22));
    expect(ageTagColor('R-18G'), const Color(0xFFE67E22));
    expect(ageTagColor('extreme'), const Color(0xFFD32F2F));
  });

  testWidgets(
    'card keeps compact language labels and expands into colored RJ actions',
    (tester) async {
      String? selectedRj;
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '21',
        rj: 'RJ000021',
        title: '日本語の作品名',
        metadataJson: '''
        {
          "translation_info":{"is_original":true},
          "other_language_editions_in_db":[
            {"lang":"zh-CN","title":"简体中文标题","id":101,
             "source_id":"RJ000022"},
            {"lang":"zh-TW","title":"繁體中文標題","id":202,
             "source_id":"RJ000023"},
            {"lang":"en","title":"English title","id":303,
             "source_id":"RJ000024"},
            {"lang":"ko","title":"Numeric ID only","id":404}
          ]
        }
      ''',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                child: WorkCard(
                  work: work,
                  onTap: () {},
                  onEditionTap: (rj) => selectedRj = rj,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final expander = find.byKey(const ValueKey('language-expander'));
      expect(expander, findsOneWidget);
      expect(find.text('简繁英'), findsOneWidget);
      expect(find.text('RJ000022'), findsNothing);
      expect(find.text('RJ000023'), findsNothing);
      expect(find.text('RJ000024'), findsNothing);
      expect(find.textContaining('404'), findsNothing);
      await tester.tap(expander);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('language-edition-details')),
        findsOneWidget,
      );
      expect(find.textContaining('RJ000022'), findsOneWidget);
      expect(find.textContaining('RJ000023'), findsOneWidget);
      expect(find.textContaining('RJ000024'), findsOneWidget);
      expect(find.text('简体中文'), findsOneWidget);
      final searchableEdition = find.byKey(
        const ValueKey('work-card-edition-search-RJ000023'),
      );
      expect(
        tester
            .widget<TextButton>(searchableEdition)
            .style
            ?.foregroundColor
            ?.resolve({}),
        const Color(0xFF2196F3),
      );
      await tester.tap(searchableEdition);
      await tester.pump();
      expect(selectedRj, 'RJ000023');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('RJ01683353 linked edition uses blue and remains searchable', (
    tester,
  ) async {
    String? selectedRj;
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '1683351',
      rj: 'RJ01683351',
      title: '简体中文作品',
      metadataJson: '''
        {
          "language_editions":[
            {"lang":"JPN","label":"日本語","workno":"RJ01671143"},
            {"lang":"CHI_HANS","label":"简体中文","workno":"RJ01683351"},
            {"lang":"CHI_HANT","label":"繁体中文","workno":"RJ01683352"}
          ],
          "translation_info":{"lang":"CHI_HANS","is_original":false},
          "other_language_editions_in_db":[
            {"id":1671143,"lang":"日本語","source_id":"RJ01671143"},
            {"id":1683353,"lang":"繁体中文","source_id":"RJ01683353"}
          ]
        }
      ''',
    );
    const searchableBlue = Color(0xFF2196F3);
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF526B62)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: WorkCard(
                work: work,
                onTap: () {},
                onEditionTap: (rj) => selectedRj = rj,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-expander')));
    await tester.pumpAndSettle();

    final edition = find.byKey(
      const ValueKey('work-card-edition-search-RJ01683353'),
    );
    expect(edition, findsOneWidget);
    expect(tester.widget<TextButton>(edition).onPressed, isNotNull);
    expect(
      tester.widget<TextButton>(edition).style?.foregroundColor?.resolve({}),
      searchableBlue,
    );

    await tester.tap(edition);
    await tester.pump();
    expect(selectedRj, 'RJ01683353');
  });

  testWidgets('expanded language row searches the related edition RJ', (
    tester,
  ) async {
    String? selectedRj;
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'japanese-current',
      rj: 'RJ000030',
      title: 'Japanese edition',
      metadataJson: '''
        {
          "language":"JPN",
          "language_editions":[
            {"lang":"JPN","workno":"RJ000030"},
            {"lang":"CHI_HANS","workno":"RJ000031"}
          ],
          "other_language_editions_in_db":[
            {"lang":"CHI_HANS","source_id":"RJ000031"}
          ]
        }
      ''',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: WorkCard(
                work: work,
                onTap: () {},
                onEditionTap: (rj) => selectedRj = rj,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final expander = find.byKey(const ValueKey('language-expander'));
    expect(expander, findsOneWidget);
    expect(find.text('简'), findsOneWidget);
    expect(find.text('RJ000031'), findsNothing);
    await tester.tap(expander);
    await tester.pumpAndSettle();

    final edition = find.byKey(
      const ValueKey('work-card-edition-search-RJ000031'),
    );
    expect(edition, findsOneWidget);
    expect(find.text('RJ000031'), findsOneWidget);
    expect(
      tester.widget<TextButton>(edition).style?.foregroundColor?.resolve({}),
      const Color(0xFF2196F3),
    );

    await tester.tap(edition);
    await tester.pump();

    expect(selectedRj, 'RJ000031');
  });

  testWidgets('expanded language RJ values align across label lengths', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'simplified-current',
      rj: 'RJ000025',
      title: 'Simplified Chinese edition',
      metadataJson: '''
        {
          "translation_info":{"lang":"CHI_HANS"},
          "language_editions":[
            {"lang":"JPN","workno":"RJ000026"},
            {"lang":"CHI_HANS","workno":"RJ000025"},
            {"lang":"CHI_HANT","workno":"RJ000027"}
          ],
          "other_language_editions_in_db":[
            {"lang":"JPN","source_id":"RJ000026"},
            {"lang":"CHI_HANT","source_id":"RJ000027"}
          ]
        }
      ''',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: WorkCard(work: work, onTap: null),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-expander')));
    await tester.pumpAndSettle();

    final japaneseRj = find.byKey(
      const ValueKey('work-card-edition-search-RJ000026'),
    );
    final traditionalRj = find.byKey(
      const ValueKey('work-card-edition-search-RJ000027'),
    );
    expect(japaneseRj, findsOneWidget);
    expect(traditionalRj, findsOneWidget);
    expect(
      tester.getRect(japaneseRj).left,
      closeTo(tester.getRect(traditionalRj).left, 0.5),
    );
  });

  testWidgets('copies a known but unavailable Japanese edition RJ', (
    tester,
  ) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'simplified-current',
      rj: 'RJ000025',
      title: 'Simplified Chinese edition',
      metadataJson: '''
        {
          "translation_info":{"lang":"CHI_HANS"},
          "language_editions":[
            {"lang":"JPN","workno":"RJ000026"},
            {"lang":"CHI_HANS","workno":"RJ000025"},
            {"lang":"CHI_HANT","workno":"RJ000027"}
          ],
          "other_language_editions_in_db":[]
        }
      ''',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: WorkCard(work: work, onTap: null),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final expander = find.byKey(const ValueKey('language-expander'));
    expect(expander, findsOneWidget);
    expect(find.text('日'), findsOneWidget);
    expect(find.text('RJ000026'), findsNothing);
    await tester.tap(expander);
    await tester.pumpAndSettle();

    final edition = find.byKey(
      const ValueKey('work-card-edition-copy-RJ000026'),
    );
    expect(edition, findsOneWidget);
    expect(find.text('RJ000026'), findsOneWidget);
    expect(find.text('RJ000027'), findsNothing);
    expect(
      tester.widget<TextButton>(edition).style?.foregroundColor?.resolve({}),
      Theme.of(tester.element(edition)).colorScheme.onSurfaceVariant,
    );

    await tester.tap(edition);
    await tester.pumpAndSettle();

    expect(copied, 'RJ000026');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'omits the current edition language without guessing from title',
    (tester) async {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'current-simplified',
        rj: 'RJ000025',
        title: '【繁體中文版】title must not override metadata',
        metadataJson:
            '{"translation_info":{"is_original":false,"lang":"zh-CN"},'
            '"other_language_editions_in_db":['
            '{"lang":"ja","source_id":"RJ000026",'
            '"title":"Japanese edition"}]}',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: WorkCard(work: work, onTap: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final expander = find.byKey(const ValueKey('language-expander'));
      expect(expander, findsOneWidget);
      expect(find.text('简'), findsNothing);
      expect(find.text('日'), findsOneWidget);
      await tester.tap(expander);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('work-card-edition-search-RJ000026')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('work-card-edition-link-RJ000025')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'does not show one-letter language labels without an edition RJ',
    (tester) async {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'compact-languages',
        rj: 'RJ000024',
        title: 'Language editions',
        metadataJson:
            '{"language":"zh-CN","language_editions":'
            '["ja","日本語","zh-Hans","zh-TW","en","KO","kor"]}',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 180,
              child: WorkCard(work: work, onTap: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('language-expander')), findsNothing);
      expect(find.text('日'), findsNothing);
      expect(find.text('简'), findsNothing);
      expect(find.text('繁'), findsNothing);
      expect(find.text('英'), findsNothing);
      expect(find.text('韩'), findsNothing);
    },
  );

  testWidgets('catalog cards wrap all tags and grow with their content', (
    tester,
  ) async {
    final works = [
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '19',
        rj: 'RJ000019',
        title: '短标题',
        tags: ['短标签'],
      ),
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '20',
        rj: 'RJ000020',
        title: '这是一个很长的标题，用来检查双列卡片会不会再把作品信息挤进内部滚动区域',
        tags: ['标签一', '标签二', '标签三', '标签四', '标签五', '标签六', '标签七', '标签八'],
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: CustomScrollView(
              slivers: [
                WorkCardGridSliver(
                  itemCount: works.length,
                  itemBuilder: (context, index) =>
                      WorkCard(work: works[index], onTap: () {}),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cards = tester.widgetList<Card>(find.byType(Card)).toList();
    expect(cards, hasLength(2));
    final firstRect = tester.getRect(find.byType(Card).at(0));
    final secondRect = tester.getRect(find.byType(Card).at(1));
    expect(firstRect.height, secondRect.height);
    expect(find.text('标签八'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'subtitle CC is tied to the cover and voice actors stay separate',
    (tester) async {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '33',
        rj: 'RJ000033',
        title: 'Metadata badges',
        metadataJson: '{"has_subtitle":true,"vas":[{"name":"Voice A"},{"name":"Voice B"}]}',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: WorkCard(work: work, onTap: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('work-card-subtitle-cc')),
        findsOneWidget,
      );
      expect(find.text('Voice A'), findsOneWidget);
      expect(find.text('Voice B'), findsOneWidget);
      expect(find.text('Voice A, Voice B'), findsNothing);

      final cover = tester.getRect(
        find.byKey(const ValueKey('cover-asmr-one-33')),
      );
      final cc = tester.getRect(
        find.byKey(const ValueKey('work-card-subtitle-cc')),
      );
      expect(cc.left, greaterThanOrEqualTo(cover.left));
      expect(cc.bottom, lessThanOrEqualTo(cover.bottom + 1));
    },
  );

  test('all price schemes use their declared bands and readable text', () {
    double contrast(Color first, Color second) {
      final lighter = first.computeLuminance() > second.computeLuminance()
          ? first.computeLuminance()
          : second.computeLuminance();
      final darker = first.computeLuminance() > second.computeLuminance()
          ? second.computeLuminance()
          : first.computeLuminance();
      return (lighter + 0.05) / (darker + 0.05);
    }

    final colors = ColorScheme.fromSeed(seedColor: const Color(0xFF526B62));
    for (final colorScheme in PriceTagColorScheme.values) {
      final bands = priceTagBandsFor(colorScheme);
      for (var index = 0; index < bands.length; index++) {
        final band = bands[index];
        final price = band.maxPrice ?? 5000;
        expect(
          priceTagColor(price, colors, scheme: colorScheme),
          band.color,
          reason: '${colorScheme.label} maps ¥$price from its band data',
        );
        expect(
          contrast(
            priceTagTextColor(price, colors, scheme: colorScheme),
            priceTagColor(price, colors, scheme: colorScheme),
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${colorScheme.label} keeps ¥$price readable',
        );
        if (band.maxPrice != null && index + 1 < bands.length) {
          expect(
            priceTagColor(price + 1, colors, scheme: colorScheme),
            bands[index + 1].color,
          );
        }
      }
    }
    expect(ratingTagColor(4.75, colors), isNot(ratingTagColor(3.5, colors)));
  });

  test('zero and five-star markers stay distinct and visible on blue', () {
    const blue = Color(0xFF2196F3);
    final zero = ratingStarColor(0);
    final five = ratingStarColor(5);

    double contrast(Color first, Color second) {
      final lighter = first.computeLuminance() > second.computeLuminance()
          ? first.computeLuminance()
          : second.computeLuminance();
      final darker = first.computeLuminance() > second.computeLuminance()
          ? second.computeLuminance()
          : first.computeLuminance();
      return (lighter + 0.05) / (darker + 0.05);
    }

    expect(zero, isNot(five));
    expect(zero, isNot(Colors.white));
    expect(zero.a, lessThan(1));
    expect(zero.b, greaterThan(zero.r));
    expect(five.r, greaterThan(five.b));
    expect(contrast(zero, blue), greaterThanOrEqualTo(2));
    expect(contrast(five, blue), greaterThanOrEqualTo(1.7));
  });

  testWidgets('long metadata labels truncate inside their chip bounds', (
    tester,
  ) async {
    const longCircle = '极其漫长且没有分隔符的社团名称必须在胶囊内部安全省略不能顶破任何边界';
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'long-circle',
      rj: 'RJ000025',
      title: 'Long metadata',
      metadataJson: '{"circle":"$longCircle"}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: WorkCard(
              work: work,
              onTap: () {},
              onTagTap: (_) {},
              homeFeedStyle: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = tester.widget<Text>(find.text(longCircle));
    final chip = find.widgetWithText(ActionChip, longCircle);
    final chipRect = tester.getRect(chip);
    final labelRect = tester.getRect(find.text(longCircle));
    expect(label.maxLines, 1);
    expect(label.overflow, TextOverflow.ellipsis);
    expect(labelRect.left, greaterThanOrEqualTo(chipRect.left));
    expect(labelRect.right, lessThanOrEqualTo(chipRect.right));
  });

  testWidgets('rating capsule stays content-sized beside sales metadata', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'compact-rating',
      rj: 'RJ000026',
      title: 'Compact rating',
      metadataJson: '{"rate_average_2dp":4.76,"dl_count":1200}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: WorkCard(work: work, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getSize(find.byKey(const ValueKey('work-card-average-rating')))
          .width,
      lessThan(70),
    );
    expect(find.text('1200'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('price text uses a readable foreground over its gradient', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'price-contrast',
      rj: 'RJ000027',
      title: 'Price contrast',
      metadataJson: '{"price":950}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: WorkCard(work: work, onTap: () {}, onTagTap: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final price = tester.widget<Text>(find.text('¥950'));
    final foreground = price.style?.color;
    final background = priceTagColor(
      950,
      Theme.of(tester.element(find.text('¥950'))).colorScheme,
    );
    final priceChip = tester.widget<ActionChip>(
      find.widgetWithText(ActionChip, '¥950'),
    );
    expect(priceChip.side, isNotNull);
    expect(priceChip.side!.width, greaterThan(0));
    final lighter =
        foreground!.computeLuminance() > background.computeLuminance()
        ? foreground.computeLuminance()
        : background.computeLuminance();
    final darker = foreground.computeLuminance() > background.computeLuminance()
        ? background.computeLuminance()
        : foreground.computeLuminance();
    expect((lighter + 0.05) / (darker + 0.05), greaterThanOrEqualTo(4.5));
  });

  testWidgets('work card follows the selected price scheme', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings =
        AppSettingsController(AppSettingsRepository(database: database))
          ..settings = const AppSettings(
            priceTagColorScheme: PriceTagColorScheme.lowNoise,
          );
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'price-scheme-switch',
      rj: 'RJ000030',
      title: 'Price scheme switch',
      metadataJson: '{"price":950}',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppSettingsScope(
          controller: settings,
          child: Scaffold(
            body: SizedBox(
              width: 180,
              height: 320,
              child: WorkCard(
                work: work,
                onTap: () {},
                onTagTap: (_) {},
                orderedCategories: const [CardTagCategory.price],
                visibleCategories: const {CardTagCategory.price},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    ActionChip priceChip() =>
        tester.widget<ActionChip>(find.widgetWithText(ActionChip, '¥950'));
    var colors = Theme.of(tester.element(find.text('¥950'))).colorScheme;
    expect(
      priceChip().backgroundColor,
      priceTagColor(
        950,
        colors,
        scheme: PriceTagColorScheme.lowNoise,
      ).withValues(alpha: 0.84),
    );

    await tester.runAsync(
      () => settings.setPriceTagColorScheme(PriceTagColorScheme.marketBands),
    );
    await tester.pumpAndSettle();
    colors = Theme.of(tester.element(find.text('¥950'))).colorScheme;
    expect(
      priceChip().backgroundColor,
      priceTagColor(
        950,
        colors,
        scheme: PriceTagColorScheme.marketBands,
      ).withValues(alpha: 0.84),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('price custom value color takes precedence over the gradient', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'price-custom-color',
      rj: 'RJ000029',
      title: 'Custom price color',
      metadataJson: '{"price":500}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: WorkCard(
              work: work,
              onTap: () {},
              onTagTap: (_) {},
              categoryColorKeys: const {CardTagCategory.price: 'error'},
              valueColorKeys: const {'¥500': 'primary'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(find.text('¥500'))).colorScheme;
    final chip = tester.widget<ActionChip>(
      find.widgetWithText(ActionChip, '¥500'),
    );
    expect(
      chip.backgroundColor,
      scheme.primaryContainer.withValues(alpha: 0.82),
    );
    final side = chip.side;
    expect(side, isNotNull);
    expect(side!.style, BorderStyle.solid);
    expect(side.width, greaterThan(0));
  });

  testWidgets('non-interactive metadata chips keep enabled visual contrast', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'static-chip',
      rj: 'RJ000028',
      title: 'Static metadata',
      metadataJson: '{"circle":"Quiet Circle"}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            child: WorkCard(work: work, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(Chip, 'Quiet Circle'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Quiet Circle'), findsNothing);
  });

  testWidgets('rating chip stays blue while only its star changes color', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'rating-chip',
      rj: 'RJ000099',
      title: 'Rating chip',
      metadataJson: '{"rate_average_2dp":4.76}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: WorkCard(work: work, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rating = find.byKey(const ValueKey('work-card-average-rating'));
    final chip = tester.widget<Chip>(rating);
    expect(chip.padding, const EdgeInsets.symmetric(horizontal: 4));
    expect(
      chip.backgroundColor,
      const Color(0xFF2196F3).withValues(alpha: 0.84),
    );
    final star = tester.widget<Icon>(
      find.descendant(of: rating, matching: find.byType(Icon)),
    );
    expect(star.color, ratingStarColor(4.76));
    expect(star.size, 15);
    final score = tester.widget<Text>(find.text('4.76'));
    expect(score.style?.color, Colors.white);
    expect(score.style?.fontSize, 10.5);
  });

  testWidgets('home waterfall cards keep natural independent heights', (
    tester,
  ) async {
    final works = [
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '31',
        rj: 'RJ000031',
        title: 'Short title',
        duration: Duration(minutes: 45),
      ),
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '32',
        rj: 'RJ000032',
        title: 'A much longer title that must remain fully visible in its own waterfall card instead of being clipped',
        tags: [
          'tag one',
          'tag two',
          'tag three',
          'tag four',
          'tag five',
          'tag six',
          'tag seven',
          'tag eight',
        ],
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 700,
            child: CustomScrollView(
              slivers: [
                WorkCardGridSliver(
                  itemCount: works.length,
                  masonry: true,
                  itemBuilder: (context, index) => WorkCard(
                    work: works[index],
                    onTap: () {},
                    expandContent: true,
                    homeFeedStyle: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final firstRect = tester.getRect(find.byType(Card).at(0));
    final secondRect = tester.getRect(find.byType(Card).at(1));
    final title = tester.widget<Text>(find.text(works[1].title));
    expect(firstRect.height, isNot(secondRect.height));
    expect(title.maxLines, isNull);
    expect(find.text('tag eight'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('work-card-duration-overlay')),
        matching: find.text('45min'),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.text('45min')).style?.fontSize,
      closeTo(10, 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide saved row lays out a single card with row actions', (
    tester,
  ) async {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: 'eara-saved-subtitle',
      rj: 'RJ001234',
      title: 'Saved subtitle work',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 772,
            child: CustomScrollView(
              slivers: [
                WorkCardGridSliver(
                  columnCount: 4,
                  itemCount: 1,
                  itemBuilder: (context, index) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WorkCard(work: work, onTap: () {}),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.favorite),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text(work.title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
