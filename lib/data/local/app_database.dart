import 'dart:io';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/catalog_term.dart';
import '../../domain/track_node.dart';

class AppDatabase {
  AppDatabase._(this.database);

  final Database database;

  /// Opens the persistent app catalog, or a caller-supplied database file.
  static Future<AppDatabase> open({
    String? path,
    DatabaseFactory? factory,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final databasePath =
        path ??
        '${await dbFactory.getDatabasesPath()}'
            '${Platform.pathSeparator}asmr_client.db';
    return _openAt(databasePath, dbFactory);
  }

  /// Opens an isolated in-memory catalog for tests.
  static Future<AppDatabase> openInMemory({DatabaseFactory? factory}) =>
      _openAt(inMemoryDatabasePath, factory ?? databaseFactory);

  static Future<AppDatabase> _openAt(
    String path,
    DatabaseFactory factory,
  ) async {
    final database = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 16,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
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
              rj TEXT NOT NULL REFERENCES works(rj) ON DELETE CASCADE,
              title TEXT NOT NULL,
              cover_url TEXT,
              thumbnail_cover_url TEXT,
              thumbnail_cache_url TEXT,
              thumbnail_bytes BLOB,
              thumbnail_cached_at TEXT,
              page_url TEXT,
              metadata_json TEXT,
              tags_json TEXT,
              duration_ms INTEGER,
              PRIMARY KEY (source_key, source_id)
            )
          ''');
          await db.execute('''
            CREATE INDEX idx_source_works_thumbnail_cache
            ON source_works(thumbnail_cached_at)
            WHERE thumbnail_bytes IS NOT NULL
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
              mime_type TEXT,
              file_size_bytes INTEGER,
              sort_order INTEGER NOT NULL,
              extra_json TEXT,
              PRIMARY KEY (source_key, source_id, track_key),
              FOREIGN KEY (source_key, source_id)
                REFERENCES source_works(source_key, source_id) ON DELETE CASCADE
            )
          ''');
          await db.execute('''
            CREATE TABLE playback_state (
              rj TEXT PRIMARY KEY REFERENCES works(rj) ON DELETE CASCADE,
              source_key TEXT NOT NULL,
              source_id TEXT NOT NULL,
              track_key TEXT NOT NULL,
              position_ms INTEGER NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE saved_state (
              rj TEXT PRIMARY KEY REFERENCES works(rj) ON DELETE CASCADE,
              is_favorite INTEGER NOT NULL DEFAULT 1,
              notes TEXT,
              personal_rating REAL,
              personal_review TEXT,
              favorited_at TEXT,
              updated_at TEXT,
              listening_state TEXT NOT NULL DEFAULT 'marked'
            )
          ''');
          await db.execute('''
            CREATE TABLE saved_collections (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE saved_collection_works (
              collection_id INTEGER NOT NULL
                REFERENCES saved_collections(id) ON DELETE CASCADE,
              rj TEXT NOT NULL REFERENCES works(rj) ON DELETE CASCADE,
              added_at TEXT NOT NULL,
              PRIMARY KEY (collection_id, rj)
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_saved_state_favorite_updated ON saved_state(is_favorite, updated_at DESC)',
          );
          await db.execute(
            'CREATE INDEX idx_saved_collection_works_rj ON saved_collection_works(rj)',
          );
          await _createAccountPlaylistTables(db);
          await db.execute(
            'ALTER TABLE account_playlists ADD COLUMN works_cached_at TEXT',
          );
          await _createSourceFavoriteTables(db);
          await db.execute('''
            CREATE TABLE sync_runs (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              source_key TEXT NOT NULL,
              status TEXT NOT NULL,
              cursor TEXT,
              started_at TEXT NOT NULL,
              finished_at TEXT
            )
          ''');
          await db.execute(
            'CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          await _createCatalogTermTable(db);
          await _createCatalogTermIdentityTables(db);
          await _seedCanonicalAgeRatings(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute(
              'CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            );
          }
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN tags_json TEXT',
            );
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN duration_ms INTEGER',
            );
            await db.execute('ALTER TABLE tracks ADD COLUMN mime_type TEXT');
            await db.execute(
              'ALTER TABLE tracks ADD COLUMN file_size_bytes INTEGER',
            );
          }
          if (oldVersion < 4) {
            await db.execute('PRAGMA defer_foreign_keys = ON');
            final existingTables = (await db.rawQuery(
              "SELECT name FROM sqlite_master WHERE type = 'table'",
            )).map((row) => row['name']! as String).toSet();
            for (final table in const [
              'tracks',
              'source_works',
              'playback_state',
              'sync_runs',
            ]) {
              if (!existingTables.contains(table)) continue;
              await db.execute(
                "UPDATE $table SET source_key = 'eara' WHERE source_key = 'jp-asmr'",
              );
            }
            if (existingTables.contains('app_settings')) {
              await db.execute(
                "UPDATE app_settings SET value = 'eara' WHERE key = 'defaultSource' AND value = 'jp-asmr'",
              );
            }
          }
          if (oldVersion < 5) {
            await db.execute(
              'ALTER TABLE saved_state ADD COLUMN favorited_at TEXT',
            );
            await db.execute(
              'ALTER TABLE saved_state ADD COLUMN updated_at TEXT',
            );
            await db.execute(
              "ALTER TABLE saved_state ADD COLUMN listening_state TEXT NOT NULL DEFAULT 'marked'",
            );
            await db.execute('''
              UPDATE saved_state
              SET favorited_at = (
                SELECT created_at FROM works WHERE works.rj = saved_state.rj
              )
              WHERE is_favorite = 1 AND favorited_at IS NULL
            ''');
            await db.execute('''
              UPDATE saved_state
              SET updated_at = COALESCE(favorited_at, (
                SELECT created_at FROM works WHERE works.rj = saved_state.rj
              ))
              WHERE updated_at IS NULL
            ''');
          }
          if (oldVersion < 6) {
            await db.execute('''
              CREATE TABLE saved_collections (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE saved_collection_works (
                collection_id INTEGER NOT NULL
                  REFERENCES saved_collections(id) ON DELETE CASCADE,
                rj TEXT NOT NULL REFERENCES works(rj) ON DELETE CASCADE,
                added_at TEXT NOT NULL,
                PRIMARY KEY (collection_id, rj)
              )
            ''');
            await db.execute(
              'CREATE INDEX idx_saved_state_favorite_updated ON saved_state(is_favorite, updated_at DESC)',
            );
            await db.execute(
              'CREATE INDEX idx_saved_collection_works_rj ON saved_collection_works(rj)',
            );
          }
          if (oldVersion < 7) {
            await _createAccountPlaylistTables(db);
          }
          if (oldVersion < 8) {
            await _createSourceFavoriteTables(db);
            await db.execute('''
              INSERT OR IGNORE INTO source_favorites (source_key, rj, created_at)
              SELECT 'local', s.rj, COALESCE(s.favorited_at, w.created_at)
              FROM saved_state s
              INNER JOIN works w ON w.rj = s.rj
              WHERE s.is_favorite = 1
            ''');
          }
          if (oldVersion < 9) {
            await db.execute(
              'ALTER TABLE account_playlists ADD COLUMN works_cached_at TEXT',
            );
          }
          if (oldVersion < 10) {
            await db.execute(
              'ALTER TABLE saved_state ADD COLUMN personal_rating REAL',
            );
            await db.execute(
              'ALTER TABLE saved_state ADD COLUMN personal_review TEXT',
            );
          }
          if (oldVersion < 11) {
            await _createCatalogTermTable(db);
          }
          if (oldVersion < 12) {
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN thumbnail_cover_url TEXT',
            );
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN thumbnail_cache_url TEXT',
            );
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN thumbnail_bytes BLOB',
            );
            await db.execute(
              'ALTER TABLE source_works ADD COLUMN thumbnail_cached_at TEXT',
            );
            await db.execute('''
              CREATE INDEX idx_source_works_thumbnail_cache
              ON source_works(thumbnail_cached_at)
              WHERE thumbnail_bytes IS NOT NULL
            ''');
          }
          if (oldVersion < 13) {
            await db.execute('DROP INDEX IF EXISTS idx_catalog_terms_prefix');
            await db.execute('''
              CREATE INDEX IF NOT EXISTS idx_catalog_terms_suggest_order
              ON catalog_terms(source_key, term_type, display_value COLLATE NOCASE)
            ''');
            await _createCatalogTermIdentityTables(db);
          }
          if (oldVersion < 14) {
            await _seedCanonicalAgeRatings(db);
          }
          if (oldVersion < 15) {
            await _compactTrackMetadata(db);
          }
          if (oldVersion < 16) {
            await _createStorageIndexes(db);
          }
        },
      ),
    );
    await _createStorageIndexes(database);
    return AppDatabase._(database);
  }

  Future<void> close() => database.close();

  /// Removes unbounded historical sync records while keeping enough state to
  /// resume a failed import. Running rows are never removed.
  Future<int> pruneSyncRuns({int keepPerSource = 24}) async {
    if (keepPerSource < 1) {
      throw ArgumentError.value(keepPerSource, 'keepPerSource');
    }
    final sources = await database.rawQuery(
      'SELECT DISTINCT source_key FROM sync_runs',
    );
    var deleted = 0;
    for (final row in sources) {
      final sourceKey = row['source_key']! as String;
      final keepRows = await database.query(
        'sync_runs',
        columns: ['id'],
        where: 'source_key = ?',
        whereArgs: [sourceKey],
        orderBy: 'id DESC',
        limit: keepPerSource,
      );
      final keepIds = keepRows.map((value) => value['id']! as int).toList();
      final placeholders = List.filled(keepIds.length, '?').join(', ');
      final keepClause = keepIds.isEmpty
          ? ''
          : 'AND id NOT IN ($placeholders) ';
      final keepFailedRows = await database.query(
        'sync_runs',
        columns: ['id'],
        where: "source_key = ? AND status = 'failed'",
        whereArgs: [sourceKey],
        orderBy: 'id DESC',
        limit: 1,
      );
      final keepFailedId = keepFailedRows.isEmpty
          ? null
          : keepFailedRows.single['id']! as int;
      deleted += await database.rawDelete(
        'DELETE FROM sync_runs '
        'WHERE source_key = ? AND status <> ? '
        '$keepClause'
        '${keepFailedId == null ? '' : 'AND id <> ?'}',
        [sourceKey, 'running', ...keepIds, ?keepFailedId],
      );
    }
    return deleted;
  }

  Future<DatabaseStorageStats> storageStats() async {
    final pageCount = await _pragmaInt('page_count');
    final pageSize = await _pragmaInt('page_size');
    final freelistCount = await _pragmaInt('freelist_count');
    return DatabaseStorageStats(
      pageCount: pageCount,
      pageSize: pageSize,
      freelistCount: freelistCount,
    );
  }

  /// Compacts the SQLite file only when explicitly requested by the caller.
  ///
  /// VACUUM takes an exclusive lock and can be expensive on a large catalog,
  /// so it is intentionally not part of normal startup maintenance.
  Future<bool> compact({bool force = false}) async {
    final stats = await storageStats();
    final shouldCompact =
        force ||
        (stats.pageCount >= 4096 &&
            stats.freelistCount / stats.pageCount >= 0.25);
    if (!shouldCompact) return false;
    await database.execute('VACUUM');
    return true;
  }

  Future<int> _pragmaInt(String name) async {
    final rows = await database.rawQuery('PRAGMA $name');
    if (rows.isEmpty) return 0;
    final value = rows.single.values.first;
    return value is int ? value : int.tryParse('$value') ?? 0;
  }
}

