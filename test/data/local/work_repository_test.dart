import 'dart:io';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/playback_state.dart';
import 'package:asmr_client/domain/saved_work_options.dart';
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
      ]),
    );
  });

  test('persists source and track metadata for display', () async {
    await repository.upsertSourceWork(sourceWorkWithMetadata());

    final stored = (await repository.getWork('RJ00999999'))!.sourceWorks.single;
    expect(stored.tags, ['Whispers', 'Sleep']);
    expect(stored.duration, const Duration(minutes: 42));
    expect(stored.tracks.single.mimeType, 'audio/mpeg');
    expect(stored.tracks.single.fileSizeBytes, 987654);
  });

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
          sourceWork(sourceKey: 'asmr-one', sourceId: '101'),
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
