import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../domain/playback_state.dart';
import '../../domain/catalog_term.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/rj_number.dart';
import '../../domain/saved_collection.dart';
import '../../domain/saved_work_options.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../../domain/work.dart';
import '../../domain/work_card_metadata.dart';
import 'app_database.dart';

class WorkRepository {
  WorkRepository({required AppDatabase database})
    : _database = database.database;

  final Database _database;
  int _maxCachedCardCoverBytes = 16 * 1024 * 1024;
  Future<void> _cardWriteQueue = Future<void>.value();

  Future<T> _enqueueCardWrite<T>(Future<T> Function() operation) {
    final next = _cardWriteQueue.then((_) => operation());
    _cardWriteQueue = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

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

  Future<void> upsertSourceWork(
    SourceWork sourceWork, {
    bool replaceTracks = false,
    bool replaceMetadata = false,
    bool replaceTags = false,
    bool replaceDuration = false,
  }) async {
    await _enqueueCardWrite(() async {
      final now = DateTime.now().toUtc().toIso8601String();
      await _database.transaction((txn) async {
        final termBatch = txn.batch();
        await _upsertSourceWork(
          txn,
          sourceWork,
          now: now,
          termBatch: termBatch,
          replaceTracks: replaceTracks,
          replaceMetadata: replaceMetadata,
          replaceTags: replaceTags,
          replaceDuration: replaceDuration,
        );
        await termBatch.commit(noResult: true);
      });
    });
  }

  /// Persists a page of complete card objects in one transaction.
  ///
  /// A feed response is a cacheable catalog object even before its image has
  /// been decoded. Keeping the write batched avoids one SQLite transaction per
  /// visible card during fast scrolling.
  Future<void> upsertSourceWorks(Iterable<SourceWork> sourceWorks) async {
    final items = sourceWorks.toList(growable: false);
    if (items.isEmpty) return;
    await _enqueueCardWrite(() async {
      final now = DateTime.now().toUtc().toIso8601String();
      await _database.transaction((txn) async {
        final termBatch = txn.batch();
        for (final sourceWork in items) {
          await _upsertSourceWork(
            txn,
            sourceWork,
            now: now,
            termBatch: termBatch,
            replaceTracks: false,
          );
        }
        await termBatch.commit(noResult: true);
      });
    });
  }

  /// Persists and hydrates a page in one queued transaction so cover writes
  /// cannot get between the catalog write and its cache read.
  Future<Map<(String, String), SourceWork>> upsertAndGetCachedSourceWorks(
    Iterable<SourceWork> sourceWorks,
  ) async {
    final items = sourceWorks.toList(growable: false);
    if (items.isEmpty) return const {};
    return _enqueueCardWrite(() async {
      final now = DateTime.now().toUtc().toIso8601String();
      return _database.transaction((txn) async {
        final termBatch = txn.batch();
        for (final sourceWork in items) {
          await _upsertSourceWork(
            txn,
            sourceWork,
            now: now,
            termBatch: termBatch,
            replaceTracks: false,
          );
        }
        await termBatch.commit(noResult: true);
        return _readCachedSourceWorks(txn, items);
      });
    });
  }

  /// Stores only the card image bytes after the image cache has decoded it.
  ///
  /// The URL check makes an old widget callback harmless when a newer card or
  /// detail response has already replaced the source record.
  Future<bool> persistCardCoverBytes({
    required String sourceKey,
    required String sourceId,
    required String cardCoverUrl,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty || bytes.lengthInBytes > _maxCachedCardCoverBytes) {
      return false;
    }
    return _enqueueCardWrite(() async {
      final now = DateTime.now().toUtc().toIso8601String();
      return _database.transaction((txn) async {
        final rows = await txn.query(
          'source_works',
          columns: [
            'thumbnail_cover_url',
            'cover_url',
            'thumbnail_cache_url',
            'thumbnail_bytes',
          ],
          where: 'source_key = ? AND source_id = ?',
          whereArgs: [sourceKey, sourceId],
          limit: 1,
        );
        if (rows.isEmpty) return false;
        final row = rows.single;
        final currentCardUrl =
            row['thumbnail_cover_url'] as String? ??
            row['cover_url'] as String?;
        if (currentCardUrl != cardCoverUrl) return false;
        if (row['thumbnail_cache_url'] == cardCoverUrl &&
            _sameBytes(_thumbnailBytesFromRow(row), bytes)) {
          return true;
        }
        await txn.update(
          'source_works',
          {
            'thumbnail_cache_url': cardCoverUrl,
            'thumbnail_bytes': bytes,
            'thumbnail_cached_at': now,
          },
          where: 'source_key = ? AND source_id = ?',
          whereArgs: [sourceKey, sourceId],
        );
        await _trimCachedCardCovers(txn);
        return true;
      });
    });
  }

  /// Trims legacy or already-over-limit cover rows without requiring a new
  /// card write to happen first.
  Future<void> trimCachedCardCovers() =>
      _enqueueCardWrite(() => _database.transaction(_trimCachedCardCovers));

  Future<int> cachedCardCoverBytes() async {
    final rows = await _database.rawQuery('''
      SELECT COALESCE(SUM(LENGTH(thumbnail_bytes)), 0) AS total_bytes
      FROM source_works WHERE thumbnail_bytes IS NOT NULL
    ''');
    return rows.single['total_bytes']! as int;
  }

  Future<void> setCachedCardCoverLimit(int bytes) async {
    if (bytes <= 0) throw ArgumentError.value(bytes, 'bytes');
    _maxCachedCardCoverBytes = bytes;
    await trimCachedCardCovers();
  }

  Future<int> clearCachedCardCovers() => _enqueueCardWrite(() async {
    final count =
        Sqflite.firstIntValue(
          await _database.rawQuery(
            'SELECT COUNT(*) FROM source_works WHERE thumbnail_bytes IS NOT NULL',
          ),
        ) ??
        0;
    await _database.update('source_works', {
      'thumbnail_cache_url': null,
      'thumbnail_bytes': null,
      'thumbnail_cached_at': null,
    }, where: 'thumbnail_bytes IS NOT NULL');
    return count;
  });

  Future<void> _upsertSourceWork(
    Transaction txn,
    SourceWork sourceWork, {
    required String now,
    required Batch termBatch,
    required bool replaceTracks,
    bool replaceMetadata = false,
    bool replaceTags = false,
    bool replaceDuration = false,
  }) async {
    final rj = normalizeRj(sourceWork.rj);
    final prior = await txn.query(
      'source_works',
      columns: [
        'rj',
        'title',
        'cover_url',
        'thumbnail_cover_url',
        'thumbnail_cache_url',
        'thumbnail_cached_at',
        'page_url',
        'metadata_json',
        'tags_json',
        'duration_ms',
      ],
      where: 'source_key = ? AND source_id = ?',
      whereArgs: [sourceWork.sourceKey, sourceWork.sourceId],
      limit: 1,
    );
    if (prior.isNotEmpty && prior.single['rj'] != rj) {
      throw StateError(
        'A source identifier cannot be reassigned to another RJ',
      );
    }
    final previous = prior.isEmpty ? null : prior.single;
    final previousCoverUrl = previous?['cover_url'] as String?;
    final previousThumbnailCoverUrl =
        previous?['thumbnail_cover_url'] as String?;
    final storedCoverUrl = sourceWork.coverUrl ?? previousCoverUrl;
    final storedThumbnailCoverUrl =
        sourceWork.thumbnailCoverUrl ??
        (sourceWork.coverUrl != null && sourceWork.coverUrl != previousCoverUrl
            ? null
            : previousThumbnailCoverUrl);
    final storedCardUrl = storedThumbnailCoverUrl ?? storedCoverUrl;
    final previousCacheUrl = previous?['thumbnail_cache_url'] as String?;
    final suppliedBytes = sourceWork.thumbnailBytes;
    final acceptedSuppliedBytes =
        suppliedBytes != null &&
            suppliedBytes.isNotEmpty &&
            suppliedBytes.lengthInBytes <= _maxCachedCardCoverBytes
        ? suppliedBytes
        : null;
    final keepPreviousThumbnail =
        acceptedSuppliedBytes == null &&
        previousCacheUrl != null &&
        previousCacheUrl == storedCardUrl;
    final thumbnailCacheUrl = acceptedSuppliedBytes != null
        ? storedCardUrl
        : keepPreviousThumbnail
        ? previousCacheUrl
        : null;
    final thumbnailCachedAt = acceptedSuppliedBytes != null
        ? now
        : keepPreviousThumbnail
        ? (previous?['thumbnail_cached_at'] as String?)
        : null;
    final previousTitle = previous?['title'] as String?;
    final previousTagsJson = previous?['tags_json'] as String?;
    final previousDuration = previous?['duration_ms'] as int?;
    final previousMetadataJson = previous?['metadata_json'] as String?;
    final storedMetadataJson = replaceMetadata
        ? sourceWork.metadataJson
        : _mergeMetadataJson(previousMetadataJson, sourceWork.metadataJson);
    final sourceValues = {
      'source_key': sourceWork.sourceKey,
      'source_id': sourceWork.sourceId,
      'rj': rj,
      'title': sourceWork.title.trim().isEmpty
          ? (previousTitle ?? sourceWork.title)
          : sourceWork.title,
      'cover_url': storedCoverUrl,
      'thumbnail_cover_url': storedThumbnailCoverUrl,
      'thumbnail_cache_url': thumbnailCacheUrl,
      'thumbnail_bytes': acceptedSuppliedBytes,
      'thumbnail_cached_at': thumbnailCachedAt,
      'page_url': sourceWork.pageUrl ?? previous?['page_url'],
      'metadata_json': storedMetadataJson,
      'tags_json': replaceTags
          ? jsonEncode(sourceWork.tags)
          : sourceWork.tags.isEmpty
          ? (previousTagsJson ?? jsonEncode(sourceWork.tags))
          : jsonEncode(sourceWork.tags),
      'duration_ms': replaceDuration
          ? sourceWork.duration?.inMilliseconds
          : sourceWork.duration?.inMilliseconds ?? previousDuration,
    };
    if (prior.isEmpty) {
      await txn.insert('works', {
        'rj': rj,
        'title': sourceWork.title,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.insert('source_works', sourceValues);
    } else {
      final updateValues = Map<String, Object?>.of(sourceValues);
      if (keepPreviousThumbnail) updateValues.remove('thumbnail_bytes');
      await txn.update(
        'source_works',
        updateValues,
        where: 'source_key = ? AND source_id = ?',
        whereArgs: [sourceWork.sourceKey, sourceWork.sourceId],
      );
      await txn.update(
        'works',
        {'title': sourceValues['title'], 'updated_at': now},
        where: sourceWork.sourceKey == japaneseAsmrSourceKey
            ? 'rj = ? AND NOT EXISTS (SELECT 1 FROM source_works AS other '
                  'WHERE other.rj = works.rj AND other.source_key <> ?)'
            : 'rj = ?',
        whereArgs: [
          rj,
          if (sourceWork.sourceKey == japaneseAsmrSourceKey)
            japaneseAsmrSourceKey,
        ],
      );
    }
    if (acceptedSuppliedBytes != null) {
      await _trimCachedCardCovers(txn);
    }
    if (replaceTracks || sourceWork.tracks.isNotEmpty) {
      await _replaceSourceTracks(
        txn,
        sourceWork.sourceKey,
        sourceWork.sourceId,
        sourceWork.tracks,
      );
    }
    if (sourceWork.sourceKey == 'asmr-one') {
      final storedWork = SourceWork(
        sourceKey: sourceWork.sourceKey,
        sourceId: sourceWork.sourceId,
        rj: rj,
        title: sourceValues['title']! as String,
        coverUrl: storedCoverUrl,
        thumbnailCoverUrl: storedThumbnailCoverUrl,
        metadataJson: sourceValues['metadata_json'] as String?,
        tags: sourceWork.tags.isEmpty
            ? _tagsFromJson(previousTagsJson)
            : sourceWork.tags,
        duration:
            sourceWork.duration ??
            (previousDuration == null
                ? null
                : Duration(milliseconds: previousDuration)),
      );
      final metadata = WorkCardMetadata.fromSourceWork(storedWork);
      _cacheCatalogTerms(
        termBatch,
        sourceKey: sourceWork.sourceKey,
        kind: CatalogTermKind.tag,
        values: storedWork.tags,
        now: now,
      );
      _cacheCatalogTerms(
        termBatch,
        sourceKey: sourceWork.sourceKey,
        kind: CatalogTermKind.circle,
        values: metadata.circleNames,
        now: now,
      );
      _cacheCatalogTerms(
        termBatch,
        sourceKey: sourceWork.sourceKey,
        kind: CatalogTermKind.voiceActor,
        values: metadata.voiceActors,
        now: now,
      );
    }
  }

  String? _mergeMetadataJson(String? previousJson, String? incomingJson) {
    if (incomingJson == null) return previousJson;
    if (previousJson == null) return incomingJson;
    try {
      final previous = jsonDecode(previousJson);
      final incoming = jsonDecode(incomingJson);
      if (previous is Map<String, dynamic> &&
          incoming is Map<String, dynamic>) {
        Object? merge(Object? oldValue, Object? newValue) {
          if (oldValue is Map<String, dynamic> &&
              newValue is Map<String, dynamic>) {
            final merged = Map<String, dynamic>.of(oldValue);
            for (final entry in newValue.entries) {
              merged[entry.key] = merged.containsKey(entry.key)
                  ? merge(merged[entry.key], entry.value)
                  : entry.value;
            }
            return merged;
          }
          return newValue;
        }

        return jsonEncode(merge(previous, incoming));
      }
    } on FormatException {
      return incomingJson;
    }
    return incomingJson;
  }

  Future<Map<(String, String), SourceWork>> getCachedSourceWorks(
    Iterable<SourceWork> requestedWorks,
  ) => _readCachedSourceWorks(_database, requestedWorks);

  Future<Map<(String, String), SourceWork>> _readCachedSourceWorks(
    DatabaseExecutor executor,
    Iterable<SourceWork> requestedWorks,
  ) async {
    final idsBySource = <String, Set<String>>{};
    for (final work in requestedWorks) {
      idsBySource
          .putIfAbsent(work.sourceKey, () => <String>{})
          .add(work.sourceId);
    }
    final result = <(String, String), SourceWork>{};
    for (final entry in idsBySource.entries) {
      final ids = entry.value.toList(growable: false);
      for (var start = 0; start < ids.length; start += 500) {
        final chunk = ids.skip(start).take(500).toList(growable: false);
        final placeholders = List.filled(chunk.length, '?').join(',');
        final rows = await executor.query(
          'source_works',
          where: 'source_key = ? AND source_id IN ($placeholders)',
          whereArgs: [entry.key, ...chunk],
        );
        for (final row in rows) {
          final sourceWork = _cachedSourceWorkFromRow(row);
          result[(sourceWork.sourceKey, sourceWork.sourceId)] = sourceWork;
        }
      }
    }
    return result;
  }

  Future<void> _trimCachedCardCovers(
    DatabaseExecutor txn, [
    int? maxBytes,
  ]) async {
    final limit = maxBytes ?? _maxCachedCardCoverBytes;
    final totals = await txn.rawQuery('''
      SELECT COALESCE(SUM(LENGTH(thumbnail_bytes)), 0) AS total_bytes
      FROM source_works
      WHERE thumbnail_bytes IS NOT NULL
      ''');
    var totalBytes = totals.single['total_bytes']! as int;
    if (totalBytes <= limit) return;

    final targetBytes = (limit * 0.9).floor();
    final oldest = await txn.query(
      'source_works',
      columns: [
        'source_key',
        'source_id',
        'LENGTH(thumbnail_bytes) AS cached_bytes',
      ],
      where: 'thumbnail_bytes IS NOT NULL',
      orderBy: 'thumbnail_cached_at ASC, source_key, source_id',
    );
    final expired = <Map<String, Object?>>[];
    for (final row in oldest) {
      if (totalBytes <= targetBytes) break;
      final size = row['cached_bytes'] as int? ?? 0;
      if (size == 0) continue;
      expired.add(row);
      totalBytes -= size;
    }
    if (expired.isEmpty) return;
    final batch = txn.batch();
    for (final row in expired) {
      batch.update(
        'source_works',
        {
          'thumbnail_cache_url': null,
          'thumbnail_bytes': null,
          'thumbnail_cached_at': null,
        },
        where: 'source_key = ? AND source_id = ?',
        whereArgs: [row['source_key'], row['source_id']],
      );
    }
    await batch.commit(noResult: true);
  }

  SourceWork _cachedSourceWorkFromRow(Map<String, Object?> row) => SourceWork(
    sourceKey: row['source_key']! as String,
    sourceId: row['source_id']! as String,
    rj: row['rj']! as String,
    title: row['title']! as String,
    coverUrl: row['cover_url'] as String?,
    thumbnailCoverUrl: row['thumbnail_cover_url'] as String?,
    thumbnailBytes: _thumbnailBytesFromRow(row),
    pageUrl: row['page_url'] as String?,
    metadataJson: row['metadata_json'] as String?,
    tags: _tagsFromJson(row['tags_json'] as String?),
    duration: row['duration_ms'] == null
        ? null
        : Duration(milliseconds: row['duration_ms']! as int),
  );

  Uint8List? _thumbnailBytesFromRow(Map<String, Object?> row) {
    final rawBytes = row['thumbnail_bytes'];
    final bytes = rawBytes is Uint8List
        ? rawBytes
        : rawBytes is List<int>
        ? Uint8List.fromList(rawBytes)
        : null;
    if (bytes == null) return null;
    final cachedUrl = row['thumbnail_cache_url'] as String?;
    final currentCoverUrl =
        row['thumbnail_cover_url'] as String? ?? row['cover_url'] as String?;
    if (cachedUrl == null || cachedUrl != currentCoverUrl) return null;
    return bytes;
  }

  bool _sameBytes(Uint8List? cached, Uint8List next) {
    if (cached == null || cached.lengthInBytes != next.lengthInBytes) {
      return false;
    }
    for (var index = 0; index < cached.length; index++) {
      if (cached[index] != next[index]) return false;
    }
    return true;
  }

  void _cacheCatalogTerms(
    Batch batch, {
    required String sourceKey,
    required CatalogTermKind kind,
    required Iterable<String> values,
    required String now,
  }) {
    for (final value in values) {
      final displayValue = value.trim();
      if (displayValue.isEmpty) continue;
      batch.insert('catalog_terms', {
        'source_key': sourceKey,
        'term_type': kind.storageKey,
        'normalized_value': displayValue.toLowerCase(),
        'display_value': displayValue,
        'first_seen_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<bool> catalogTermsNeedRefresh({
    required String sourceKey,
    Duration maxAge = const Duration(days: 7),
  }) async {
    final rows = await _database.query(
      'catalog_term_sync_state',
      columns: ['term_type', 'last_success_at'],
      where: 'source_key = ?',
      whereArgs: [sourceKey],
    );
    final refreshedAt = <String, DateTime>{};
    for (final row in rows) {
      final timestamp = row['last_success_at'] as String?;
      if (timestamp == null) continue;
      final parsed = DateTime.tryParse(timestamp);
      if (parsed != null) refreshedAt[row['term_type']! as String] = parsed;
    }
    final cutoff = DateTime.now().toUtc().subtract(maxAge);
    return CatalogTermKind.values.any((kind) {
      final lastSuccess = refreshedAt[kind.storageKey];
      return lastSuccess == null || lastSuccess.isBefore(cutoff);
    });
  }

  /// Atomically records a complete source catalog after all three remote lists
  /// have been fetched successfully. Search names remain in [catalog_terms];
  /// source IDs and locale variants are kept separately for future mappings.
  Future<void> upsertCatalogTermCatalog({
    required String sourceKey,
    required Map<CatalogTermKind, List<CatalogTermRecord>> termsByKind,
    DateTime? syncedAt,
  }) async {
    for (final kind in CatalogTermKind.values) {
      if (!termsByKind.containsKey(kind)) {
        throw ArgumentError.value(
          termsByKind.keys,
          'termsByKind',
          'A complete catalog must include ${kind.storageKey}',
        );
      }
    }
    final now = (syncedAt ?? DateTime.now().toUtc()).toUtc().toIso8601String();
    await _database.transaction((txn) async {
      var batch = txn.batch();
      var queuedStatements = 0;

      Future<void> flushBatch() async {
        if (queuedStatements == 0) return;
        await batch.commit(noResult: true);
        batch = txn.batch();
        queuedStatements = 0;
      }

      for (final kind in CatalogTermKind.values) {
        final terms = termsByKind[kind]!;
        for (final term in terms) {
          if (term.sourceKey != sourceKey || term.kind != kind) continue;
          final sourceTermId = term.sourceTermId.trim();
          if (sourceTermId.isEmpty) continue;
          batch.insert('catalog_term_entities', {
            'source_key': sourceKey,
            'term_type': kind.storageKey,
            'source_term_id': sourceTermId,
            'first_seen_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          queuedStatements++;
          for (final name in term.names) {
            final displayValue = name.value.trim();
            final normalizedValue = name.normalizedValue;
            if (displayValue.isEmpty || normalizedValue.isEmpty) continue;
            batch.insert('catalog_term_entity_names', {
              'source_key': sourceKey,
              'term_type': kind.storageKey,
              'source_term_id': sourceTermId,
              'locale': name.locale,
              'normalized_value': normalizedValue,
              'display_value': displayValue,
              'first_seen_at': now,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
            batch.insert('catalog_terms', {
              'source_key': sourceKey,
              'term_type': kind.storageKey,
              'normalized_value': normalizedValue,
              'display_value': displayValue,
              'first_seen_at': now,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
            queuedStatements += 2;
          }
          if (queuedStatements >= 1200) await flushBatch();
        }
        await flushBatch();
        await txn.insert('catalog_term_sync_state', {
          'source_key': sourceKey,
          'term_type': kind.storageKey,
          'last_success_at': now,
          'term_count': terms.length,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> linkCatalogTermEntities({
    required String sourceKey,
    required CatalogTermKind kind,
    required String sourceTermId,
    required String targetSourceKey,
    required CatalogTermKind targetKind,
    required String targetSourceTermId,
    String mappingKind = 'equivalent',
  }) async {
    await _database.insert('catalog_term_mappings', {
      'source_key': sourceKey,
      'term_type': kind.storageKey,
      'source_term_id': sourceTermId,
      'target_source_key': targetSourceKey,
      'target_term_type': targetKind.storageKey,
      'target_source_term_id': targetSourceTermId,
      'mapping_kind': mappingKind,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<String>> suggestCatalogTerms({
    required String sourceKey,
    required CatalogTermKind kind,
    required String query,
    int limit = 20,
  }) async {
    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) return const [];
    final escapedQuery = normalizedQuery
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final rows = await _database.query(
      'catalog_terms',
      columns: ['display_value'],
      where: "source_key = ? AND term_type = ? AND normalized_value LIKE ? ESCAPE '\\'",
      whereArgs: [sourceKey, kind.storageKey, '%$escapedQuery%'],
      orderBy: 'display_value COLLATE NOCASE',
      limit: limit.clamp(1, 100),
    );
    return rows.map((row) => row['display_value']! as String).toList();
  }

  Future<List<CanonicalAgeRatingTerm>> suggestCanonicalAgeRatings({
    required String query,
    int limit = 3,
  }) async {
    var normalizedQuery = query.trim().toLowerCase();
    final ageExpression = RegExp(r'^\$-?age:([a-z0-9]+)\$$')
        .firstMatch(normalizedQuery);
    normalizedQuery = ageExpression?.group(1) ?? normalizedQuery;
    if (normalizedQuery.isEmpty) return const [];
    final escapedQuery = normalizedQuery
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final rows = await _database.rawQuery(
      '''
      SELECT DISTINCT entity.source_term_id
      FROM catalog_term_entities AS entity
      WHERE entity.source_key = ?
        AND entity.term_type = ?
        AND (
          entity.source_term_id LIKE ? ESCAPE '\\'
          OR EXISTS (
            SELECT 1
            FROM catalog_term_entity_names AS localized
            WHERE localized.source_key = entity.source_key
              AND localized.term_type = entity.term_type
              AND localized.source_term_id = entity.source_term_id
              AND localized.normalized_value LIKE ? ESCAPE '\\'
          )
        )
      ORDER BY entity.source_term_id
      LIMIT ?
      ''',
      [
        canonicalCatalogSourceKey,
        ageRatingCatalogTermType,
        '%$escapedQuery%',
        '%$escapedQuery%',
        limit.clamp(1, canonicalAgeRatingTerms.length),
      ],
    );
    final keys = rows.map((row) => row['source_term_id'] as String).toSet();
    return canonicalAgeRatingTerms
        .where((term) => keys.contains(term.key))
        .toList(growable: false);
  }

  Future<List<TrackNode>> getSourceTracks(
    String sourceKey,
    String sourceId,
  ) async {
    final rows = await _database.query(
      'tracks',
      where: 'source_key = ? AND source_id = ?',
      whereArgs: [sourceKey, sourceId],
      orderBy: 'sort_order, track_key',
    );
    return rows.map(_trackFromRow).toList(growable: false);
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
    if (tracks.isEmpty) return;
    final batch = txn.batch();
    for (final track in tracks) {
      batch.insert('tracks', {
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
    await batch.commit(noResult: true);
  }

  Future<List<Work>> listLibrary() async {
    final rows = await _database.query('works', orderBy: 'updated_at DESC, rj');
    return _getWorksByRjs(rows.map((row) => row['rj']! as String));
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
    final works = await _getWorksByRjs(rows.map((row) => row['rj']! as String));
    final sortable = [
      for (final work in works)
        (work: work, value: _savedSortValue(work, sort)),
    ];
    sortable.sort((a, b) {
      final aValue = a.value;
      final bValue = b.value;
      if (aValue == null || bValue == null) {
        if (aValue == null && bValue == null) {
          return a.work.rj.compareTo(b.work.rj);
        }
        return aValue == null ? 1 : -1;
      }
      final comparison = _compareSavedSortValues(aValue, bValue);
      final ordered = direction == SavedSortDirection.ascending
          ? comparison
          : -comparison;
      return ordered == 0 ? a.work.rj.compareTo(b.work.rj) : ordered;
    });
    return sortable.map((entry) => entry.work).toList(growable: false);
  }

  Future<List<Work>> listPersonalReviews() async {
    final rows = await _database.query(
      'saved_state',
      columns: ['rj'],
      where: 'personal_rating IS NOT NULL OR TRIM(COALESCE(personal_review, \'\')) <> \'\'',
      orderBy: 'updated_at DESC, rj',
    );
    return _getWorksByRjs(rows.map((row) => row['rj']! as String));
  }

  Future<List<Work>> _getWorksByRjs(Iterable<String> rjInputs) async {
    final rjs = rjInputs.map(normalizeRj).toSet().toList(growable: false);
    if (rjs.isEmpty) return const [];
    final workRows = <Map<String, Object?>>[];
    final savedByRj = <String, Map<String, Object?>>{};
    final favoritesByRj = <String, Set<String>>{};
    final sourcesByRj = <String, List<Map<String, Object?>>>{};
    final tracksBySource = <(String, String), List<TrackNode>>{};

    for (var offset = 0; offset < rjs.length; offset += 400) {
      final chunk = rjs.skip(offset).take(400).toList(growable: false);
      final placeholders = List.filled(chunk.length, '?').join(',');
      workRows.addAll(
        await _database.rawQuery(
          'SELECT * FROM works WHERE rj IN ($placeholders)',
          chunk,
        ),
      );
      for (final row in await _database.rawQuery(
        'SELECT * FROM saved_state WHERE rj IN ($placeholders)',
        chunk,
      )) {
        savedByRj[row['rj']! as String] = row;
      }
      for (final row in await _database.rawQuery(
        'SELECT source_key, rj FROM source_favorites '
        'WHERE rj IN ($placeholders) ORDER BY source_key',
        chunk,
      )) {
        favoritesByRj
            .putIfAbsent(row['rj']! as String, () => <String>{})
            .add(row['source_key']! as String);
      }
      final sourceRows = await _database.rawQuery(
        'SELECT * FROM source_works WHERE rj IN ($placeholders) '
        'ORDER BY source_key, source_id',
        chunk,
      );
      for (final row in sourceRows) {
        sourcesByRj.putIfAbsent(row['rj']! as String, () => []).add(row);
      }
      for (final row in await _database.rawQuery('''
        SELECT t.*, sw.rj
        FROM tracks t
        INNER JOIN source_works sw
          ON sw.source_key = t.source_key AND sw.source_id = t.source_id
        WHERE sw.rj IN ($placeholders)
        ORDER BY t.sort_order, t.track_key
        ''', chunk)) {
        tracksBySource
            .putIfAbsent((
              row['source_key']! as String,
              row['source_id']! as String,
            ), () => [])
            .add(_trackFromRow(row));
      }
    }

    final workByRj = {for (final row in workRows) row['rj']! as String: row};
    final worksByRj = <String, Work>{};
    for (final rj in rjs) {
      final workRow = workByRj[rj];
      if (workRow == null) continue;
      final saved = savedByRj[rj];
      final favorites = favoritesByRj[rj] ?? const <String>{};
      final sources = [
        for (final source in sourcesByRj[rj] ?? const [])
          SourceWork(
            sourceKey: source['source_key']! as String,
            sourceId: source['source_id']! as String,
            rj: rj,
            title: source['title']! as String,
            coverUrl: source['cover_url'] as String?,
            thumbnailCoverUrl: source['thumbnail_cover_url'] as String?,
            thumbnailBytes: _thumbnailBytesFromRow(source),
            pageUrl: source['page_url'] as String?,
            metadataJson: source['metadata_json'] as String?,
            tags: _tagsFromJson(source['tags_json'] as String?),
            duration: source['duration_ms'] == null
                ? null
                : Duration(milliseconds: source['duration_ms']! as int),
            tracks:
                tracksBySource[(
                  source['source_key']! as String,
                  source['source_id']! as String,
                )] ??
                const [],
          ),
      ];
      worksByRj[rj] = Work(
        rj: rj,
        title: workRow['title']! as String,
        sourceWorks: sources,
        isFavorite: saved?['is_favorite'] == 1,
        isCloudFavorite: favorites.contains('asmr-one'),
        localFavoriteSources: favorites,
        notes: saved?['notes'] as String?,
        personalRating: (saved?['personal_rating'] as num?)?.toDouble(),
        personalReview: saved?['personal_review'] as String?,
        favoritedAt: _dateTimeFromRow(saved?['favorited_at']),
        savedUpdatedAt: _dateTimeFromRow(saved?['updated_at']),
        listeningState: ListeningState.fromKey(
          saved?['listening_state'] as String?,
        ),
      );
    }
    return worksByRj.values.toList(growable: false);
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
          thumbnailCoverUrl: source['thumbnail_cover_url'] as String?,
          thumbnailBytes: _thumbnailBytesFromRow(source),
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

  /// Loads the saved state and source summaries without expanding track trees.
  ///
  /// Detail routes can use this to restore favorite and cross-source state
  /// while their remote track list is loading.
  Future<Work?> getWorkSummary(String rjInput) async {
    final rj = normalizeRj(rjInput);
    final workRows = await _database.query(
      'works',
      where: 'rj = ?',
      whereArgs: [rj],
    );
    if (workRows.isEmpty) return null;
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
    return Work(
      rj: rj,
      title: workRow['title']! as String,
      sourceWorks: sourceRows.map(_cachedSourceWorkFromRow).toList(),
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