class DatabaseStorageStats {
  const DatabaseStorageStats({
    required this.pageCount,
    required this.pageSize,
    required this.freelistCount,
  });

  final int pageCount;
  final int pageSize;
  final int freelistCount;

  int get allocatedBytes => pageCount * pageSize;
  int get reclaimableBytes => freelistCount * pageSize;
}

Future<void> _createStorageIndexes(DatabaseExecutor db) async {
  final tables = (await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table'",
  )).map((row) => row['name']! as String).toSet();
  if (tables.contains('source_works')) {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_source_works_rj '
      'ON source_works(rj, source_key, source_id)',
    );
  }
  if (tables.contains('sync_runs')) {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_runs_source_id '
      'ON sync_runs(source_key, id DESC)',
    );
  }
}

Future<void> _compactTrackMetadata(DatabaseExecutor db) async {
  final tables = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'tracks'",
  );
  if (tables.isEmpty) return;
  final columns = await db.rawQuery('PRAGMA table_info(tracks)');
  if (!columns.any((row) => row['name'] == 'extra_json')) return;
  final rows = await db.query(
    'tracks',
    columns: ['source_key', 'source_id', 'track_key', 'extra_json'],
    where: 'extra_json IS NOT NULL',
  );
  for (final row in rows) {
    final raw = row['extra_json'];
    if (raw is! String || raw.isEmpty) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) continue;
      final compacted = compactTrackExtraJson(decoded);
      if (compacted == raw || compacted == null) continue;
      await db.update(
        'tracks',
        {'extra_json': compacted},
        where: 'source_key = ? AND source_id = ? AND track_key = ?',
        whereArgs: [row['source_key'], row['source_id'], row['track_key']],
      );
    } on FormatException {
      // Keep malformed legacy metadata untouched.
    }
  }
}

