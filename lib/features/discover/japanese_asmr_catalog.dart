import 'dart:async';
import 'dart:convert';

import '../../app/developer_log.dart';
import '../../data/local/japanese_asmr_cache.dart';
import '../../data/local/work_repository.dart';
import '../../data/remote/japanese_asmr_repository.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/japanese_asmr_tags.dart';
import '../../domain/rj_number.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';

/// Coordinates public pages and media declarations. Post ids are not RJ ids.
class JapaneseAsmrCatalog {
  JapaneseAsmrCatalog({
    required this.repository,
    required this.cache,
    required this.works,
    this.developerLogs,
  });

  final JapaneseAsmrRepository repository;
  final JapaneseAsmrCache cache;
  final WorkRepository works;
  final DeveloperLogService? developerLogs;

  static const pageFreshness = Duration(minutes: 15);
  static const _tagFreshness = Duration(days: 1);
  final _pageRequests = <Uri, Future<JapaneseAsmrPage>>{};
  final _detailRequests = <String, Future<JapaneseAsmrEntry>>{};
  final _chineseNames = <String, String>{};
  final _japaneseTagNames = <String, String>{};
  final _japaneseVoiceActorNames = <String, String>{};
  final _observedNumericTags = <String, JapaneseAsmrTag>{};
  JapaneseAsmrTagResolver _cardTags = JapaneseAsmrTagResolver();
  List<JapaneseAsmrTag> _tagDirectory = const [];
  Future<void>? _pendingCardTags;
  bool _pendingCardTagsAllowsNetwork = false;
  bool _readDirectory = false;
  DateTime? _lastDirectoryAttempt;
  Future<void>? _localizationTail;

  Future<JapaneseAsmrCached<JapaneseAsmrPage>?> readPage(Uri uri) =>
      _readCache('page', () => cache.readPage(uri));

  Future<JapaneseAsmrPage> refreshPage(Uri uri) =>
      _pageRequests[uri] ??= _refreshPage(uri).whenComplete(() {
        _pageRequests.remove(uri);
      });

  Future<JapaneseAsmrPage> _refreshPage(Uri uri) async {
    final timer = Stopwatch()..start();
    try {
      final page = await repository.fetchPage(pageUri: uri);
      await _saveCache('page', () => cache.writePage(uri, page));
      _log(
        '目录页加载完成 count=${page.items.length} elapsedMs=${timer.elapsedMilliseconds}',
      );
      return page;
    } catch (error) {
      _logFailure('目录页', error, timer);
      rethrow;
    }
  }

  Future<void> prepareCardTags({
    required bool allowNetwork,
    Iterable<String> voiceActors = const [],
    Iterable<JapaneseAsmrTag> categories = const [],
    Iterable<String> archiveTagTokens = const [],
  }) {
    final requestedVoiceActors = List<String>.unmodifiable(voiceActors);
    final requestedCategories = List<JapaneseAsmrTag>.unmodifiable(categories);
    final requestedArchiveTagTokens = List<String>.unmodifiable(
      archiveTagTokens,
    );
    final pending = _pendingCardTags;
    if (pending != null) {
      if (!allowNetwork && _pendingCardTagsAllowsNetwork) {
        return _prepareLocalizedNames(
          requestedCategories,
          archiveTagTokens: requestedArchiveTagTokens,
        ).then((_) => prepareVoiceActors(requestedVoiceActors));
      }
      return allowNetwork && !_pendingCardTagsAllowsNetwork
          ? pending.then(
              (_) => prepareCardTags(
                allowNetwork: true,
                voiceActors: requestedVoiceActors,
                categories: requestedCategories,
                archiveTagTokens: requestedArchiveTagTokens,
              ),
            )
          : pending.then((_) async {
              await _prepareLocalizedNames(
                requestedCategories,
                archiveTagTokens: requestedArchiveTagTokens,
              );
              await prepareVoiceActors(requestedVoiceActors);
            });
    }
    final now = DateTime.now();
    final lastAttempt = _lastDirectoryAttempt;
    if (_readDirectory &&
        (!allowNetwork ||
            (lastAttempt != null &&
                now.difference(lastAttempt) < _tagFreshness))) {
      return _prepareLocalizedNames(
        requestedCategories,
        archiveTagTokens: requestedArchiveTagTokens,
      ).then((_) => prepareVoiceActors(requestedVoiceActors));
    }
    _pendingCardTagsAllowsNetwork = allowNetwork;
    return _pendingCardTags =
        _prepareCardTags(
          allowNetwork,
          requestedVoiceActors,
          requestedCategories,
          requestedArchiveTagTokens,
        ).whenComplete(() {
          _pendingCardTags = null;
        });
  }

