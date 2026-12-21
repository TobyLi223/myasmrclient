import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/discover/work_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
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

void main() {
  setUpAll(sqfliteFfiInit);

  test('phones keep Kikoeru-style two-column cards', () {
    expect(workCardColumnCount(330, 170), 2);
    expect(workCardColumnCount(390, 250), 2);
    expect(workCardColumnCount(350, 170), 2);
    expect(workCardColumnCount(800, 170), 4);
    expect(workCardColumnCount(800, 100), 6);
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
        metadataJson: '{"release":"2026-12-19"}',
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
      expect(rjRect.left, lessThan(cardRect.center.dx));
      expect(rjRect.top, lessThan(dateRect.top));
      expect(dateRect.right, greaterThan(cardRect.center.dx));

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

  testWidgets('language chips expand edition titles and RJ opens the work', (
    tester,
  ) async {
    var openCount = 0;
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '21',
      rj: 'RJ000021',
      title: '日本語の作品名',
      metadataJson: '''
        {
          "language_editions": [{"lang":"ja"}, {"lang":"zh-CN"}],
          "translation_info":{"is_original":false,"lang":"zh-CN"},
          "other_language_editions_in_db":[
            {"lang":"zh-CN","title":"简体中文标题","is_original":false},
            {"lang":"zh-TW","title":"繁體中文標題","is_original":false}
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
              child: WorkCard(work: work, onTap: () => openCount++),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('language-expander')));
    await tester.pumpAndSettle();

    expect(find.text('简体中文标题'), findsNothing);
    expect(find.text('繁體中文標題'), findsOneWidget);
    expect(find.byKey(const ValueKey('work-card-expanded-rj')), findsOneWidget);
    expect(openCount, 0);

    await tester.tap(find.byKey(const ValueKey('work-card-rj')));
    await tester.pump();
    expect(openCount, 1);
  });

  testWidgets(
    'compact language chip hides current edition and uses tight labels',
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

      final languageChip = find.byKey(const ValueKey('language-expander'));
      expect(find.text('日繁英韩'), findsOneWidget);
      expect(tester.getSize(languageChip).width, lessThan(76));
      expect(find.textContaining(' · '), findsNothing);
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

  test(
    'price gradient follows blue red muted violet without green detours',
    () {
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF526B62));
      final zero = priceTagColor(0, scheme);
      final low = priceTagColor(165, scheme);
      final middle = priceTagColor(950, scheme);
      final high = priceTagColor(1900, scheme);

      expect(zero, const Color(0xFF5C81B0));
      expect(low.b, greaterThan(low.r));
      expect(low.b, greaterThan(low.g));
      expect(middle.r, greaterThan(middle.g));
      expect(middle.r, greaterThan(middle.b));
      expect(high.b, greaterThan(high.r));
      expect(high.r, greaterThan(high.g));
      expect(middle.r - middle.g, lessThan(55));
      expect(middle.r - middle.b, lessThan(55));

      double contrast(Color first, Color second) {
        final lighter = first.computeLuminance() > second.computeLuminance()
            ? first.computeLuminance()
            : second.computeLuminance();
        final darker = first.computeLuminance() > second.computeLuminance()
            ? second.computeLuminance()
            : first.computeLuminance();
        return (lighter + 0.05) / (darker + 0.05);
      }

      for (final price in [0, 165, 950, 1900]) {
        expect(
          contrast(
            priceTagTextColor(price, scheme),
            priceTagColor(price, scheme),
          ),
          greaterThanOrEqualTo(4.5),
          reason: '¥$price text remains readable',
        );
      }
      expect(ratingTagColor(4.75, scheme), isNot(ratingTagColor(3.5, scheme)));
    },
  );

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
    final lighter =
        foreground!.computeLuminance() > background.computeLuminance()
        ? foreground.computeLuminance()
        : background.computeLuminance();
    final darker = foreground.computeLuminance() > background.computeLuminance()
        ? background.computeLuminance()
        : foreground.computeLuminance();
    expect((lighter + 0.05) / (darker + 0.05), greaterThanOrEqualTo(4.5));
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
