import 'dart:io';
import 'dart:typed_data';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/saved_work_options.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  late AppDatabase database;
  late WorkRepository repository;

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    repository = WorkRepository(database: database);
  });

  tearDown(() => database.close());

  SourceWork sourceWork({
    required String sourceKey,
    required String sourceId,
    String rj = 'RJ001234',
    String title = 'A quiet evening',
  }) => SourceWork(
    sourceKey: sourceKey,
    sourceId: sourceId,
    rj: rj,
    title: title,
    coverUrl: 'https://example.test/cover.jpg',
    pageUrl: 'https://example.test/work',
    metadataJson: '{"artist":"circle"}',
  );

  SourceWork sourceWorkWithMetadata() => SourceWork(
    sourceKey: 'eara',
    sourceId: 'work-10',
    rj: 'RJ00999999',
    title: 'Night Rain',
    coverUrl: 'https://japaneseasmr.com/covers/night-rain.jpg',
    tags: const ['Whispers', 'Sleep'],
    duration: const Duration(minutes: 42),
    tracks: const [
      TrackNode(
        trackKey: 'audio-1',
        parentKey: null,
        title: 'Night Rain.mp3',
        type: 'audio',
        duration: Duration(seconds: 90),
        streamUrl: 'https://media.example/night-rain.mp3',
        mimeType: 'audio/mpeg',
        fileSizeBytes: 987654,
        sortOrder: 0,
      ),
    ],
  );

  test(
    'refreshing a Japanese ASMR observation leaves the shared title alone',
    () async {
      await repository.upsertSourceWork(
        sourceWork(
          sourceKey: 'eara',
          sourceId: 'eara-42',
          title: 'Shared title',
        ),
      );
      await repository.setFavorite('RJ001234', true);
      await repository.upsertSourceWork(
        sourceWork(
          sourceKey: 'japanese-asmr',
          sourceId: '153115',
          title: 'Original post',
        ),
      );
      await repository.upsertSourceWork(
        sourceWork(
          sourceKey: 'japanese-asmr',
          sourceId: '153115',
          title: 'Updated post',
        ),
      );

      final shared = (await repository.getWork('RJ001234'))!;
      expect(shared.title, 'Shared title');
      expect(shared.isFavorite, isTrue);
      expect(
        shared.sourceWorks
            .singleWhere((work) => work.sourceKey == 'japanese-asmr')
            .title,
        'Updated post',
      );
    },
  );

  test('fresh schema creates local saved collections and indexes', () async {
    final tables = await database.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table'",
    );
    final indexes = await database.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index'",
    );
    expect(
      tables.map((row) => row['name']),
      containsAll(['saved_collections', 'saved_collection_works']),
    );
    expect(
      indexes.map((row) => row['name']),
      containsAll([
        'idx_saved_state_favorite_updated',
        'idx_saved_collection_works_rj',
        'idx_catalog_terms_suggest_order',
        'idx_catalog_term_entity_names_search',
      ]),
    );
    final catalogTables = await database.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    expect(
      catalogTables.map((row) => row['name']),
      containsAll([
        'catalog_term_entities',
        'catalog_term_entity_names',
        'catalog_term_mappings',
        'catalog_term_sync_state',
      ]),
    );
    final sourceColumns = await database.database.rawQuery(
      'PRAGMA table_info(source_works)',
    );
    expect(
      sourceColumns.map((row) => row['name']),
      containsAll([
        'thumbnail_cover_url',
        'thumbnail_cache_url',
        'thumbnail_bytes',
        'thumbnail_cached_at',
      ]),
    );
  });

  test('seeds canonical age ratings with localized names for cross-source mapping', () async {
    final rows = await database.database.query(
      'catalog_term_entity_names',
      columns: ['source_term_id', 'locale', 'display_value'],
      where: 'source_key = ? AND term_type = ?',
      whereArgs: ['canonical', 'age_rating'],
      orderBy: 'source_term_id, locale',
    );

    expect(
      rows.map(
        (row) =>
            '${row['source_term_id']}:${row['locale']}:${row['display_value']}',
      ),
      containsAll([
        'general:zh-Hans:全年龄',
        'general:zh-Hant:全年齡',
        'general:ja:全年齢',
        'general:en:All ages',
        'general:romaji:zen nenrei',
        'r15:zh-Hans:R-15',
        'r15:ja:R-15',
        'r15:en:R-15',
        'adult:zh-Hans:R-18',
        'adult:zh-Hant:R-18',
        'adult:ja:成人向け',
        'adult:en:Adult',
        'adult:romaji:seijin-muke',
      ]),
    );
    expect(rows.map((row) => row['source_term_id']).toSet(), {
      'general',
      'r15',
      'adult',
    });
    expect(
      (await repository.suggestCanonicalAgeRatings(query: '全年龄'))
          .map((term) => term.key),
      ['general'],
    );
    expect(
      (await repository.suggestCanonicalAgeRatings(query: 'R15')).single.key,
      'r15',
    );
    expect(
      (await repository.suggestCanonicalAgeRatings(query: '成人向け'))
          .single
          .excludeExpression,
      r'$-age:adult$',
    );
    expect(
      (await repository.suggestCanonicalAgeRatings(query: r'$-age:adult$'))
          .map((term) => term.excludeExpression),
      [r'$-age:adult$'],
    );
  });

  test(
    'version 12 catalog upgrades without discarding learned names',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'asmr-client-catalog-v12-db-',
      );
      final path = '${directory.path}${Platform.pathSeparator}catalog.sqlite';
      AppDatabase? upgraded;
      try {
        final legacy = await databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: 12,
            onCreate: (db, _) async {
              await db.execute('''
              CREATE TABLE catalog_terms (
                source_key TEXT NOT NULL,
                term_type TEXT NOT NULL,
                normalized_value TEXT NOT NULL,
                display_value TEXT NOT NULL,
                first_seen_at TEXT NOT NULL,
                PRIMARY KEY (source_key, term_type, normalized_value)
              )
            ''');
              await db.execute('''
              CREATE INDEX idx_catalog_terms_prefix
              ON catalog_terms(source_key, term_type, normalized_value)
            ''');
              await db.insert('catalog_terms', {
                'source_key': 'asmr-one',
                'term_type': 'tag',
                'normalized_value': 'whispers',
                'display_value': 'Whispers',
                'first_seen_at': '2026-12-20T00:00:00.000Z',
              });
            },
          ),
        );
        await legacy.close();

        upgraded = await AppDatabase.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final names = await upgraded.database.query(
          'catalog_terms',
          where: 'source_key = ? AND term_type = ?',
          whereArgs: ['asmr-one', 'tag'],
        );
        final tables = await upgraded.database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        );
        final indexes = await upgraded.database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'index'",
        );
        expect(names.single['display_value'], 'Whispers');
        expect(
          tables.map((row) => row['name']),
          containsAll([
            'catalog_term_entities',
            'catalog_term_entity_names',
            'catalog_term_mappings',
            'catalog_term_sync_state',
          ]),
        );
        final ageRatingIds = await upgraded.database.rawQuery('''
          SELECT source_term_id
          FROM catalog_term_entities
          WHERE source_key = 'canonical' AND term_type = 'age_rating'
          ORDER BY source_term_id
          ''');
        expect(ageRatingIds.map((row) => row['source_term_id']), [
          'adult',
          'general',
          'r15',
        ]);
        expect(
          indexes.map((row) => row['name']),
          contains('idx_catalog_terms_suggest_order'),
        );
        expect(
          indexes.map((row) => row['name']),
          isNot(contains('idx_catalog_terms_prefix')),
        );
      } finally {
        await upgraded?.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('persists source and track metadata for display', () async {
    await repository.upsertSourceWork(sourceWorkWithMetadata());

    final stored = (await repository.getWork('RJ00999999'))!.sourceWorks.single;
    expect(stored.tags, ['Whispers', 'Sleep']);
    expect(stored.duration, const Duration(minutes: 42));
    expect(stored.tracks.single.mimeType, 'audio/mpeg');
    expect(stored.tracks.single.fileSizeBytes, 987654);
  });

  test(
    'stores card metadata and thumbnail bytes in the same source record',
    () async {
      final card = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'card-10',
        rj: 'RJ00999998',
        title: 'Cached card',
        coverUrl: 'https://covers.test/main.jpg',
        thumbnailCoverUrl: 'https://covers.test/240x240.jpg',
        metadataJson: '{"circle":"Quiet Circle"}',
        tags: const ['Whispers'],
        duration: const Duration(minutes: 4),
        thumbnailBytes: Uint8List.fromList([10, 20, 30, 40]),
      );

      await repository.upsertSourceWork(card);

      final stored = (await repository.getWork('RJ00999998'))!
          .sourceWorks
          .single;
      final sourceRow = (await database.database.query(
        'source_works',
        where: 'source_key = ? AND source_id = ?',
        whereArgs: ['asmr-one', 'card-10'],
      )).single;
      expect(stored.title, 'Cached card');
      expect(stored.coverUrl, 'https://covers.test/main.jpg');
      expect(stored.thumbnailCoverUrl, 'https://covers.test/240x240.jpg');
      expect(stored.tags, ['Whispers']);
      expect(stored.thumbnailBytes, [10, 20, 30, 40]);
      expect(sourceRow['thumbnail_bytes'], [10, 20, 30, 40]);

      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'card-10',
          rj: 'RJ00999998',
          title: 'Updated card title',
          coverUrl: 'https://covers.test/main.jpg',
          thumbnailCoverUrl: 'https://covers.test/240x240.jpg',
          tags: ['Whispers', 'Rain'],
        ),
      );
      final updated = (await repository.getWork('RJ00999998'))!
          .sourceWorks
          .single;
      expect(updated.title, 'Updated card title');
      expect(updated.thumbnailBytes, [10, 20, 30, 40]);
    },
  );

  test('clears only cached card cover blobs', () async {
    await repository.upsertSourceWork(
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'card-cache',
        rj: 'RJ00999994',
        title: 'Cached cover',
        coverUrl: 'https://covers.test/main.jpg',
        thumbnailCoverUrl: 'https://covers.test/thumb.jpg',
        thumbnailBytes: Uint8List.fromList([1, 2, 3]),
      ),
    );

    expect(await repository.cachedCardCoverBytes(), 3);
    expect(await repository.clearCachedCardCovers(), 1);
    final stored = (await repository.getWork('RJ00999994'))!.sourceWorks.single;
    expect(stored.thumbnailBytes, isNull);
    expect(stored.coverUrl, 'https://covers.test/main.jpg');
    expect(stored.thumbnailCoverUrl, 'https://covers.test/thumb.jpg');
    expect(await repository.cachedCardCoverBytes(), 0);
  });

  test(
    'keeps the complete card cache when a later detail response omits covers',
    () async {
      final card = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'card-partial',
        rj: 'RJ00999997',
        title: 'Card before detail',
        coverUrl: 'https://covers.test/main.jpg',
        thumbnailCoverUrl: 'https://covers.test/240x240.jpg',
        metadataJson: '{"circle":"Circle"}',
        tags: const ['Rain'],
        thumbnailBytes: Uint8List.fromList([1, 2, 3]),
      );
      await repository.upsertSourceWork(card);

      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'card-partial',
          rj: 'RJ00999997',
          title: 'Detail without cover',
          metadataJson: '{"title_only":true}',
        ),
      );

      final stored = (await repository.getWork('RJ00999997'))!
          .sourceWorks
          .single;
      expect(stored.title, 'Detail without cover');
      expect(stored.coverUrl, card.coverUrl);
      expect(stored.thumbnailCoverUrl, card.thumbnailCoverUrl);
      expect(stored.thumbnailBytes, [1, 2, 3]);
    },
  );

  test(
    'keeps detailed metadata when a later feed card is less complete',
    () async {
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'detail-10',
          rj: 'RJ00999995',
          title: 'Complete detail',
          metadataJson:
              '{"circle":"Quiet Circle","language_editions":'
              '[{"lang":"JPN","workno":"RJ00999995"}],'
              '"translation_info":{"lang":"CHI_HANT","is_original":false}}',
          tags: ['Whispers', 'Rain'],
          duration: Duration(minutes: 12),
        ),
      );

      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: 'detail-10',
          rj: 'RJ00999995',
          title: 'Feed card',
          metadataJson:
              '{"title":"Feed card","translation_info":{"is_original":false}}',
          tags: ['Whispers'],
        ),
      );

      final stored = (await repository.getWork('RJ00999995'))!
          .sourceWorks
          .single;
      expect(stored.metadataJson, contains('"language_editions"'));
      expect(stored.metadataJson, contains('"circle":"Quiet Circle"'));
      expect(stored.metadataJson, contains('"lang":"CHI_HANT"'));
      expect(stored.tags, ['Whispers']);
      expect(stored.duration, const Duration(minutes: 12));
      expect(stored.title, 'Feed card');
    },
  );

  test('an old image callback cannot replace a newer card cover', () async {
    await repository.upsertSourceWork(
      const SourceWork(
        sourceKey: 'eara',
        sourceId: 'card-race',
        rj: 'RJ00999996',
        title: 'Latest card',
        coverUrl: 'https://covers.test/new.jpg',
      ),
    );

    final accepted = await repository.persistCardCoverBytes(
      sourceKey: 'eara',
      sourceId: 'card-race',
      cardCoverUrl: 'https://covers.test/old.jpg',
      bytes: Uint8List.fromList([9, 9, 9]),
    );
    expect(accepted, isFalse);
    final stored = (await repository.getWork('RJ00999996'))!.sourceWorks.single;
    expect(stored.thumbnailBytes, isNull);
  });

  test('does not rewrite identical cached card cover bytes', () async {
    await repository.upsertSourceWork(
      const SourceWork(
        sourceKey: 'eara',
        sourceId: 'card-identical-bytes',
        rj: 'RJ00999994',
        title: 'Cached cover',
        coverUrl: 'https://covers.test/card.jpg',
      ),
    );
    final bytes = Uint8List.fromList([3, 5, 8, 13]);

    await repository.persistCardCoverBytes(
      sourceKey: 'eara',
      sourceId: 'card-identical-bytes',
      cardCoverUrl: 'https://covers.test/card.jpg',
      bytes: bytes,
    );
    final before = await database.database.rawQuery(
      'SELECT total_changes() AS changes',
    );
    await repository.persistCardCoverBytes(
      sourceKey: 'eara',
      sourceId: 'card-identical-bytes',
      cardCoverUrl: 'https://covers.test/card.jpg',
      bytes: Uint8List.fromList(bytes),
    );
    final after = await database.database.rawQuery(
      'SELECT total_changes() AS changes',
    );

    expect(after.single['changes'], before.single['changes']);
  });

  test('changing the cover URL invalidates the old thumbnail bytes', () async {
    await repository.upsertSourceWork(
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'card-url-change',
        rj: 'RJ00999995',
        title: 'Old cover',
        coverUrl: 'https://covers.test/old-main.jpg',
        thumbnailCoverUrl: 'https://covers.test/old-thumb.jpg',
        thumbnailBytes: Uint8List.fromList([4, 5, 6]),
      ),
    );
    await repository.upsertSourceWork(
      const SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'card-url-change',
        rj: 'RJ00999995',
        title: 'New cover',
        coverUrl: 'https://covers.test/new-main.jpg',
      ),
    );

    final stored = (await repository.getWork('RJ00999995'))!.sourceWorks.single;
    expect(stored.coverUrl, 'https://covers.test/new-main.jpg');
    expect(stored.thumbnailCoverUrl, isNull);
    expect(stored.thumbnailBytes, isNull);
  });

  test(
    'adds encountered ASMR.ONE tags, circles, and voices to local terms',
    () async {
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '101',
          rj: 'RJ001234',
          title: 'Catalog terms',
          tags: ['Whispers', 'Sleep'],
          metadataJson: '{"circle":"Quiet Circle","vas":["Voice A","Voice B"]}',
        ),
      );
      await repository.upsertSourceWork(
        const SourceWork(
          sourceKey: 'asmr-one',
          sourceId: '102',
          rj: 'RJ001235',
          title: 'Repeated term',
          tags: ['whispers'],
          metadataJson: '{"circle":"Quiet Circle"}',
        ),
      );

      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.tag,
          query: 'wh',
        ),
        ['Whispers'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.circle,
          query: 'quiet',
        ),
        ['Quiet Circle'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.voiceActor,
          query: 'voice',
        ),
        ['Voice A', 'Voice B'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.tag,
          query: 'pers',
        ),
        ['Whispers'],
      );
    },
  );

  test(
    'stores localized catalog names with source IDs and future mappings',
    () async {
      final syncedAt = DateTime.now().toUtc();
      await repository.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        syncedAt: syncedAt,
        termsByKind: {
          CatalogTermKind.tag: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.tag,
              sourceTermId: '509',
              names: [
                CatalogTermName(locale: 'ja', value: '3D作品'),
                CatalogTermName(locale: 'zh-Hans', value: '3D作品'),
                CatalogTermName(locale: 'en', value: '3D Works'),
              ],
            ),
          ],
          CatalogTermKind.circle: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.circle,
              sourceTermId: '37739',
              names: [CatalogTermName(locale: 'romaji', value: '072LABO')],
            ),
          ],
          CatalogTermKind.voiceActor: const [
            CatalogTermRecord(
              sourceKey: 'asmr-one',
              kind: CatalogTermKind.voiceActor,
              sourceTermId: 'voice-id',
              names: [
                CatalogTermName(locale: 'ja', value: '夜見ねむ'),
                CatalogTermName(locale: 'zh-Hans', value: '夜见眠'),
                CatalogTermName(locale: 'en', value: 'Yorumi Nemu'),
              ],
            ),
          ],
        },
      );

      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.tag,
          query: 'works',
        ),
        ['3D Works'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.tag,
          query: '作品',
        ),
        ['3D作品'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.circle,
          query: 'labo',
        ),
        ['072LABO'],
      );
      expect(
        await repository.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.voiceActor,
          query: '夜见',
        ),
        ['夜见眠'],
      );
      expect(
        await repository.catalogTermsNeedRefresh(sourceKey: 'asmr-one'),
        isFalse,
      );
      final localizedRows = await database.database.query(
        'catalog_term_entity_names',
        where: 'source_key = ? AND term_type = ? AND source_term_id = ?',
        whereArgs: ['asmr-one', 'tag', '509'],
        orderBy: 'locale',
      );
      expect(
        localizedRows.map((row) => '${row['locale']}:${row['display_value']}'),
        containsAll(['en:3D Works', 'ja:3D作品', 'zh-Hans:3D作品']),
      );

      await repository.upsertCatalogTermCatalog(
        sourceKey: 'japanese-asmr',
        termsByKind: {
          CatalogTermKind.tag: const [
            CatalogTermRecord(
              sourceKey: 'japanese-asmr',
              kind: CatalogTermKind.tag,
              sourceTermId: 'tag-3d',
              names: [CatalogTermName(locale: 'en', value: '3D Works')],
            ),
          ],
          CatalogTermKind.circle: const [],
          CatalogTermKind.voiceActor: const [],
        },
      );
      await repository.linkCatalogTermEntities(
        sourceKey: 'asmr-one',
        kind: CatalogTermKind.tag,
        sourceTermId: '509',
        targetSourceKey: 'japanese-asmr',
        targetKind: CatalogTermKind.tag,
        targetSourceTermId: 'tag-3d',
      );
      expect(
        await database.database.query('catalog_term_mappings'),
        hasLength(1),
      );
    },
  );

  test(
    'catalog suggestion query uses its order index without a temp sort',
    () async {
      final plan = await database.database.rawQuery(
        '''
      EXPLAIN QUERY PLAN
      SELECT display_value
      FROM catalog_terms
      WHERE source_key = ? AND term_type = ? AND normalized_value LIKE ?
      ORDER BY display_value COLLATE NOCASE
      LIMIT 12
      ''',
        ['asmr-one', 'tag', '%voice%'],
      );
      final details = plan.map((row) => '${row['detail']}').join(' ');
      expect(details, contains('idx_catalog_terms_suggest_order'));
      expect(details, isNot(contains('TEMP B-TREE')));
    },
  );

  test('merges distinct source IDs under one normalized RJ', () async {
    await repository.upsertSourceWork(
      sourceWork(sourceKey: 'asmr-one', sourceId: '101', rj: ' rj001234 '),
    );
    await repository.upsertSourceWork(
      sourceWork(
        sourceKey: 'japanese-asmr',
        sourceId: 'work-9',
        title: 'Other title',
      ),
    );

    final work = await repository.getWork('RJ001234');
    expect(work, isNotNull);
    expect(work!.rj, 'RJ001234');
    expect(work.title, 'A quiet evening');
    expect(work.sourceWorks, hasLength(2));
    expect(await repository.listLibrary(), hasLength(1));
  });

  test('re-import preserves favorite and playback state', () async {
    await repository.upsertSourceWork(
      SourceWork(
        sourceKey: 'asmr-one',
        sourceId: '101',
        rj: 'RJ001234',
        title: 'A quiet evening',
        tracks: const [
          TrackNode(
            trackKey: 'track-1',
            parentKey: null,
            title: 'Track 1',
            type: 'audio',
            sortOrder: 0,
          ),
        ],
      ),
    );
    await repository.setFavorite('rj001234', true);
    final savedAt = DateTime.utc(2026, 12, 17, 2);
    await repository.savePlaybackState(
      PlaybackState(
        rj: 'RJ001234',
        sourceKey: 'asmr-one',
        sourceId: '101',
        trackKey: 'track-1',
        position: const Duration(seconds: 83),
        updatedAt: savedAt,
      ),
    );

    await repository.upsertSourceWork(
      sourceWork(
        sourceKey: 'asmr-one',
        sourceId: '101',
        title: 'Updated source title',
      ),
    );

    expect((await repository.getWork('RJ001234'))!.isFavorite, isTrue);
    expect(
      (await repository.getWork('RJ001234'))!.sourceWorks.single.tracks,
      hasLength(1),
    );
    expect(await repository.listSaved(), hasLength(1));
    final playback = await repository.getPlaybackState('rj001234');
    expect(playback!.trackKey, 'track-1');
    expect(playback.position, const Duration(seconds: 83));
    expect(playback.updatedAt, savedAt);
  });

  test(
    'favorite listening state filters locally and un-favorite disappears',
    () async {
      for (final item in [
        ('RJ001001', 'First'),
        ('RJ001002', 'Second'),
        ('RJ001003', 'Third'),
      ]) {
        await repository.upsertSourceWork(
          SourceWork(
            sourceKey: 'asmr-one',
            sourceId: item.$1,
            rj: item.$1,
            title: item.$2,
          ),
        );
        await repository.setFavorite(item.$1, true);
      }
      await repository.setListeningState('RJ001002', ListeningState.listened);
      await repository.setListeningState('RJ001003', ListeningState.replay);
      await repository.setFavorite('RJ001001', false);

      expect((await repository.listSaved()).map((work) => work.rj).toSet(), {
        'RJ001002',
        'RJ001003',
      });
      expect(
        (await repository.listSaved(listeningState: ListeningState.listened))
            .map((work) => work.rj),
        ['RJ001002'],
      );
      expect(
        (await repository.getWork('RJ001002'))!.listeningState,
        ListeningState.listened,
      );
      await repository.setFavorite('RJ001001', true);
      expect(
        (await repository.getWork('RJ001001'))!.listeningState,
        ListeningState.marked,
      );
      expect(await repository.listSaved(), hasLength(3));
    },
  );

  test('stores a personal rating and review with the saved favorite', () async {
    await repository.upsertSourceWork(
      sourceWork(sourceKey: 'asmr-one', sourceId: '101'),
    );
    await repository.setFavorite('RJ001234', true);

    await repository.setPersonalReview(
      'RJ001234',
      rating: 4.5,
      reviewText: 'Warm performance and clean recording.',
    );

    final work = (await repository.getWork('RJ001234'))!;
    expect(work.personalRating, 4.5);
    expect(work.personalReview, 'Warm performance and clean recording.');
  });

  test('personal reviews are listed separately from favorite works', () async {
    await repository.upsertSourceWork(
      sourceWork(sourceKey: 'asmr-one', sourceId: '234'),
    );
    await repository.upsertSourceWork(
      sourceWork(sourceKey: 'asmr-one', sourceId: '235', rj: 'RJ001235'),
    );
    await repository.setPersonalReview(
      'RJ001234',
      rating: 4,
      reviewText: 'Excellent mix.',
    );
    await repository.setFavorite('RJ001235', true);

    expect((await repository.listPersonalReviews()).map((work) => work.rj), [
      'RJ001234',
    ]);
    expect((await repository.listSaved()).map((work) => work.rj), ['RJ001235']);
  });

  test('saved sorting reads Kikoeru metadata fields', () async {
    final works = [
      (
        'RJ001101',
        'Older release',
        '{"userRating":2,"release":"2022-01-01","review_count":20,"dl_count":100,"nsfw":0}',
      ),
      (
        'RJ001102',
        'Higher rating',
        '{"userRating":5,"release":"2024-01-01","review_count":40,"dl_count":500,"nsfw":1}',
      ),
      ('RJ001103', 'Missing metadata', '{}'),
    ];
    for (final item in works) {
      await repository.upsertSourceWork(
        SourceWork(
          sourceKey: 'asmr-one',
          sourceId: item.$1,
          rj: item.$1,
          title: item.$2,
          metadataJson: item.$3,
        ),
      );
      await repository.setFavorite(item.$1, true);
    }

    expect(
      (await repository.listSaved(
        sort: SavedSortOption.userRating,
        direction: SavedSortDirection.descending,
      )).map((work) => work.rj),
      ['RJ001102', 'RJ001101', 'RJ001103'],
    );
    expect(
      (await repository.listSaved(
        sort: SavedSortOption.release,
        direction: SavedSortDirection.ascending,
      )).map((work) => work.rj),
      ['RJ001101', 'RJ001102', 'RJ001103'],
    );
    expect(
      (await repository.listSaved(
        sort: SavedSortOption.downloadCount,
        direction: SavedSortDirection.descending,
      )).map((work) => work.rj),
      ['RJ001102', 'RJ001101', 'RJ001103'],
    );
  });

  test(
    'local collections retain RJ membership and count only favorites',
    () async {
      await repository.upsertSourceWork(
        sourceWork(sourceKey: 'asmr-one', sourceId: '101', rj: 'RJ001234'),
      );
      await repository.upsertSourceWork(
        sourceWork(sourceKey: 'asmr-one', sourceId: '102', rj: 'RJ005678'),
      );
      await repository.setFavorite('RJ001234', true);
      await repository.setFavorite('RJ005678', true);
      final collectionId = await repository.createSavedCollection('通勤');
      await repository.setSavedCollectionMembership(
        collectionId,
        'rj001234',
        true,
      );
      await repository.setSavedCollectionMembership(
        collectionId,
        'RJ001234',
        true,
      );

      expect(await repository.countSavedWorks(), 2);
      expect(
        (await repository.listSaved(collectionId: collectionId))
            .map((work) => work.rj),
        ['RJ001234'],
      );
      expect((await repository.listSavedCollections()).single.workCount, 1);
      expect(
        (await repository.listSavedCollectionIds(['RJ001234']))['RJ001234'],
        {collectionId},
      );

      await repository.setFavorite('RJ001234', false);
      expect((await repository.listSavedCollections()).single.workCount, 0);
      await repository.setFavorite('RJ001234', true);
      expect((await repository.listSavedCollections()).single.workCount, 1);

      await repository.renameSavedCollection(collectionId, '休息');
      expect((await repository.listSavedCollections()).single.name, '休息');
      await repository.deleteSavedCollection(collectionId);
      expect(await repository.listSavedCollections(), isEmpty);
      expect(await repository.listSaved(collectionId: collectionId), isEmpty);
    },
  );

  test(
    'replaces tracks for one source work without affecting another',
    () async {
      await repository.upsertSourceWork(
        sourceWork(sourceKey: 'asmr-one', sourceId: '101'),
      );
      await repository.upsertSourceWork(
        sourceWork(sourceKey: 'japanese-asmr', sourceId: 'work-9'),
      );
      final firstTracks = [
        TrackNode(
          trackKey: 'main',
          parentKey: null,
          title: 'Main',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'audio',
          parentKey: 'main',
          title: 'Track 1',
          type: 'audio',
          duration: const Duration(minutes: 2),
          streamUrl: 'https://example.test/a.mp3',
          sortOrder: 0,
        ),
      ];
      await repository.replaceSourceTracks('asmr-one', '101', firstTracks);
      await repository.replaceSourceTracks('japanese-asmr', 'work-9', [
        TrackNode(
          trackKey: 'jp-audio',
          parentKey: null,
          title: 'JP Track',
          type: 'audio',
          sortOrder: 0,
        ),
      ]);
      await repository.replaceSourceTracks('asmr-one', '101', [
        TrackNode(
          trackKey: 'new-audio',
          parentKey: null,
          title: 'Replacement',
          type: 'audio',
          sortOrder: 0,
        ),
      ]);

      final work = (await repository.getWork('RJ001234'))!;
      expect(
        work.sourceWorks
            .firstWhere((item) => item.sourceKey == 'asmr-one')
            .tracks,
        hasLength(1),
      );
      expect(
        work.sourceWorks
            .firstWhere((item) => item.sourceKey == 'japanese-asmr')
            .tracks,
        hasLength(1),
      );
      expect(
        work.sourceWorks
            .firstWhere((item) => item.sourceKey == 'asmr-one')
            .tracks
            .single
            .trackKey,
        'new-audio',
      );
    },
  );

  test('rejects duplicate source ID attached to another RJ', () async {
    await repository.upsertSourceWork(
      sourceWork(sourceKey: 'asmr-one', sourceId: '101', rj: 'RJ001234'),
    );
    await expectLater(
      repository.upsertSourceWork(
        sourceWork(sourceKey: 'asmr-one', sourceId: '101', rj: 'RJ005678'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(await repository.getWork('RJ001234'), isNotNull);
    expect(await repository.getWork('RJ005678'), isNull);
  });

  test(
    'file-backed database retains catalog and local state after reopening',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'asmr-client-db-',
      );
      final path = '${directory.path}${Platform.pathSeparator}catalog.sqlite';
      AppDatabase? fileDatabase;
      AppDatabase? reopenedDatabase;
      try {
        final openedDatabase = await AppDatabase.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        fileDatabase = openedDatabase;
        final fileRepository = WorkRepository(database: openedDatabase);
        await fileRepository.upsertSourceWork(
          SourceWork(
            sourceKey: 'asmr-one',
            sourceId: '101',
            rj: 'RJ001234',
            title: 'A quiet evening',
            coverUrl: 'https://example.test/cover.jpg',
            thumbnailCoverUrl: 'https://example.test/thumb.jpg',
            thumbnailBytes: Uint8List.fromList([1, 3, 5, 7]),
          ),
        );
        await fileRepository.setFavorite('RJ001234', true);
        final savedAt = DateTime.utc(2026, 12, 17, 3);
        await fileRepository.savePlaybackState(
          PlaybackState(
            rj: 'RJ001234',
            sourceKey: 'asmr-one',
            sourceId: '101',
            trackKey: 'track-1',
            position: const Duration(seconds: 91),
            updatedAt: savedAt,
          ),
        );
        await openedDatabase.close();
        fileDatabase = null;

        final openedAgain = await AppDatabase.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        reopenedDatabase = openedAgain;
        final reopenedRepository = WorkRepository(database: openedAgain);
        expect(await reopenedRepository.getWork('RJ001234'), isNotNull);
        expect(
          (await reopenedRepository.getWork('RJ001234'))!.isFavorite,
          isTrue,
        );
        expect(
          (await reopenedRepository.getWork('RJ001234'))!
              .sourceWorks
              .single
              .thumbnailBytes,
          [1, 3, 5, 7],
        );
        final playback = await reopenedRepository.getPlaybackState('RJ001234');
        expect(playback!.position, const Duration(seconds: 91));
        expect(playback.updatedAt, savedAt);
      } finally {
        await fileDatabase?.close();
        await reopenedDatabase?.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('upgrades a v2 database without losing catalog rows', () async {
    final directory = await Directory.systemTemp.createTemp(
      'asmr-client-v2-db-',
    );
    final path = '${directory.path}${Platform.pathSeparator}catalog.sqlite';
    AppDatabase? upgraded;
    try {
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE works (
                rj TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE source_works (
                source_key TEXT NOT NULL,
                source_id TEXT NOT NULL,
                rj TEXT NOT NULL,
                title TEXT NOT NULL,
                cover_url TEXT,
                page_url TEXT,
                metadata_json TEXT,
                PRIMARY KEY (source_key, source_id)
              )
            ''');
            await db.execute('''
              CREATE TABLE tracks (
                source_key TEXT NOT NULL,
                source_id TEXT NOT NULL,
                track_key TEXT NOT NULL,
                parent_key TEXT,
                title TEXT NOT NULL,
                type TEXT NOT NULL,
                duration_ms INTEGER,
                stream_url TEXT,
                download_url TEXT,
                sort_order INTEGER NOT NULL,
                extra_json TEXT,
                PRIMARY KEY (source_key, source_id, track_key)
              )
            ''');
            await db.execute(
              'CREATE TABLE saved_state (rj TEXT PRIMARY KEY, is_favorite INTEGER NOT NULL, notes TEXT)',
            );
          },
        ),
      );
      await legacy.insert('works', {
        'rj': 'RJ001234',
        'title': 'Legacy work',
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-01T00:00:00.000Z',
      });
      await legacy.insert('source_works', {
        'source_key': 'asmr-one',
        'source_id': '101',
        'rj': 'RJ001234',
        'title': 'Legacy work',
      });
      await legacy.insert('saved_state', {
        'rj': 'RJ001234',
        'is_favorite': 1,
        'notes': 'Keep this note',
      });
      await legacy.insert('tracks', {
        'source_key': 'asmr-one',
        'source_id': '101',
        'track_key': 'legacy-track',
        'title': 'Legacy track.mp3',
        'type': 'audio',
        'duration_ms': 120000,
        'sort_order': 0,
      });
      await legacy.close();

      upgraded = await AppDatabase.open(
        path: path,
        factory: databaseFactoryFfi,
      );

      final workColumns = await upgraded.database.rawQuery(
        'PRAGMA table_info(source_works)',
      );
      final trackColumns = await upgraded.database.rawQuery(
        'PRAGMA table_info(tracks)',
      );
      expect(workColumns.map((row) => row['name']), contains('tags_json'));
      expect(workColumns.map((row) => row['name']), contains('duration_ms'));
      expect(
        workColumns.map((row) => row['name']),
        containsAll(['thumbnail_cover_url', 'thumbnail_bytes']),
      );
      expect(trackColumns.map((row) => row['name']), contains('mime_type'));
      expect(
        trackColumns.map((row) => row['name']),
        contains('file_size_bytes'),
      );
      final savedColumns = await upgraded.database.rawQuery(
        'PRAGMA table_info(saved_state)',
      );
      expect(savedColumns.map((row) => row['name']), contains('favorited_at'));
      expect(savedColumns.map((row) => row['name']), contains('updated_at'));
      expect(
        savedColumns.map((row) => row['name']),
        contains('listening_state'),
      );
      final work = await WorkRepository(database: upgraded).getWork('RJ001234');
      expect(work!.sourceWorks.single.title, 'Legacy work');
      expect(work.sourceWorks.single.tracks.single.title, 'Legacy track.mp3');
      expect(work.sourceWorks.single.tracks.single.mimeType, isNull);
      expect(work.sourceWorks.single.tracks.single.fileSizeBytes, isNull);
      expect(work.isFavorite, isTrue);
      expect(work.notes, 'Keep this note');
      expect(work.favoritedAt, DateTime.utc(2026, 1, 1));
      expect(work.listeningState, ListeningState.marked);
      expect(
        await upgraded.database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='saved_collections'",
        ),
        hasLength(1),
      );
      final indexes = await upgraded.database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index'",
      );
      expect(
        indexes.map((row) => row['name']),
        containsAll([
          'idx_saved_state_favorite_updated',
          'idx_saved_collection_works_rj',
        ]),
      );
    } finally {
      await upgraded?.close();
      await directory.delete(recursive: true);
    }
  });

  test('migrates legacy jp-asmr rows to the Eara source key', () async {
    final directory = await Directory.systemTemp.createTemp(
      'asmr-client-eara-key-db-',
    );
    final path = '${directory.path}${Platform.pathSeparator}catalog.sqlite';
    AppDatabase? upgraded;
    try {
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE works (
                rj TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE source_works (
                source_key TEXT NOT NULL,
                source_id TEXT NOT NULL,
                rj TEXT NOT NULL,
                title TEXT NOT NULL,
                cover_url TEXT,
                page_url TEXT,
                metadata_json TEXT,
                tags_json TEXT,
                duration_ms INTEGER,
                PRIMARY KEY (source_key, source_id)
              )
            ''');
            await db.execute('''
              CREATE TABLE tracks (
                source_key TEXT NOT NULL,
                source_id TEXT NOT NULL,
                track_key TEXT NOT NULL,
                PRIMARY KEY (source_key, source_id, track_key),
                FOREIGN KEY (source_key, source_id)
                  REFERENCES source_works(source_key, source_id)
              )
            ''');
            await db.execute('''
              CREATE TABLE playback_state (
                rj TEXT PRIMARY KEY,
                source_key TEXT NOT NULL,
                source_id TEXT NOT NULL,
                track_key TEXT NOT NULL,
                position_ms INTEGER NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE sync_runs (
                id INTEGER PRIMARY KEY,
                source_key TEXT NOT NULL,
                status TEXT NOT NULL,
                cursor TEXT,
                started_at TEXT NOT NULL,
                finished_at TEXT
              )
            ''');
            await db.execute(
              'CREATE TABLE saved_state (rj TEXT PRIMARY KEY, is_favorite INTEGER NOT NULL DEFAULT 1, notes TEXT)',
            );
            await db.execute(
              'CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            );
          },
        ),
      );
      await legacy.insert('source_works', {
        'source_key': 'jp-asmr',
        'source_id': 'work-1',
        'rj': 'RJ001234',
        'title': 'Eara work',
      });
      await legacy.insert('tracks', {
        'source_key': 'jp-asmr',
        'source_id': 'work-1',
        'track_key': 'track-1',
      });
      await legacy.insert('playback_state', {
        'rj': 'RJ001234',
        'source_key': 'jp-asmr',
        'source_id': 'work-1',
        'track_key': 'track-1',
        'position_ms': 1234,
        'updated_at': '2026-12-18T00:00:00.000Z',
      });
      await legacy.insert('sync_runs', {
        'id': 1,
        'source_key': 'jp-asmr',
        'status': 'complete',
        'started_at': '2026-12-18T00:00:00.000Z',
      });
      await legacy.insert('app_settings', {
        'key': 'defaultSource',
        'value': 'jp-asmr',
      });
      await legacy.close();

      upgraded = await AppDatabase.open(
        path: path,
        factory: databaseFactoryFfi,
      );

      for (final table in [
        'source_works',
        'tracks',
        'playback_state',
        'sync_runs',
      ]) {
        final rows = await upgraded.database.query(
          table,
          columns: ['source_key'],
        );
        expect(rows, hasLength(1), reason: table);
        expect(rows.single['source_key'], 'eara', reason: table);
      }
      final settings = await upgraded.database.query('app_settings');
      expect(settings.single['value'], 'eara');
      expect(
        await upgraded.database.rawQuery('PRAGMA foreign_key_check'),
        isEmpty,
      );
    } finally {
      await upgraded?.close();
      await directory.delete(recursive: true);
    }
  });
}