  Future<void> _prepareCardTags(
    bool allowNetwork,
    Iterable<String> voiceActors,
    Iterable<JapaneseAsmrTag> categories,
    Iterable<String> archiveTagTokens,
  ) async {
    final cached = await _readCache('tags', cache.readTagDirectory);
    var directory = cached?.value ?? const <JapaneseAsmrTag>[];
    _tagDirectory = List.unmodifiable(directory);
    _cardTags = JapaneseAsmrTagResolver(
      directory: directory,
      chineseNames: _chineseNames,
      japaneseNames: _japaneseTagNames,
      observedNumericTags: _observedNumericTags,
    );
    _readDirectory = true;
    await _prepareLocalizedNames([
      ...directory,
      ...categories,
    ], archiveTagTokens: archiveTagTokens);
    await prepareVoiceActors(voiceActors);
    _cardTags = JapaneseAsmrTagResolver(
      directory: directory,
      chineseNames: _chineseNames,
      japaneseNames: _japaneseTagNames,
      observedNumericTags: _observedNumericTags,
    );

    final now = DateTime.now();
    var directoryChanged = false;
    if (allowNetwork) {
      _lastDirectoryAttempt = now;
      if (cached == null || now.difference(cached.storedAt) > _tagFreshness) {
        final timer = Stopwatch()..start();
        try {
          final fresh = await repository.fetchTagDirectory();
          if (fresh.isNotEmpty) {
            directory = fresh;
            directoryChanged = true;
            await _saveCache('tags', () => cache.writeTagDirectory(fresh));
          }
          _log(
            '公开标签目录加载完成 count=${fresh.length} elapsedMs=${timer.elapsedMilliseconds}',
          );
        } catch (error) {
          _lastDirectoryAttempt = null;
          _logFailure('公开标签目录', error, timer);
        }
      }
    }
    _tagDirectory = List.unmodifiable(directory);
    if (directoryChanged) {
      await _prepareLocalizedNames([
        ...directory,
        ...categories,
      ], archiveTagTokens: archiveTagTokens);
    }
    _cardTags = JapaneseAsmrTagResolver(
      directory: directory,
      chineseNames: _chineseNames,
      japaneseNames: _japaneseTagNames,
      observedNumericTags: _observedNumericTags,
    );
  }

  Future<JapaneseAsmrEntry?> readDetail(JapaneseAsmrEntry archive) async {
    final cached = await _readCache(
      'detail',
      () => cache.readDetail(archive.postId),
    );
    final cachedDetail = cached?.value;
    if (cachedDetail == null) return null;
    final detail = _withArchiveRj(cachedDetail, archive);
    await _prepareLocalizedNames([...detail.tags, ...detail.categories]);
    await prepareVoiceActors(detail.voiceActors);
    _log('作品详情缓存命中 postId=${archive.postId}');
    return detail;
  }

  Future<JapaneseAsmrEntry> refreshDetail(
    JapaneseAsmrEntry archive, {
    bool Function()? isCurrent,
  }) => _detailRequests[archive.postId] ??=
      _refreshDetail(archive, isCurrent: isCurrent).whenComplete(() {
        _detailRequests.remove(archive.postId);
      });