Future<void> _createCatalogTermTable(DatabaseExecutor db) async {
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
    CREATE INDEX IF NOT EXISTS idx_catalog_terms_suggest_order
    ON catalog_terms(source_key, term_type, display_value COLLATE NOCASE)
  ''');
}

Future<void> _createCatalogTermIdentityTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS catalog_term_entities (
      source_key TEXT NOT NULL,
      term_type TEXT NOT NULL,
      source_term_id TEXT NOT NULL,
      first_seen_at TEXT NOT NULL,
      PRIMARY KEY (source_key, term_type, source_term_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS catalog_term_entity_names (
      source_key TEXT NOT NULL,
      term_type TEXT NOT NULL,
      source_term_id TEXT NOT NULL,
      locale TEXT NOT NULL,
      normalized_value TEXT NOT NULL,
      display_value TEXT NOT NULL,
      first_seen_at TEXT NOT NULL,
      PRIMARY KEY (
        source_key, term_type, source_term_id, locale, normalized_value
      ),
      FOREIGN KEY (source_key, term_type, source_term_id)
        REFERENCES catalog_term_entities(source_key, term_type, source_term_id)
        ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_catalog_term_entity_names_search
    ON catalog_term_entity_names(
      source_key, term_type, locale, normalized_value
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS catalog_term_mappings (
      source_key TEXT NOT NULL,
      term_type TEXT NOT NULL,
      source_term_id TEXT NOT NULL,
      target_source_key TEXT NOT NULL,
      target_term_type TEXT NOT NULL,
      target_source_term_id TEXT NOT NULL,
      mapping_kind TEXT NOT NULL DEFAULT 'equivalent',
      created_at TEXT NOT NULL,
      PRIMARY KEY (
        source_key, term_type, source_term_id,
        target_source_key, target_term_type, target_source_term_id
      ),
      FOREIGN KEY (source_key, term_type, source_term_id)
        REFERENCES catalog_term_entities(source_key, term_type, source_term_id)
        ON DELETE CASCADE,
      FOREIGN KEY (
        target_source_key, target_term_type, target_source_term_id
      )
        REFERENCES catalog_term_entities(source_key, term_type, source_term_id)
        ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_catalog_term_mappings_target
    ON catalog_term_mappings(
      target_source_key, target_term_type, target_source_term_id
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS catalog_term_sync_state (
      source_key TEXT NOT NULL,
      term_type TEXT NOT NULL,
      last_success_at TEXT NOT NULL,
      term_count INTEGER NOT NULL,
      PRIMARY KEY (source_key, term_type)
    )
  ''');
}

