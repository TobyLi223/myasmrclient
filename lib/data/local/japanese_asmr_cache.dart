import 'dart:convert';
import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../../domain/catalog_term.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/japanese_asmr_tags.dart';
import 'app_database.dart';

class JapaneseAsmrCached<T> {
  const JapaneseAsmrCached({required this.value, required this.storedAt});

  final T value;
  final DateTime storedAt;
}

class JapaneseAsmrTagObservation {
  const JapaneseAsmrTagObservation({
    required this.observedSlug,
    required this.firstPostId,
    this.observedLabel,
    this.hasPositionEvidence = false,
    this.hasConflict = false,
    this.conflictPostId,
    this.conflictingSlug,
  });

  final String observedSlug;
  final String firstPostId;
  final String? observedLabel;
  final bool hasPositionEvidence;
  final bool hasConflict;
  final String? conflictPostId;
  final String? conflictingSlug;

  String? get resolvedSlug =>
      hasConflict || !hasPositionEvidence ? null : observedSlug;
}

class JapaneseAsmrTagObservationResult {
  const JapaneseAsmrTagObservationResult({
    this.written = 0,
    this.conflicts = 0,
    this.unresolved = 0,
  });

  final int written;
  final int conflicts;
  final int unresolved;
}

/// Bounded, disposable metadata in the shared application database.
///
/// The table is opened only for this source and kept out of the startup
/// settings query. Cached snapshots never overwrite the merged work library.
class JapaneseAsmrCache {
  JapaneseAsmrCache({required AppDatabase database}) : _db = database.database;

  final Database _db;
  static const _table = 'japanese_asmr_cache_v1';
  static const _page = 'page';
  static const _detail = 'detail';
  static const _directory = 'directory';
  static const _observation = 'observation';
  int _pagesLimit = 24;
  int _detailsLimit = 48;
  int _observationLimit = 2048;
  int _pageBytesLimit = 4 * 1024 * 1024;
  int _detailBytesLimit = 6 * 1024 * 1024;
  int _directoryBytesLimit = 1024 * 1024;
  int _observationBytesLimit = 512 * 1024;
  static const _lookupBatchSize = 200;
  static final _postId = RegExp(r'^[0-9]{1,20}$');
  static final _year = RegExp(r'^(?:19|20)[0-9]{2}$');
  static final _nonClassCharacter = RegExp(r'[^a-z0-9_-]');