  Future<JapaneseAsmrEntry> _refreshDetail(
    JapaneseAsmrEntry archive, {
    bool Function()? isCurrent,
  }) async {
    final timer = Stopwatch()..start();
    try {
      final cached = await _readCache(
        'detail',
        () => cache.readDetail(archive.postId),
      );
      final fetchedDetail = _withArchiveRj(
        await repository.fetchDetail(archive.postId),
        archive,
      );
      if (isCurrent?.call() == false) return fetchedDetail;
      final cachedAudioUrl = japaneseAsmrSafeAudioUrl(cached?.value.audioUrl);
      final refreshedAudioUrl = japaneseAsmrSafeAudioUrl(
        fetchedDetail.audioUrl,
      );
      final cachedDuration = cached?.value.duration;
      final detail =
          cachedDuration != null &&
              cachedDuration > Duration.zero &&
              cachedAudioUrl != null &&
              cachedAudioUrl == refreshedAudioUrl
          ? fetchedDetail.copyWith(duration: cachedDuration)
          : fetchedDetail;
      await _prepareLocalizedNames([...detail.tags, ...detail.categories]);
      await prepareVoiceActors(detail.voiceActors);
      if (isCurrent?.call() == false) return detail;
      await _saveCache('detail', () => cache.writeDetail(detail));
      if (isCurrent?.call() == false) return detail;
      if (archive.archiveTagTokens.isNotEmpty) {
        await _saveCache('tagObservations', () async {
          final counts = await cache.observeDetailTags(
            archive: archive,
            detail: detail,
          );
          _log(
            '详情数字标签对照 postId=${archive.postId} '
            'written=${counts.written} conflicts=${counts.conflicts} '
            'unresolved=${counts.unresolved}',
          );
          await _prepareLocalizedNames([
            ...detail.tags,
            ...detail.categories,
          ], archiveTagTokens: archive.archiveTagTokens);
        });
      }
      final articleRj = _validRj(detail.rj);
      final archiveRj = _validRj(archive.rj);
      if (isCurrent?.call() != false &&
          articleRj != null &&
          (archiveRj == null || archiveRj == articleRj)) {
        await _saveCache(
          'work',
          () => works.upsertSourceWork(
            sourceForDetail(detail),
            replaceTracks: !detail.hasUnresolvedAudioSource,
            replaceMetadata: true,
            replaceTags: true,
            replaceDuration: true,
          ),
        );
      } else if (articleRj != null && archiveRj != null) {
        _log('详情与归档 RJ 不一致 postId=${archive.postId}', warning: true);
      }
      final audioUrl = japaneseAsmrSafeAudioUrl(detail.audioUrl);
      final audioFormat = audioUrl == null
          ? 'none'
          : Uri.parse(audioUrl).path.split('.').last.toLowerCase();
      _log(
        '作品详情加载完成 postId=${archive.postId} audio=$audioFormat '
        'chapters=${detail.chapters.length} elapsedMs=${timer.elapsedMilliseconds}',
      );
      return detail;
    } catch (error) {
      _logFailure('作品详情 postId=${archive.postId}', error, timer);
      rethrow;
    }
  }

  Future<Duration?> resolveAudioDuration(
    JapaneseAsmrEntry entry, {
    bool Function()? isCurrent,
  }) async {
    final cachedDuration = entry.duration;
    if (cachedDuration != null && cachedDuration > Duration.zero) {
      if (isCurrent?.call() != false && _validRj(entry.rj) != null) {
        await _saveCache(
          'work',
          () => works.upsertSourceWork(sourceForDetail(entry)),
        );
      }
      return cachedDuration;
    }
    final duration = await repository.resolveAudioDuration(entry);
    if (duration == null || duration <= Duration.zero) return null;
    if (isCurrent?.call() == false) return duration;

    final updated = entry.copyWith(duration: duration);
    await _saveCache('detail', () => cache.writeDetail(updated));
    if (isCurrent?.call() != false && _validRj(updated.rj) != null) {
      await _saveCache(
        'work',
        () => works.upsertSourceWork(sourceForDetail(updated)),
      );
    }
    _log(
      '作品音频时长已缓存 postId=${entry.postId} '
      'durationMs=${duration.inMilliseconds}',
    );
    return duration;
  }

