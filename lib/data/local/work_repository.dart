import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/playback_state.dart';
import '../../domain/rj_number.dart';
import '../../domain/saved_collection.dart';
import '../../domain/saved_work_options.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../../domain/work.dart';
import 'app_database.dart';

class WorkRepository {
  WorkRepository({required AppDatabase database})
    : _database = database.database;

  final Database _database;

  Future<void> cacheAccountPlaylists(
    String sourceKey,
    List<Map<String, Object?>> playlists,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      final ids = <String>[];
      for (final playlist in playlists) {
        final id = playlist['playlist_id']! as String;
        ids.add(id);
        final values = {
          'source_key': sourceKey,
          'playlist_id': id,
          'name': playlist['name']! as String,
          'metadata_json': playlist['metadata_json'] as String?,
          'cached_at': now,
        };
        await txn.insert(
          'account_playlists',
          values,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await txn.update(
          'account_playlists',
          values
            ..remove('source_key')
            ..remove('playlist_id'),
          where: 'source_key = ? AND playlist_id = ?',
          whereArgs: [sourceKey, id],
        );
      }
      if (ids.isEmpty) {
        await txn.delete(
          'account_playlists',
          where: 'source_key = ?',
          whereArgs: [sourceKey],
        );
        return;
      }
      final placeholders = List.filled(ids.length, '?').join(',');
      await txn.rawDelete(
        'DELETE FROM account_playlists WHERE source_key = ? AND playlist_id NOT IN ($placeholders)',
        [sourceKey, ...ids],
      );
    });
  }

  Future<List<Map<String, Object?>>> listAccountPlaylists(String sourceKey) =>
      _database.query(
        'account_playlists',
        where: 'source_key = ?',
        whereArgs: [sourceKey],
        orderBy: "CASE name WHEN '__SYS_PLAYLIST_LIKED' THEN 0 WHEN '__SYS_PLAYLIST_MARKED' THEN 1 ELSE 2 END, name COLLATE NOCASE",
      );

  Future<void> cacheAccountPlaylist({
    required String sourceKey,
    required String playlistId,
    required String name,
    String? metadataJson,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.insert('account_playlists', {
      'source_key': sourceKey,
      'playlist_id': playlistId,
      'name': name,
      'metadata_json': metadataJson,
      'cached_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await _database.update(
      'account_playlists',
      {'name': name, 'metadata_json': metadataJson, 'cached_at': now},
      where: 'source_key = ? AND playlist_id = ?',
      whereArgs: [sourceKey, playlistId],
    );
  }

  Future<void> replaceAccountPlaylistWorks(
    String sourceKey,
    String playlistId,
    Iterable<String> rjNumbers,
  ) async {
    final rjs = rjNumbers.map(normalizeRj).toList();
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      await txn.delete(
        'account_playlist_works',
        where: 'source_key = ? AND playlist_id = ?',
        whereArgs: [sourceKey, playlistId],
      );
      for (var index = 0; index < rjs.length; index++) {
        await txn.insert('account_playlist_works', {
          'source_key': sourceKey,
          'playlist_id': playlistId,
          'rj': rjs[index],
          'added_at': now,
          'sort_order': index,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await txn.update(
        'account_playlists',
        {'works_cached_at': now},
        where: 'source_key = ? AND playlist_id = ?',
        whereArgs: [sourceKey, playlistId],
      );
    });
  }

  Future<bool> accountPlaylistWorksAreCached(
    String sourceKey,
    String playlistId,
  ) async {
    final rows = await _database.query(
      'account_playlists',
      columns: ['works_cached_at'],
      where: 'source_key = ? AND playlist_id = ?',
      whereArgs: [sourceKey, playlistId],
      limit: 1,
    );
    return rows.isNotEmpty && rows.single['works_cached_at'] != null;
  }

  Future<void> setAccountPlaylistMembership({
    required String sourceKey,
    required String playlistId,
    required String rjInput,
    required bool isMember,
  }) async {
    final rj = normalizeRj(rjInput);
    if (!isMember) {
      await _database.delete(
        'account_playlist_works',
        where: 'source_key = ? AND playlist_id = ? AND rj = ?',
        whereArgs: [sourceKey, playlistId, rj],
      );
      return;
    }
    final works = await _database.query(
      'works',
      columns: ['rj'],
      where: 'rj = ?',
      whereArgs: [rj],
    );
    if (works.isEmpty) {
      throw StateError(
        'Cannot cache a cloud playlist work outside the catalog',
      );
    }
    final playlistRows = await _database.rawQuery(
      '''
      SELECT COALESCE(MAX(sort_order), -1) + 1 AS next_order
      FROM account_playlist_works
      WHERE source_key = ? AND playlist_id = ?
      ''',
      [sourceKey, playlistId],
    );
    await _database.insert('account_playlist_works', {
      'source_key': sourceKey,
      'playlist_id': playlistId,
      'rj': rj,
      'added_at': DateTime.now().toUtc().toIso8601String(),
      'sort_order': playlistRows.single['next_order']! as int,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Work>> listAccountPlaylistWorks(
    String sourceKey,
    String playlistId,
  ) async {
    final rows = await _database.query(
      'account_playlist_works',
      columns: ['rj'],
      where: 'source_key = ? AND playlist_id = ?',
      whereArgs: [sourceKey, playlistId],
      orderBy: 'sort_order, added_at DESC, rj',
    );
    final works = <Work>[];
    for (final row in rows) {
      final work = await getWork(row['rj']! as String);
      if (work != null) works.add(work);
    }
    return works;
  }

  Future<Set<String>> listAccountPlaylistRjs(
    String sourceKey,
    String playlistId,
  ) async {
    final rows = await _database.query(
      'account_playlist_works',
      columns: ['rj'],
      where: 'source_key = ? AND playlist_id = ?',
      whereArgs: [sourceKey, playlistId],
      orderBy: 'sort_order, added_at DESC, rj',
    );
    return rows.map((row) => row['rj']! as String).toSet();
  }

  Future<Set<String>> listSourceFavoriteRjs(String sourceKey) async {
    final rows = await _database.query(
      'source_favorites',
      columns: ['rj'],
      where: 'source_key = ?',
      whereArgs: [sourceKey],
      orderBy: 'rj',
    );
    return rows.map((row) => row['rj']! as String).toSet();
  }

  Future<List<Work>> listSourceFavorites(String sourceKey) async {
    final rjs = await listSourceFavoriteRjs(sourceKey);
    final works = <Work>[];
    for (final rj in rjs) {
      final work = await getWork(rj);
      if (work != null) works.add(work);
    }
    return works;
  }

  Future<List<Work>> listSavedFromOtherSources() async {
    final rows = await _database.rawQuery('''
      SELECT DISTINCT sf.rj
      FROM source_favorites sf
      WHERE sf.source_key NOT LIKE 'asmr-one%'
      ORDER BY sf.rj
    ''');
    final works = <Work>[];
    for (final row in rows) {
      final work = await getWork(row['rj']! as String);
      if (work != null) works.add(work);
    }
    return works;
  }

  Future<void> upsertSourceWork(SourceWork sourceWork) async {
    final rj = normalizeRj(sourceWork.rj);
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      final prior = await txn.query(
        'source_works',
        columns: ['rj'],
        where: 'source_key = ? AND source_id = ?',
        whereArgs: [sourceWork.sourceKey, sourceWork.sourceId],
      );
      if (prior.isNotEmpty && prior.single['rj'] != rj) {
        throw StateError(
          'A source identifier cannot be reassigned to another RJ',
        );
      }
      await txn.insert('works', {
        'rj': rj,
        'title': sourceWork.title,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      final sourceValues = {
        'source_key': sourceWork.sourceKey,
        'source_id': sourceWork.sourceId,
        'rj': rj,
        'title': sourceWork.title,
        'cover_url': sourceWork.coverUrl,
        'page_url': sourceWork.pageUrl,
        'metadata_json': sourceWork.metadataJson,
        'tags_json': jsonEncode(sourceWork.tags),
        'duration_ms': sourceWork.duration?.inMilliseconds,
      };
      if (prior.isEmpty) {
        await txn.insert('source_works', sourceValues);
      } else {
        await txn.update(
          'source_works',
          sourceValues,
          where: 'source_key = ? AND source_id = ?',
          whereArgs: [sourceWork.sourceKey, sourceWork.sourceId],
        );
      }
      if (sourceWork.tracks.isNotEmpty) {
        await _replaceSourceTracks(
          txn,
          sourceWork.sourceKey,
          sourceWork.sourceId,
          sourceWork.tracks,
        );
      }
    });
  }

  Future<void> replaceSourceTracks(
    String sourceKey,
    String sourceId,
    List<TrackNode> tracks,
  ) => _database.transaction(
    (txn) => _replaceSourceTracks(txn, sourceKey, sourceId, tracks),
  );

  Future<void> _replaceSourceTracks(
    Transaction txn,
    String sourceKey,
    String sourceId,
    List<TrackNode> tracks,
  ) async {
    await txn.delete(
      'tracks',
      where: 'source_key = ? AND source_id = ?',
      whereArgs: [sourceKey, sourceId],
    );
    for (final track in tracks) {
      await txn.insert('tracks', {
        'source_key': sourceKey,
        'source_id': sourceId,
        'track_key': track.trackKey,
        'parent_key': track.parentKey,
        'title': track.title,
        'type': track.type,
        'duration_ms': track.duration?.inMilliseconds,
        'stream_url': track.streamUrl,
        'download_url': track.downloadUrl,
        'mime_type': track.mimeType,
        'file_size_bytes': track.fileSizeBytes,
        'sort_order': track.sortOrder,
        'extra_json': track.extraJson,
      });
    }
  }

  Future<List<Work>> listLibrary() async {
    final rows = await _database.query('works', orderBy: 'updated_at DESC, rj');
    return Future.wait(
      rows.map((row) => getWork(row['rj']! as String).then((work) => work!)),
    );
  }

  Future<List<Work>> listSaved({
    SavedSortOption sort = SavedSortOption.updatedAt,
    SavedSortDirection direction = SavedSortDirection.descending,
    ListeningState? listeningState,
    int? collectionId,
    String? sourceKey,
  }) async {
    final conditions = ['s.is_favorite = 1'];
    final args = <Object?>[];
    if (listeningState != null) {
      conditions.add('s.listening_state = ?');
      args.add(listeningState.key);
    }
    if (collectionId != null) {
      conditions.add('m.collection_id = ?');
      args.add(collectionId);
    }
    if (sourceKey != null) {
      conditions.add('''
        EXISTS (
          SELECT 1 FROM source_favorites sf
          WHERE sf.rj = s.rj AND sf.source_key = ?
        )
      ''');
      args.add(sourceKey);
    }
    final rows = await _database.rawQuery('''
      SELECT s.rj
      FROM saved_state s
      ${collectionId == null ? '' : 'INNER JOIN saved_collection_works m ON m.rj = s.rj'}
      WHERE ${conditions.join(' AND ')}
      ''', args);
    final works = await Future.wait(
      rows.map((row) => getWork(row['rj']! as String).then((work) => work!)),
    );
    works.sort((a, b) {
      final aValue = _savedSortValue(a, sort);
      final bValue = _savedSortValue(b, sort);
      if (aValue == null || bValue == null) {
        if (aValue == null && bValue == null) return a.rj.compareTo(b.rj);
        return aValue == null ? 1 : -1;
      }
      final comparison = _compareSavedSortValues(aValue, bValue);
      final ordered = direction == SavedSortDirection.ascending
          ? comparison
          : -comparison;
      return ordered == 0 ? a.rj.compareTo(b.rj) : ordered;
    });
    return works;
  }

  Future<List<Work>> listPersonalReviews() async {
    final rows = await _database.query(
      'saved_state',
      columns: ['rj'],
      where: 'personal_rating IS NOT NULL OR TRIM(COALESCE(personal_review, \'\')) <> \'\'',
      orderBy: 'updated_at DESC, rj',
    );
    final reviewed = <Work>[];
    for (final row in rows) {
      final work = await getWork(row['rj']! as String);
      if (work != null) reviewed.add(work);
    }
    return reviewed;
  }

  Future<Map<String, int>> countFavoritesBySource() async {
    final rows = await _database.rawQuery('''
      SELECT sf.source_key, COUNT(*) AS work_count
      FROM source_favorites sf
      INNER JOIN saved_state s ON s.rj = sf.rj AND s.is_favorite = 1
      GROUP BY sf.source_key
      ORDER BY sf.source_key COLLATE NOCASE
    ''');
    return {
      for (final row in rows)
        row['source_key']! as String: row['work_count']! as int,
    };
  }

  Future<List<SavedCollection>> listSavedCollections() async {
    final rows = await _database.rawQuery('''
      SELECT c.id, c.name, COUNT(s.rj) AS work_count
      FROM saved_collections c
      LEFT JOIN saved_collection_works m ON m.collection_id = c.id
      LEFT JOIN saved_state s ON s.rj = m.rj AND s.is_favorite = 1
      GROUP BY c.id, c.name
      ORDER BY c.name COLLATE NOCASE, c.id
    ''');
    return rows
        .map(
          (row) => SavedCollection(
            id: row['id']! as int,
            name: row['name']! as String,
            workCount: row['work_count']! as int,
          ),
        )
        .toList();
  }

  Future<int> countSavedWorks() async {
    final rows = await _database.rawQuery(
      'SELECT COUNT(*) AS work_count FROM saved_state WHERE is_favorite = 1',
    );
    return rows.single['work_count']! as int;
  }

  Future<int> createSavedCollection(String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '分类名称不能为空');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    return _database.insert('saved_collections', {
      'name': normalizedName,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> renameSavedCollection(int id, String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '分类名称不能为空');
    }
    final updated = await _database.update(
      'saved_collections',
      {
        'name': normalizedName,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) throw StateError('收藏分类不存在');
  }

  Future<void> deleteSavedCollection(int id) async {
    await _database.delete(
      'saved_collections',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setSavedCollectionMembership(
    int collectionId,
    String rjInput,
    bool isMember,
  ) async {
    final rj = normalizeRj(rjInput);
    final collectionRows = await _database.query(
      'saved_collections',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [collectionId],
    );
    if (collectionRows.isEmpty) throw StateError('收藏分类不存在');
    if (isMember) {
      final savedRows = await _database.query(
        'saved_state',
        columns: ['rj'],
        where: 'rj = ? AND is_favorite = 1',
        whereArgs: [rj],
      );
      if (savedRows.isEmpty) {
        throw StateError('只能把已收藏作品加入分类');
      }
      await _database.insert('saved_collection_works', {
        'collection_id': collectionId,
        'rj': rj,
        'added_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await _database.delete(
        'saved_collection_works',
        where: 'collection_id = ? AND rj = ?',
        whereArgs: [collectionId, rj],
      );
    }
  }

  Future<Map<String, Set<int>>> listSavedCollectionIds(
    Iterable<String> rjNumbers,
  ) async {
    final rjs = rjNumbers.map(normalizeRj).toList();
    if (rjs.isEmpty) return const {};
    final placeholders = List.filled(rjs.length, '?').join(',');
    final rows = await _database.rawQuery('''
      SELECT m.rj, m.collection_id
      FROM saved_collection_works m
      INNER JOIN saved_state s ON s.rj = m.rj AND s.is_favorite = 1
      WHERE m.rj IN ($placeholders)
      ''', rjs);
    final result = <String, Set<int>>{};
    for (final row in rows) {
      result
          .putIfAbsent(row['rj']! as String, () => <int>{})
          .add(row['collection_id']! as int);
    }
    return result;
  }

  Future<Work?> getWork(String rjInput) async {
    final rj = normalizeRj(rjInput);
    final workRows = await _database.query(
      'works',
      where: 'rj = ?',
      whereArgs: [rj],
    );
    if (workRows.isEmpty) {
      return null;
    }
    final workRow = workRows.single;
    final savedRows = await _database.query(
      'saved_state',
      where: 'rj = ?',
      whereArgs: [rj],
    );
    final cloudFavoriteRows = await _database.query(
      'source_favorites',
      columns: ['rj'],
      where: "source_key = 'asmr-one' AND rj = ?",
      whereArgs: [rj],
      limit: 1,
    );
    final localFavoriteRows = await _database.query(
      'source_favorites',
      columns: ['source_key'],
      where: 'rj = ?',
      whereArgs: [rj],
      orderBy: 'source_key',
    );
    final sourceRows = await _database.query(
      'source_works',
      where: 'rj = ?',
      whereArgs: [rj],
      orderBy: 'source_key, source_id',
    );
    final sourceWorks = <SourceWork>[];
    for (final source in sourceRows) {
      final tracks = await _database.query(
        'tracks',
        where: 'source_key = ? AND source_id = ?',
        whereArgs: [source['source_key'], source['source_id']],
        orderBy: 'sort_order, track_key',
      );
      sourceWorks.add(
        SourceWork(
          sourceKey: source['source_key']! as String,
          sourceId: source['source_id']! as String,
          rj: rj,
          title: source['title']! as String,
          coverUrl: source['cover_url'] as String?,
          pageUrl: source['page_url'] as String?,
          metadataJson: source['metadata_json'] as String?,
          tags: _tagsFromJson(source['tags_json'] as String?),
          duration: source['duration_ms'] == null
              ? null
              : Duration(milliseconds: source['duration_ms']! as int),
          tracks: tracks.map(_trackFromRow).toList(),
        ),
      );
    }
    return Work(
      rj: rj,
      title: workRow['title']! as String,
      sourceWorks: sourceWorks,
      isFavorite: savedRows.isNotEmpty && savedRows.single['is_favorite'] == 1,
      isCloudFavorite: cloudFavoriteRows.isNotEmpty,
      localFavoriteSources: localFavoriteRows
          .map((row) => row['source_key']! as String)
          .toSet(),
      notes: savedRows.isEmpty ? null : savedRows.single['notes'] as String?,
      personalRating: savedRows.isEmpty
          ? null
          : (savedRows.single['personal_rating'] as num?)?.toDouble(),
      personalReview: savedRows.isEmpty
          ? null
          : savedRows.single['personal_review'] as String?,
      favoritedAt: savedRows.isEmpty
          ? null
          : _dateTimeFromRow(savedRows.single['favorited_at']),
      savedUpdatedAt: savedRows.isEmpty
          ? null
          : _dateTimeFromRow(savedRows.single['updated_at']),
      listeningState: ListeningState.fromKey(
        savedRows.isEmpty
            ? null
            : savedRows.single['listening_state'] as String?,
      ),
    );
  }

  DateTime? _dateTimeFromRow(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  Object? _savedSortValue(Work work, SavedSortOption sort) {
    if (sort == SavedSortOption.updatedAt) {
      return work.savedUpdatedAt?.millisecondsSinceEpoch ??
          work.favoritedAt?.millisecondsSinceEpoch;
    }
    final keys = switch (sort) {
      SavedSortOption.userRating => const ['userRating', 'user_rating'],
      SavedSortOption.release => const [
        'release',
        'releaseDate',
        'release_date',
        'publishedAt',
        'published_at',
      ],
      SavedSortOption.reviewCount => const [
        'review_count',
        'reviewCount',
        'rating_count',
        'ratingCount',
      ],
      SavedSortOption.downloadCount => const [
        'dl_count',
        'download_count',
        'downloadCount',
        'sales',
      ],
      SavedSortOption.nsfw => const ['nsfw', 'age_rating', 'ageRating'],
      SavedSortOption.updatedAt => const <String>[],
    };
    final sources = [...work.sourceWorks]
      ..sort((a, b) {
        final aIsAsmrOne = a.sourceKey == 'asmr-one';
        final bIsAsmrOne = b.sourceKey == 'asmr-one';
        if (aIsAsmrOne != bIsAsmrOne) return aIsAsmrOne ? -1 : 1;
        return a.sourceKey.compareTo(b.sourceKey);
      });
    for (final source in sources) {
      final json = source.metadataJson;
      if (json == null || json.isEmpty) continue;
      try {
        final decoded = jsonDecode(json);
        if (decoded is! Map<String, dynamic>) continue;
        for (final key in keys) {
          final value = decoded[key];
          if (value == null) continue;
          if (sort == SavedSortOption.release) {
            return DateTime.tryParse('$value')?.millisecondsSinceEpoch ??
                _numericValue(value) ??
                '$value'.toLowerCase();
          }
          if (sort == SavedSortOption.nsfw) return _ageSortValue(value);
          return _numericValue(value) ?? '$value'.toLowerCase();
        }
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  num? _numericValue(Object? value) {
    if (value is num) return value;
    return value == null ? null : num.tryParse('$value'.replaceAll(',', ''));
  }

  Object? _ageSortValue(Object value) {
    if (value is bool) return value ? 1 : 0;
    final numeric = _numericValue(value);
    if (numeric != null) return numeric;
    final normalized = '$value'.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
    if (normalized.contains('all') || normalized.contains('全年')) return 0;
    if (normalized.contains('adult') ||
        normalized.contains('nsfw') ||
        normalized.contains('成人') ||
        normalized.contains('r18')) {
      return 1;
    }
    return normalized;
  }

  int _compareSavedSortValues(Object? a, Object? b) {
    if (a == null) return b == null ? 0 : 1;
    if (b == null) return -1;
    if (a is num && b is num) return a.compareTo(b);
    return '$a'.compareTo('$b');
  }

  TrackNode _trackFromRow(Map<String, Object?> row) => TrackNode(
    trackKey: row['track_key']! as String,
    parentKey: row['parent_key'] as String?,
    title: row['title']! as String,
    type: row['type']! as String,
    duration: row['duration_ms'] == null
        ? null
        : Duration(milliseconds: row['duration_ms']! as int),
    streamUrl: row['stream_url'] as String?,
    downloadUrl: row['download_url'] as String?,
    mimeType: row['mime_type'] as String?,
    fileSizeBytes: row['file_size_bytes'] as int?,
    sortOrder: row['sort_order']! as int,
    extraJson: row['extra_json'] as String?,
  );

  List<String> _tagsFromJson(String? value) {
    if (value == null) return const [];
    try {
      final decoded = jsonDecode(value);
      return decoded is List ? decoded.whereType<String>().toList() : const [];
    } on FormatException {
      return const [];
    }
  }

  Future<void> setFavorite(
    String rjInput,
    bool isFavorite, {
    String sourceKey = 'local',
  }) async {
    final rj = normalizeRj(rjInput);
    await _database.transaction((txn) async {
      final works = await txn.query('works', where: 'rj = ?', whereArgs: [rj]);
      if (works.isEmpty) {
        throw StateError('Cannot save a work that is not in the catalog');
      }
      if (isFavorite) {
        final now = DateTime.now().toUtc().toIso8601String();
        await txn.insert('source_favorites', {
          'source_key': sourceKey,
          'rj': rj,
          'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        await txn.delete(
          'source_favorites',
          where: 'source_key = ? AND rj = ?',
          whereArgs: [sourceKey, rj],
        );
      }
      await _refreshFavoriteAggregate(txn, [
        rj,
      ], DateTime.now().toUtc().toIso8601String());
    });
  }

  /// Reconciles one source's local favorites to its authoritative remote set.
  Future<void> replaceSourceFavorites(
    String sourceKey,
    Iterable<String> rjNumbers,
  ) async {
    final rjs = rjNumbers.map(normalizeRj).toSet();
    final affected = <String>{...rjs};
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      final oldRows = await txn.query(
        'source_favorites',
        columns: ['rj'],
        where: 'source_key = ?',
        whereArgs: [sourceKey],
      );
      affected.addAll(oldRows.map((row) => row['rj']! as String));
      await txn.delete(
        'source_favorites',
        where: 'source_key = ?',
        whereArgs: [sourceKey],
      );
      for (final rj in rjs) {
        final catalogRows = await txn.query(
          'works',
          columns: ['rj'],
          where: 'rj = ?',
          whereArgs: [rj],
        );
        if (catalogRows.isEmpty) continue;
        await txn.insert('source_favorites', {
          'source_key': sourceKey,
          'rj': rj,
          'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await _refreshFavoriteAggregate(txn, affected, now);
    });
  }

  /// Adds a downloaded remote playlist as a distinct local source collection.
  Future<void> addSourceFavorites(
    String sourceKey,
    Iterable<String> rjNumbers,
  ) async {
    final rjs = rjNumbers.map(normalizeRj).toSet();
    if (rjs.isEmpty) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      final affected = <String>{};
      for (final rj in rjs) {
        final catalogRows = await txn.query(
          'works',
          columns: ['rj'],
          where: 'rj = ?',
          whereArgs: [rj],
        );
        if (catalogRows.isEmpty) continue;
        affected.add(rj);
        await txn.insert('source_favorites', {
          'source_key': sourceKey,
          'rj': rj,
          'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await _refreshFavoriteAggregate(txn, affected, now);
    });
  }

  Future<void> _refreshFavoriteAggregate(
    Transaction txn,
    Iterable<String> rjs,
    String updatedAt,
  ) async {
    for (final rj in rjs) {
      final sources = await txn.query(
        'source_favorites',
        columns: ['source_key'],
        where: 'rj = ?',
        whereArgs: [rj],
        limit: 1,
      );
      if (sources.isEmpty) {
        await txn.update(
          'saved_state',
          {'is_favorite': 0, 'updated_at': updatedAt},
          where: 'rj = ?',
          whereArgs: [rj],
        );
      } else {
        await txn.rawInsert(
          '''
          INSERT INTO saved_state (
            rj, is_favorite, favorited_at, updated_at, listening_state
          ) VALUES (?, 1, ?, ?, ?)
          ON CONFLICT(rj) DO UPDATE SET
            is_favorite = 1,
            favorited_at = CASE
              WHEN saved_state.is_favorite = 1
                THEN COALESCE(saved_state.favorited_at, excluded.favorited_at)
              ELSE excluded.favorited_at
            END,
            updated_at = excluded.updated_at,
            listening_state = CASE
              WHEN saved_state.is_favorite = 1
                THEN saved_state.listening_state
              ELSE excluded.listening_state
            END
          ''',
          [rj, updatedAt, updatedAt, ListeningState.marked.key],
        );
      }
    }
  }

  Future<void> setListeningState(String rjInput, ListeningState state) async {
    final rj = normalizeRj(rjInput);
    final updated = await _database.update(
      'saved_state',
      {
        'listening_state': state.key,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'rj = ? AND is_favorite = 1',
      whereArgs: [rj],
    );
    if (updated == 0) {
      throw StateError('Cannot change the listening state of a non-favorite');
    }
  }

  Future<void> setPersonalReview(
    String rjInput, {
    double? rating,
    String? reviewText,
  }) async {
    if (rating != null && (rating < 0 || rating > 5)) {
      throw RangeError.range(rating, 0, 5, 'rating');
    }
    final rj = normalizeRj(rjInput);
    final now = DateTime.now().toUtc().toIso8601String();
    await _database.transaction((txn) async {
      final works = await txn.query(
        'works',
        columns: ['rj'],
        where: 'rj = ?',
        whereArgs: [rj],
      );
      if (works.isEmpty) {
        throw StateError('Cannot review a work that is not in the catalog');
      }
      await txn.rawInsert(
        '''
        INSERT INTO saved_state (
          rj, is_favorite, personal_rating, personal_review,
          favorited_at, updated_at, listening_state
        ) VALUES (?, 0, ?, ?, NULL, ?, ?)
        ON CONFLICT(rj) DO UPDATE SET
          personal_rating = excluded.personal_rating,
          personal_review = excluded.personal_review,
          updated_at = excluded.updated_at
        ''',
        [rj, rating, reviewText?.trim(), now, ListeningState.marked.key],
      );
    });
  }

  Future<void> savePlaybackState(PlaybackState state) async {
    final rj = normalizeRj(state.rj);
    await _database.insert('playback_state', {
      'rj': rj,
      'source_key': state.sourceKey,
      'source_id': state.sourceId,
      'track_key': state.trackKey,
      'position_ms': state.position.inMilliseconds,
      'updated_at': state.updatedAt.toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<PlaybackState?> getPlaybackState(String rjInput) async {
    final rows = await _database.query(
      'playback_state',
      where: 'rj = ?',
      whereArgs: [normalizeRj(rjInput)],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return PlaybackState(
      rj: row['rj']! as String,
      sourceKey: row['source_key']! as String,
      sourceId: row['source_id']! as String,
      trackKey: row['track_key']! as String,
      position: Duration(milliseconds: row['position_ms']! as int),
      updatedAt: DateTime.parse(row['updated_at']! as String),
    );
  }
}
