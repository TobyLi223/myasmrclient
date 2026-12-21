import 'dart:io';

import 'package:sqflite/sqflite.dart';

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
        version: 10,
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
              page_url TEXT,
              metadata_json TEXT,
              tags_json TEXT,
              duration_ms INTEGER,
              PRIMARY KEY (source_key, source_id),
              UNIQUE (source_key, source_id, rj)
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
        },
      ),
    );
    return AppDatabase._(database);
  }

  Future<void> close() => database.close();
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