Future<void> _seedCanonicalAgeRatings(DatabaseExecutor db) async {
  final now = DateTime.now().toUtc().toIso8601String();
  for (final term in canonicalAgeRatingTerms) {
    await db.insert('catalog_term_entities', {
      'source_key': canonicalCatalogSourceKey,
      'term_type': ageRatingCatalogTermType,
      'source_term_id': term.key,
      'first_seen_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    for (final name in term.names) {
      await db.insert('catalog_term_entity_names', {
        'source_key': canonicalCatalogSourceKey,
        'term_type': ageRatingCatalogTermType,
        'source_term_id': term.key,
        'locale': name.locale,
        'normalized_value': name.normalizedValue,
        'display_value': name.value,
        'first_seen_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await db.insert('catalog_terms', {
        'source_key': canonicalCatalogSourceKey,
        'term_type': ageRatingCatalogTermType,
        'normalized_value': name.normalizedValue,
        'display_value': name.value,
        'first_seen_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }
}

Future<void> _createAccountPlaylistTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE account_playlists (
      source_key TEXT NOT NULL,
      playlist_id TEXT NOT NULL,
      name TEXT NOT NULL,
      metadata_json TEXT,
      cached_at TEXT NOT NULL,
      PRIMARY KEY (source_key, playlist_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE account_playlist_works (
      source_key TEXT NOT NULL,
      playlist_id TEXT NOT NULL,
      rj TEXT NOT NULL REFERENCES works(rj) ON DELETE CASCADE,
      added_at TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (source_key, playlist_id, rj),
      FOREIGN KEY (source_key, playlist_id)
        REFERENCES account_playlists(source_key, playlist_id) ON DELETE CASCADE
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_account_playlist_works_rj ON account_playlist_works(source_key, rj)',
  );
}

Future<void> _createSourceFavoriteTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE source_favorites (
      source_key TEXT NOT NULL,
      rj TEXT NOT NULL REFERENCES works(rj) ON DELETE CASCADE,
      created_at TEXT NOT NULL,
      PRIMARY KEY (source_key, rj)
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_source_favorites_rj ON source_favorites(rj, source_key)',
  );
}