  late final Future<void> _ready = _db.execute('''
    CREATE TABLE IF NOT EXISTS $_table (
      kind TEXT NOT NULL,
      cache_key TEXT NOT NULL,
      payload TEXT NOT NULL,
      stored_at INTEGER NOT NULL,
      PRIMARY KEY (kind, cache_key)
    )
  ''');
  late final Future<void> _indexReady = _ready.then(
    (_) => _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_japanese_asmr_cache_kind_stored '
      'ON $_table(kind, stored_at DESC)',
    ),
  );

  Future<JapaneseAsmrCached<JapaneseAsmrPage>?> readPage(Uri uri) => _read(
    _page,
    _pageKey(uri),
    (json) => JapaneseAsmrPage.fromJson(json as Map<String, dynamic>),
  );

  Future<void> writePage(Uri uri, JapaneseAsmrPage page) async {
    final key = _pageKey(uri);
    if (key.length > 2048 || (page.items.isEmpty && page.nextPage != null)) {
      return;
    }
    await _write(
      _page,
      key,
      page.toJson(),
      _pagesLimit,
      256 * 1024,
      maxBytes: _pageBytesLimit,
    );
  }

  Future<JapaneseAsmrCached<JapaneseAsmrEntry>?> readDetail(String postId) =>
      _read(
        _detail,
        postId,
        (json) => JapaneseAsmrEntry.fromJson(json as Map<String, dynamic>),
      );

  Future<void> writeDetail(JapaneseAsmrEntry entry) async {
    if (!_postId.hasMatch(entry.postId) || entry.title.trim().isEmpty) return;
    await _write(
      _detail,
      entry.postId,
      entry.toJson(),
      _detailsLimit,
      128 * 1024,
      maxBytes: _detailBytesLimit,
    );
  }

  Future<JapaneseAsmrCached<List<JapaneseAsmrTag>>?> readTagDirectory() =>
      _read(
        _directory,
        '',
        (json) => List<JapaneseAsmrTag>.unmodifiable(
          (json as List<dynamic>).map(
            (tag) => JapaneseAsmrTag.fromJson(tag as Map<String, dynamic>),
          ),
        ),
      );

  Future<void> writeTagDirectory(List<JapaneseAsmrTag> tags) async {
    if (tags.isEmpty ||
        tags.any(
          (tag) => tag.slug.trim().isEmpty || tag.label.trim().isEmpty,
        )) {
      return;
    }
    await _write(
      _directory,
      '',
      tags.map((tag) => tag.toJson()).toList(growable: false),
      1,
      1024 * 1024,
      maxBytes: _directoryBytesLimit,
    );
  }

  /// Repairs existing rows after an app update or a long offline session.
  Future<int> prune() async {
    await _indexReady;
    var removed = 0;
    removed += await _prune(_db, _page, _pagesLimit, maxBytes: _pageBytesLimit);
    removed += await _prune(
      _db,
      _detail,
      _detailsLimit,
      maxBytes: _detailBytesLimit,
    );
    removed += await _prune(_db, _directory, 1, maxBytes: _directoryBytesLimit);
    removed += await _prune(
      _db,
      _observation,
      _observationLimit,
      maxBytes: _observationBytesLimit,
    );
    return removed;
  }

  Future<void> setLimits({
    required int pageEntries,
    required int detailEntries,
    required int pageBytes,
    required int detailBytes,
    required int directoryBytes,
    required int observationEntries,
    required int observationBytes,
  }) async {
    if ([
      pageEntries,
      detailEntries,
      pageBytes,
      detailBytes,
      directoryBytes,
      observationEntries,
      observationBytes,
    ].any((value) => value <= 0)) {
      throw ArgumentError('Japanese ASMR cache limits must be positive');
    }
    _pagesLimit = pageEntries;
    _detailsLimit = detailEntries;
    _pageBytesLimit = pageBytes;
    _detailBytesLimit = detailBytes;
    _directoryBytesLimit = directoryBytes;
    _observationLimit = observationEntries;
    _observationBytesLimit = observationBytes;
    await prune();
  }

  Future<int> clear({bool includeObservations = false}) async {
    await _indexReady;
    final kinds = includeObservations
        ? const [_page, _detail, _directory, _observation]
        : const [_page, _detail, _directory];
    final placeholders = List.filled(kinds.length, '?').join(', ');
    return _db.rawDelete(
      'DELETE FROM $_table WHERE kind IN ($placeholders)',
      kinds,
    );
  }

  Future<JapaneseAsmrCacheStats> storageStats() async {
    await _ready;
    final rows = await _db.rawQuery('''
      SELECT kind, COUNT(*) AS entries,
             COALESCE(SUM(LENGTH(CAST(payload AS BLOB))), 0) AS bytes
      FROM $_table GROUP BY kind
    ''');
    final entries = <String, int>{};
    final bytes = <String, int>{};
    for (final row in rows) {
      final kind = row['kind']! as String;
      entries[kind] = row['entries']! as int;
      bytes[kind] = row['bytes']! as int;
    }
    return JapaneseAsmrCacheStats(entries: entries, bytes: bytes);
  }

  /// Builds exact Japanese → Chinese pairs from ASMR.ONE's localized catalog.
  ///
  /// Matches are only accepted when the Japanese spelling denotes one entity
  /// and there is a single display name in the first available Chinese locale.
  Future<Map<String, String>> loadChineseTagNames(
    Iterable<String> labels,
  ) async {
    final names = labels
        .map(japaneseAsmrTagJapaneseName)
        .whereType<String>()
        .map(japaneseAsmrTagNameKey)
        .toSet()
        .toList(growable: false);
    final result = <String, String>{};
    for (var start = 0; start < names.length; start += _lookupBatchSize) {
      final batch = names.sublist(
        start,
        math.min(start + _lookupBatchSize, names.length),
      );
      final rows = await _db.rawQuery(
        '''
        SELECT ja.normalized_value AS name, ja.source_term_id AS term_id,
               zh.locale AS locale, zh.display_value AS translation
        FROM catalog_term_entity_names AS ja
        LEFT JOIN catalog_term_entity_names AS zh
          ON zh.source_key = ja.source_key
          AND zh.term_type = ja.term_type
          AND zh.source_term_id = ja.source_term_id
          AND zh.locale IN ('zh-Hans', 'zh-Hant')
        WHERE ja.source_key = 'asmr-one'
          AND ja.term_type = ?
          AND ja.locale = 'ja'
          AND ja.normalized_value IN (${List.filled(batch.length, '?').join(', ')})
        ''',
        [CatalogTermKind.tag.storageKey, ...batch],
      );

      final matches = <String, _TranslationMatch>{};
      for (final row in rows) {
        final name = row['name']! as String;
        final match = matches.putIfAbsent(name, _TranslationMatch.new);
        match.ids.add(row['term_id']! as String);
        final locale = row['locale'] as String?;
        final value = row['translation'] as String?;
        if (locale != null && value != null && value.isNotEmpty) {
          (match.names[locale] ??= <String>{}).add(value);
        }
      }
      for (final entry in matches.entries) {
        final match = entry.value;
        if (match.ids.length != 1 || match.ids.single.startsWith('name:')) {
          continue;
        }
        final values = match.names['zh-Hans'] ?? match.names['zh-Hant'];
        if (values?.length == 1) result[entry.key] = values!.single;
      }
    }
    return result;
  }

  /// Resolves exact English tag names to unique ASMR.ONE Japanese names.
  ///
  /// Ambiguous and name-only catalog records are intentionally ignored.
  Future<Map<String, String>> loadJapaneseTagNames(Iterable<String> labels) =>
      _loadJapaneseNames(CatalogTermKind.tag, labels);

  /// Resolves exact English voice actor names to unique ASMR.ONE Japanese
  /// names. Ambiguous and name-only catalog records are intentionally ignored.
  Future<Map<String, String>> loadJapaneseVoiceActorNames(
    Iterable<String> labels,
  ) => _loadJapaneseNames(CatalogTermKind.voiceActor, labels);

  Future<Map<String, String>> _loadJapaneseNames(
    CatalogTermKind kind,
    Iterable<String> labels,
  ) async {
    final names = labels
        .map(
          (label) => label.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase(),
        )
        .where((label) => label.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (names.isEmpty) return const {};
    final matches = <String, _JapaneseNameMatch>{};
    for (var start = 0; start < names.length; start += _lookupBatchSize) {
      final batch = names.sublist(
        start,
        math.min(start + _lookupBatchSize, names.length),
      );
      final rows = await _db.rawQuery(
        '''
        SELECT en.normalized_value AS name, en.source_term_id AS term_id,
               ja.display_value AS japanese_name
        FROM catalog_term_entity_names AS en
        LEFT JOIN catalog_term_entity_names AS ja
          ON ja.source_key = en.source_key
          AND ja.term_type = en.term_type
          AND ja.source_term_id = en.source_term_id
          AND ja.locale = 'ja'
        WHERE en.source_key = 'asmr-one'
          AND en.term_type = ?
          AND en.locale = 'en'
          AND en.normalized_value IN (${List.filled(batch.length, '?').join(', ')})
        ''',
        [kind.storageKey, ...batch],
      );
      for (final row in rows) {
        final catalogName = row['name']! as String;
        final match = matches.putIfAbsent(catalogName, _JapaneseNameMatch.new);
        match.ids.add(row['term_id']! as String);
        final japaneseName = row['japanese_name'] as String?;
        if (japaneseName != null && japaneseName.trim().isNotEmpty) {
          match.japaneseNames.add(japaneseName.trim());
        }
      }
    }
    final result = <String, String>{};
    for (final entry in matches.entries) {
      final match = entry.value;
      if (match.ids.length == 1 &&
          !match.ids.single.startsWith('name:') &&
          match.japaneseNames.length == 1) {
        result[entry.key] = match.japaneseNames.single;
      }
    }
    return result;
  }

  Future<Map<String, JapaneseAsmrTagObservation>> readTagObservations(
    Iterable<String> tokens,
  ) async {
    final keys = tokens
        .map(japaneseAsmrTagSlugKey)
        .where(japaneseAsmrNumericTagToken.hasMatch)
        .toSet()
        .toList(growable: false);
    if (keys.isEmpty) return const {};
    await _ready;
    return _readObservations(_db, keys);
  }

  /// Learns numeric class tokens only from an independently checked detail.
  /// These observations are not canonical slugs and are not used in cards.
  Future<JapaneseAsmrTagObservationResult> observeDetailTags({
    required JapaneseAsmrEntry archive,
    required JapaneseAsmrEntry detail,
  }) async {
    final tokens = archive.archiveTagTokens
        .map(japaneseAsmrTagSlugKey)
        .toList();
    final unresolved = JapaneseAsmrTagObservationResult(
      unresolved: tokens
          .where((token) => _isNumericToken(token) && !_year.hasMatch(token))
          .toSet()
          .length,
    );
    if (!tokens.any(_isNumericToken)) {
      return const JapaneseAsmrTagObservationResult();
    }
    if (archive.postId != detail.postId ||
        !_postId.hasMatch(detail.postId) ||
        tokens.length != detail.tags.length ||
        tokens.length > _lookupBatchSize ||
        tokens.toSet().length != tokens.length) {
      return unresolved;
    }

    final slugs = detail.tags
        .map((tag) => japaneseAsmrTagSlugKey(tag.slug))
        .toList();
    if (slugs.any((slug) => slug.isEmpty) ||
        slugs.toSet().length != slugs.length) {
      return unresolved;
    }
    final matches = <String, int>{};
    for (final slug in slugs) {
      final ascii = slug.replaceAll(_nonClassCharacter, '');
      for (final key in {slug, ascii}) {
        matches[key] = (matches[key] ?? 0) + 1;
      }
    }
    var readableAnchorCount = 0;
    final candidates = <String, ({String slug, String? label})>{};
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final slug = slugs[i];
      if (_isNumericToken(token)) {
        if (token == slug) continue;
        final tag = detail.tags[i];
        if (slug.length > 1024) return unresolved;
        final label = tag.label;
        candidates[token] = (
          slug: slug,
          label: label.length <= 1024 && label.trim().isNotEmpty ? label : null,
        );
        continue;
      }
      if (token.isEmpty ||
          matches[token] != 1 ||
          (token != slug && token != slug.replaceAll(_nonClassCharacter, ''))) {
        return unresolved;
      }
      readableAnchorCount++;
    }
    if (candidates.isEmpty) return const JapaneseAsmrTagObservationResult();

    await _ready;
    return _db.transaction((txn) async {
      final existing = await _readObservations(txn, candidates.keys.toList());
      final alignedTokens = candidates.entries
          .where((entry) {
            final previous = existing[entry.key];
            return previous?.hasPositionEvidence == true &&
                previous?.resolvedSlug == entry.value.slug;
          })
          .map((entry) => entry.key)
          .toSet();
      final conflicts = candidates.entries
          .where((entry) {
            final previous = existing[entry.key];
            return previous?.hasConflict == true ||
                (previous?.hasPositionEvidence == true &&
                    previous?.resolvedSlug != entry.value.slug);
          })
          .toList(growable: false);
      if (conflicts.isNotEmpty) {
        for (final entry in conflicts) {
          final previous = existing[entry.key];
          if (previous == null || previous.hasConflict) continue;
          await _writeObservation(
            txn,
            entry.key,
            JapaneseAsmrTagObservation(
              observedSlug: previous.observedSlug,
              firstPostId: previous.firstPostId,
              observedLabel: previous.observedLabel,
              hasPositionEvidence: previous.hasPositionEvidence,
              hasConflict: true,
              conflictPostId: detail.postId,
              conflictingSlug: entry.value.slug,
            ),
          );
        }
        await _prune(
          txn,
          _observation,
          _observationLimit,
          maxBytes: _observationBytesLimit,
        );
        return JapaneseAsmrTagObservationResult(
          conflicts: conflicts.length,
          unresolved: candidates.length,
        );
      }

      final unresolvedEntries = candidates.entries
          .where((entry) => !alignedTokens.contains(entry.key))
          .toList(growable: false);
      final anchorCount = readableAnchorCount + alignedTokens.length;
      if (unresolvedEntries.isEmpty) {
        return const JapaneseAsmrTagObservationResult();
      }
      // Raw readable classes need two matches; a prior verified numeric alias
      // is already strong enough to anchor one new candidate.
      final enoughAnchors = unresolvedEntries.length == 1
          ? readableAnchorCount >= 2 || alignedTokens.isNotEmpty
          : anchorCount >= 2;
      if (!enoughAnchors) {
        return JapaneseAsmrTagObservationResult(
          unresolved: unresolvedEntries.length,
        );
      }
      for (final entry in unresolvedEntries) {
        final previous = existing[entry.key];
        if (previous != null && previous.observedSlug != entry.value.slug) {
          return JapaneseAsmrTagObservationResult(
            unresolved: unresolvedEntries.length,
          );
        }
      }

      for (final entry in unresolvedEntries) {
        final previous = existing[entry.key];
        await _writeObservation(
          txn,
          entry.key,
          JapaneseAsmrTagObservation(
            observedSlug: entry.value.slug,
            firstPostId: previous?.firstPostId ?? detail.postId,
            observedLabel: previous?.observedLabel ?? entry.value.label,
            hasPositionEvidence: true,
          ),
        );
      }
      await _prune(
        txn,
        _observation,
        _observationLimit,
        maxBytes: _observationBytesLimit,
      );
      return JapaneseAsmrTagObservationResult(
        written: unresolvedEntries.length,
      );
    });
  }

  bool _isNumericToken(String token) =>
      token.length <= 20 && japaneseAsmrNumericTagToken.hasMatch(token);

  String _pageKey(Uri uri) => uri.removeFragment().toString();

  Future<JapaneseAsmrCached<T>?> _read<T>(
    String kind,
    String key,
    T Function(Object? json) decode,
  ) async {
    await _ready;
    final rows = await _db.query(
      _table,
      columns: ['payload', 'stored_at'],
      where: 'kind = ? AND cache_key = ?',
      whereArgs: [kind, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    try {
      return JapaneseAsmrCached(
        value: decode(jsonDecode(row['payload']! as String)),
        storedAt: DateTime.fromMicrosecondsSinceEpoch(
          row['stored_at']! as int,
          isUtc: true,
        ),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  Future<void> _write(
    String kind,
    String key,
    Object json,
    int capacity,
    int payloadLimit, {
    required int maxBytes,
  }) async {
    final payload = jsonEncode(json);
    if (payload.length > payloadLimit ||
        utf8.encode(payload).length > payloadLimit) {
      return;
    }
    await _indexReady;
    await _db.transaction((txn) async {
      await _put(txn, kind, key, payload);
      await _prune(txn, kind, capacity, maxBytes: maxBytes);
    });
  }

  Future<Map<String, JapaneseAsmrTagObservation>> _readObservations(
    DatabaseExecutor db,
    List<String> keys,
  ) async {
    final result = <String, JapaneseAsmrTagObservation>{};
    for (var start = 0; start < keys.length; start += _lookupBatchSize) {
      final batch = keys.sublist(
        start,
        math.min(start + _lookupBatchSize, keys.length),
      );
      final rows = await db.query(
        _table,
        columns: ['cache_key', 'payload'],
        where:
            'kind = ? AND cache_key IN (${List.filled(batch.length, '?').join(', ')})',
        whereArgs: [_observation, ...batch],
      );
      for (final row in rows) {
        try {
          final json = jsonDecode(row['payload']! as String);
          if (json is Map<String, dynamic> &&
              json['slug'] is String &&
              json['post'] is String) {
            result[row['cache_key']! as String] = JapaneseAsmrTagObservation(
              observedSlug: json['slug'] as String,
              firstPostId: json['post'] as String,
              observedLabel: json['label'] as String?,
              hasPositionEvidence: json['aligned'] == true,
              hasConflict: json['conflict'] == true,
              conflictPostId: json['conflictPost'] as String?,
              conflictingSlug: json['conflictSlug'] as String?,
            );
          }
        } on FormatException {
          // A damaged cache row does not establish evidence.
        } on TypeError {
          // A damaged optional field also makes the evidence unusable.
        }
      }
    }
    return result;
  }

  Future<void> _writeObservation(
    DatabaseExecutor db,
    String token,
    JapaneseAsmrTagObservation observation,
  ) => _put(
    db,
    _observation,
    token,
    jsonEncode({
      'slug': observation.observedSlug,
      'post': observation.firstPostId,
      if (observation.observedLabel != null) 'label': observation.observedLabel,
      if (observation.hasPositionEvidence) 'aligned': true,
      if (observation.hasConflict) 'conflict': true,
      if (observation.conflictPostId != null)
        'conflictPost': observation.conflictPostId,
      if (observation.conflictingSlug != null)
        'conflictSlug': observation.conflictingSlug,
    }),
  );

  Future<void> _put(
    DatabaseExecutor executor,
    String kind,
    String key,
    String payload,
  ) async {
    await executor.insert(_table, {
      'kind': kind,
      'cache_key': key,
      'payload': payload,
      'stored_at': DateTime.now().microsecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> _prune(
    DatabaseExecutor executor,
    String kind,
    int capacity, {
    required int maxBytes,
  }) async {
    var removed = 0;
    removed += await executor.rawDelete(
      '''
      DELETE FROM $_table WHERE kind = ? AND cache_key IN (
        SELECT cache_key FROM $_table WHERE kind = ?
        ORDER BY stored_at DESC, rowid DESC
        LIMIT -1 OFFSET ?
      )
    ''',
      [kind, kind, capacity],
    );
    final totalRows = await executor.rawQuery(
      'SELECT COALESCE(SUM(LENGTH(CAST(payload AS BLOB))), 0) AS total_bytes '
      'FROM $_table WHERE kind = ?',
      [kind],
    );
    var totalBytes = totalRows.single['total_bytes']! as int;
    if (totalBytes <= maxBytes) return removed;
    final oldest = await executor.rawQuery(
      'SELECT cache_key, LENGTH(CAST(payload AS BLOB)) AS payload_bytes '
      'FROM $_table WHERE kind = ? ORDER BY stored_at ASC, rowid ASC',
      [kind],
    );
    final expiredKeys = <String>[];
    for (final row in oldest) {
      if (totalBytes <= maxBytes) break;
      expiredKeys.add(row['cache_key']! as String);
      totalBytes -= row['payload_bytes']! as int;
    }
    if (expiredKeys.isEmpty) return removed;
    final batch = executor.batch();
    for (final key in expiredKeys) {
      batch.delete(
        _table,
        where: 'kind = ? AND cache_key = ?',
        whereArgs: [kind, key],
      );
    }
    await batch.commit(noResult: true);
    return removed + expiredKeys.length;
  }
}

class JapaneseAsmrCacheStats {
  const JapaneseAsmrCacheStats({required this.entries, required this.bytes});

  final Map<String, int> entries;
  final Map<String, int> bytes;

  int bytesFor(String kind) => bytes[kind] ?? 0;
  int entriesFor(String kind) => entries[kind] ?? 0;
}

class _TranslationMatch {
  final ids = <String>{};
  final names = <String, Set<String>>{};
}

class _JapaneseNameMatch {
  final ids = <String>{};
  final japaneseNames = <String>{};
}