  JapaneseAsmrEntry _withArchiveRj(
    JapaneseAsmrEntry detail,
    JapaneseAsmrEntry archive,
  ) {
    final rj =
        detail.rj ??
        (detail.rjCandidates.isEmpty ? _validRj(archive.rj) : null);
    final archiveTagTokens = <String>[];
    final seenArchiveTagTokens = <String>{};
    for (final token in [
      ...detail.archiveTagTokens,
      ...archive.archiveTagTokens,
    ]) {
      final key = japaneseAsmrTagSlugKey(token);
      if (key.isNotEmpty && seenArchiveTagTokens.add(key)) {
        archiveTagTokens.add(token);
      }
    }
    return JapaneseAsmrEntry(
      postId: detail.postId,
      title: detail.title,
      rj: rj,
      rjCandidates: detail.rjCandidates,
      coverUrl: detail.coverUrl,
      description: detail.description,
      descriptionImages: detail.descriptionImages,
      circle: detail.circle,
      voiceActors: detail.voiceActors,
      archiveTagTokens: List.unmodifiable(archiveTagTokens),
      tags: detail.tags,
      categories: detail.categories,
      sitePublishedAt: detail.sitePublishedAt,
      releaseDate: detail.releaseDate,
      sourceMetadata: detail.sourceMetadata,
      duration: detail.duration,
      audioUrl: detail.audioUrl,
      hasUnresolvedAudioSource: detail.hasUnresolvedAudioSource,
      chapters: detail.chapters,
      randomPost: detail.randomPost,
      featuredPosts: detail.featuredPosts,
      moreLikeThis: detail.moreLikeThis,
      comments: detail.comments,
      commentCount: detail.commentCount,
    );
  }

  SourceWork cardFor(JapaneseAsmrEntry entry) => _sourceWork(
    entry,
    // The existing grid's view model has a non-null RJ; this card is never
    // sent to WorkRepository, even if the source cannot be linked yet.
    rj: _validRj(entry.rj) ?? '',
    tags: cardTags(entry),
  );

  SourceWork sourceForDetail(JapaneseAsmrEntry entry, {bool linkRj = true}) =>
      _sourceWork(
        entry,
        rj: linkRj ? _validRj(entry.rj) ?? '' : '',
        tags: displayTags(entry),
        full: true,
      );

  List<String> displayTags(JapaneseAsmrEntry entry) {
    if (entry.tags.isEmpty) return cardTags(entry);
    return [
      for (final tag in JapaneseAsmrTagResolver(
        directory: _tagDirectory,
        chineseNames: _chineseNames,
        japaneseNames: _japaneseTagNames,
      ).detailTags(entry.tags))
        tag.label,
    ];
  }

  List<String> displayVoiceActors(JapaneseAsmrEntry entry) {
    final japaneseNamesByEnglishName = <String, Set<String>>{};
    final sourceTags = [
      ...entry.tags,
      ..._cardTags.archiveSourceTags(entry.archiveTagTokens),
    ];
    for (final tag in sourceTags) {
      final bracket = tag.label.indexOf('【');
      if (bracket <= 0) continue;
      final englishName = tag.label.substring(0, bracket).trim();
      final japaneseName = japaneseAsmrTagJapaneseName(tag.label);
      if (englishName.isEmpty || japaneseName == null) continue;
      final normalizedEnglishName = _voiceActorLookupKey(englishName);
      (japaneseNamesByEnglishName[normalizedEnglishName] ??= <String>{}).add(
        japaneseName,
      );
    }

    final result = <String>[];
    final seen = <String>{};
    for (final voiceActor in entry.voiceActors) {
      final normalizedEnglishName = _voiceActorLookupKey(voiceActor);
      final bilingualNames =
          japaneseNamesByEnglishName[normalizedEnglishName] ?? const <String>{};
      final databaseName = _japaneseVoiceActorNames[normalizedEnglishName];
      final label = bilingualNames.length == 1
          ? bilingualNames.single
          : bilingualNames.isNotEmpty
          ? voiceActor
          : databaseName ?? voiceActor;
      if (label.trim().isNotEmpty && seen.add(label.trim().toLowerCase())) {
        result.add(label.trim());
      }
    }
    return List.unmodifiable(result);
  }

  String _voiceActorLookupKey(String name) => name
      .split('【')
      .first
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ')
      .toLowerCase();

  List<JapaneseAsmrTag> cardTagEntries(JapaneseAsmrEntry entry) =>
      _cardTags.archiveTags(entry.archiveTagTokens);

  List<JapaneseAsmrTag> suggestTags(String query, {int limit = 12}) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty || limit <= 0) return const [];
    final matches = <JapaneseAsmrTag>[];
    final seenSlugs = <String>{};
    for (final tag in _tagDirectory) {
      final slug = japaneseAsmrTagSlugKey(tag.slug);
      if (slug.isEmpty || !seenSlugs.add(slug)) continue;
      final visible = _cardTags.archiveTags([slug]).singleOrNull;
      if (visible == null) continue;
      final japaneseName = japaneseAsmrTagJapaneseName(tag.label);
      final englishName = tag.label.split('【').first.trim();
      final aliases = <String>{
        slug,
        tag.label,
        englishName,
        ?japaneseName,
        _cardTags.resolveLabel(tag.label),
      };
      if (aliases.any((alias) => alias.toLowerCase().contains(normalized))) {
        matches.add(tag);
        if (matches.length >= limit) break;
      }
    }
    return List.unmodifiable(matches);
  }

  JapaneseAsmrTag? resolveTagLabel(String label) {
    final normalized = label.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final matches = <JapaneseAsmrTag>[];
    for (final tag in _tagDirectory) {
      final slug = japaneseAsmrTagSlugKey(tag.slug);
      if (slug.isEmpty) continue;
      final japaneseName = japaneseAsmrTagJapaneseName(tag.label);
      final aliases = <String>{
        slug,
        tag.label.toLowerCase(),
        tag.label.split('【').first.trim().toLowerCase(),
        if (japaneseName != null) japaneseName.toLowerCase(),
        _cardTags.resolveLabel(tag.label).toLowerCase(),
      };
      if (!aliases.contains(normalized)) continue;
      if (_cardTags.archiveTags([slug]).isNotEmpty) matches.add(tag);
    }
    return matches.length == 1 ? matches.single : null;
  }

  String displayTagLabels(String? slugs) {
    if (slugs == null || slugs.trim().isEmpty) return '';
    return slugs
        .split('+')
        .map((slug) {
          final normalized = japaneseAsmrTagSlugKey(slug);
          for (final tag in _tagDirectory) {
            if (japaneseAsmrTagSlugKey(tag.slug) == normalized) {
              return tag.label;
            }
          }
          return normalized.replaceAll(RegExp(r'[-_]+'), ' ');
        })
        .where((label) => label.isNotEmpty)
        .join(' + ');
  }

  JapaneseAsmrTag? cardTagForLabel(JapaneseAsmrEntry entry, String label) {
    for (final tag in cardTagEntries(entry)) {
      if (tag.label == label) return tag;
    }
    return null;
  }

  List<String> cardTags(JapaneseAsmrEntry entry) =>
      cardTagEntries(entry).map((tag) => tag.label).toList(growable: false);

  SourceWork _sourceWork(
    JapaneseAsmrEntry entry, {
    required String rj,
    required List<String> tags,
    bool full = false,
  }) {
    final categories = _cardCategoryLabels(entry);
    return SourceWork(
      sourceKey: japaneseAsmrSourceKey,
      sourceId: entry.postId,
      rj: rj,
      title: entry.title,
      coverUrl: entry.coverUrl,
      pageUrl: entry.pageUri.toString(),
      tags: tags,
      tracks: full ? _audioTracks(entry) : const [],
      metadataJson: jsonEncode({
        'circle': ?entry.circle,
        if (entry.voiceActors.isNotEmpty) ...{
          'cv': displayVoiceActors(entry),
          'cvSource': entry.voiceActors,
        },
        'release_date': ?entry.releaseDate,
        'site_published_at': ?entry.sitePublishedAt,
        'ageRating': ?_ageRating(entry),
        if (categories.isNotEmpty) 'categories': categories,
        if (full) 'description': entry.description,
        if (full) 'descriptionImages': entry.descriptionImages,
        if (full && entry.tags.isNotEmpty)
          'public_tags': [for (final tag in entry.tags) tag.toJson()],
      }),
      duration: entry.duration,
    );
  }

  List<String> _cardCategoryLabels(JapaneseAsmrEntry entry) {
    final circle = entry.circle?.trim().toLowerCase();
    final tagLabels = {
      for (final tag in cardTagEntries(entry))
        _cardTags.resolveLabel(tag.label).trim().toLowerCase(),
    };
    final seen = <String>{};
    return [
      for (final category in entry.categories)
        if (!_isRatingCategory(category))
          if (_cardTags.resolveLabel(category.label) case final label
              when label.isNotEmpty &&
                  !_isCircleCategory(category, circle, label) &&
                  !tagLabels.contains(label.toLowerCase()) &&
                  seen.add(label.toLowerCase()))
            label,
    ];
  }

  bool _isCircleCategory(
    JapaneseAsmrTag category,
    String? circle,
    String resolvedLabel,
  ) {
    if (circle == null || circle.isEmpty) return false;
    final label = category.label.trim();
    final candidates = <String>{
      label,
      label.split('【').first.trim(),
      ?_cardTags.resolveJapaneseName(label),
      resolvedLabel,
    };
    return candidates.any((candidate) => candidate.toLowerCase() == circle);
  }

  String? _ageRating(JapaneseAsmrEntry entry) {
    // The site's canonical extreme rating is the slug itself. Preserve it so
    // cards can distinguish Japanese ASMR's `extreme` category from generic
    // R-18G labels used by other sources.
    if (entry.categories.any(
      (tag) => japaneseAsmrTagSlugKey(tag.slug) == 'rating/extreme',
    )) {
      return 'extreme';
    }
    final sourceRating = entry.sourceMetadata['ageRating']?.trim();
    if (sourceRating != null && sourceRating.isNotEmpty) {
      final normalized = sourceRating.toLowerCase().replaceAll(
        RegExp(r'[\s_-]'),
        '',
      );
      if (normalized == 'extreme') return 'extreme';
      return sourceRating;
    }
    final ratings = entry.categories.where(_isRatingCategory).toList();
    final labels = ratings.map((tag) => tag.label.trim()).toSet();
    return labels.length == 1 ? ratings.first.label : null;
  }

  bool _isRatingCategory(JapaneseAsmrTag tag) =>
      japaneseAsmrTagSlugKey(tag.slug).startsWith('rating/');

  List<TrackNode> _audioTracks(JapaneseAsmrEntry entry) {
    final url = japaneseAsmrSafeAudioUrl(entry.audioUrl);
    if (url == null) return const [];
    final path = Uri.parse(url).path.toLowerCase();
    return [
      TrackNode(
        trackKey: 'main-audio',
        parentKey: null,
        title: '主音轨',
        type: 'audio',
        streamUrl: url,
        mimeType: path.endsWith('.m3u8')
            ? 'application/vnd.apple.mpegurl'
            : path.endsWith('.mp3')
            ? 'audio/mpeg'
            : 'audio/mp4',
        sortOrder: 0,
        extraJson: entry.chapters.isEmpty
            ? null
            : jsonEncode({
                'chapters': [
                  for (final chapter in entry.chapters) chapter.toJson(),
                ],
              }),
      ),
    ];
  }

  String? _validRj(String? value) {
    if (value == null) return null;
    try {
      return normalizeRj(value);
    } on ArgumentError {
      return null;
    }
  }

  Future<void> _prepareLocalizedNames(
    Iterable<JapaneseAsmrTag> tags, {
    Iterable<String> archiveTagTokens = const [],
  }) => _enqueueLocalization(
    () => _prepareLocalizedNamesInternal(
      tags,
      archiveTagTokens: archiveTagTokens,
    ),
  );

  Future<void> _prepareLocalizedNamesInternal(
    Iterable<JapaneseAsmrTag> tags, {
    Iterable<String> archiveTagTokens = const [],
  }) async {
    final numericTokens = archiveTagTokens
        .map(japaneseAsmrTagSlugKey)
        .where(japaneseAsmrNumericTagToken.hasMatch)
        .toSet();
    for (final token in numericTokens) {
      _observedNumericTags.remove(token);
    }
    if (numericTokens.isNotEmpty) {
      final observations = await _readCache(
        'tagObservations',
        () => cache.readTagObservations(numericTokens),
      );
      if (observations != null) {
        for (final entry in observations.entries) {
          final slug = entry.value.resolvedSlug;
          if (slug == null || slug.isEmpty) continue;
          final directoryTag = _tagDirectory
              .where((tag) => japaneseAsmrTagSlugKey(tag.slug) == slug)
              .firstOrNull;
          final label =
              directoryTag?.label ??
              entry.value.observedLabel ??
              slug.replaceAll(RegExp(r'[-_]+'), ' ');
          _observedNumericTags[entry.key] = JapaneseAsmrTag(
            slug: slug,
            label: label,
          );
        }
      }
    }
    final labels = [
      ...tags.map((tag) => tag.label),
      ..._observedNumericTags.values.map((tag) => tag.label),
      ...archiveTagTokens.map(_archiveTagLookupLabel).whereType<String>(),
    ];
    if (labels.isEmpty) return;
    final japaneseNames = await _readCache(
      'localizedJapaneseTags',
      () => cache.loadJapaneseTagNames(labels),
    );
    for (final label in labels) {
      _japaneseTagNames.remove(japaneseAsmrTagNameKey(label));
    }
    if (japaneseNames != null) _japaneseTagNames.addAll(japaneseNames);
    final japaneseLabels = <String>{
      ...labels.map(japaneseAsmrTagJapaneseName).whereType<String>(),
      ...?japaneseNames?.values,
    };
    final mapped = await _readCache(
      'localizedTags',
      () => cache.loadChineseTagNames(japaneseLabels),
    );
    if (mapped == null) return;
    for (final japaneseName in japaneseLabels) {
      _chineseNames.remove(japaneseAsmrTagNameKey(japaneseName));
    }
    _chineseNames.addAll(mapped);
  }

  String? _archiveTagLookupLabel(String token) {
    final slug = japaneseAsmrTagSlugKey(token);
    if (slug.isEmpty || japaneseAsmrNumericTagToken.hasMatch(slug)) {
      return null;
    }
    final label = slug.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    return label.isEmpty ? null : label;
  }

  /// Loads database name mappings for a batch without waiting for the tag directory.
  Future<void> prepareVoiceActors(Iterable<String> voiceActors) =>
      _enqueueLocalization(() => _prepareVoiceActorsInternal(voiceActors));

  Future<void> _prepareVoiceActorsInternal(Iterable<String> voiceActors) async {
    final names = voiceActors
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toList(growable: false);
    if (names.isEmpty) return;
    final mapped = await _readCache(
      'localizedVoiceActors',
      () => cache.loadJapaneseVoiceActorNames(names),
    );
    if (mapped == null) return;
    for (final name in names) {
      _japaneseVoiceActorNames.remove(name.toLowerCase());
    }
    _japaneseVoiceActorNames.addAll(mapped);
  }

  Future<void> _enqueueLocalization(Future<void> Function() operation) {
    final previous = _localizationTail;
    late final Future<void> current;
    current = () async {
      try {
        if (previous != null) {
          try {
            await previous;
          } catch (_) {
            // A failed cache lookup must not permanently block later batches.
          }
        }
        await operation();
      } finally {
        if (identical(_localizationTail, current)) {
          _localizationTail = null;
        }
      }
    }();
    _localizationTail = current;
    return current;
  }

  Future<T?> _readCache<T>(String kind, Future<T?> Function() read) async {
    try {
      return await read();
    } catch (error) {
      _log('缓存读取失败 kind=$kind errorType=${error.runtimeType}', warning: true);
      return null;
    }
  }

  Future<void> _saveCache(String kind, Future<void> Function() write) async {
    try {
      await write();
    } catch (error) {
      _log('缓存写入失败 kind=$kind errorType=${error.runtimeType}', warning: true);
    }
  }

  void _logFailure(String operation, Object error, Stopwatch timer) {
    _log(
      '$operation 失败 errorType=${error.runtimeType} '
      'elapsedMs=${timer.elapsedMilliseconds}',
      warning: true,
    );
  }

  void _log(String message, {bool warning = false}) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(
            'Japanese ASMR $message',
            level: warning ? DeveloperLogLevel.warning : DeveloperLogLevel.info,
          )
          .catchError((_) {}),
    );
  }
}
