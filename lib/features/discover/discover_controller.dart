import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../data/local/work_repository.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../data/remote/eara_repository.dart';
import '../../data/remote/japanese_asmr_repository.dart';
import '../../data/remote/japanese_asmr_url_policy.dart';
import '../account/asmr_one_account_controller.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/japanese_asmr_archive_query.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/media_kind.dart';
import '../../domain/rj_number.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../../domain/catalog_filters.dart';
import '../../domain/work_card_metadata.dart';
import '../settings/app_settings_controller.dart';
import 'japanese_asmr_catalog.dart';

enum DiscoverHomePage { warehouse, popular, personalized }

class DiscoverController extends ChangeNotifier {
  DiscoverController({
    required this.source,
    required this.works,
    this.asmrOneSource,
    this.japaneseAsmr,
    this.account,
    this.settings,
    this.developerLogs,
  }) {
    _lastAccountToken = account?.token;
    _lastShowPopular = settings?.settings.showWeeklyPopular;
    _lastShowPersonalized = settings?.settings.showPersonalizedRecommendations;
    _lastRecommenderUuid = settings?.settings.recommenderUuid;
    account?.addListener(_onAccountChanged);
    settings?.addListener(_onSettingsChanged);
  }

  final EaraRepository source;
  final WorkRepository works;
  final AsmrOneRepository? asmrOneSource;
  final JapaneseAsmrCatalog? japaneseAsmr;
  final AsmrOneAccountController? account;
  final AppSettingsController? settings;
  final DeveloperLogService? developerLogs;
  String selectedSource = 'eara';
  DiscoverHomePage selectedHomePage = DiscoverHomePage.warehouse;
  List<SourceWork> results = const [];
  List<SourceWork> popularWorks = const [];
  List<SourceWork> personalizedWorks = const [];
  bool isLoadingPopular = false;
  bool isLoadingPersonalized = false;
  bool isLoadingPopularMore = false;
  bool isLoadingPersonalizedMore = false;
  bool hasNextPopularPage = false;
  bool hasNextPersonalizedPage = false;
  String? popularError;
  String? personalizedError;
  bool isLoading = false;
  String? error;
  final Set<String> importing = {};
  final Set<String> imported = {};
  Future<void> Function()? retryAction;
  int _requestGeneration = 0;
  int _popularGeneration = 0;
  int _personalizedGeneration = 0;
  int _nextPopularPage = 1;
  int _nextPersonalizedPage = 1;
  bool _disposed = false;
  String? _lastAccountToken;
  bool? _lastShowPopular;
  bool? _lastShowPersonalized;
  String? _lastRecommenderUuid;
  final Map<DiscoverHomePage, String> _queries = {
    for (final page in DiscoverHomePage.values) page: '',
  };
  final Map<DiscoverHomePage, _SearchReturnSnapshot> _searchReturnSnapshots =
      {};
  final Map<DiscoverHomePage, CatalogFilters> _pageFilters = {
    for (final page in DiscoverHomePage.values) page: const CatalogFilters(),
  };
  final Map<DiscoverHomePage, JapaneseAsmrBrowseQuery> _japaneseArchiveQueries =
      {
        DiscoverHomePage.warehouse: const JapaneseAsmrBrowseQuery(),
        DiscoverHomePage.popular: const JapaneseAsmrBrowseQuery(
          sort: JapaneseAsmrSortMode.popularAllTime,
        ),
      };
  bool _popularInitialized = false;
  bool _personalizedInitialized = false;
  int _nextAsmrOnePage = 1;
  int _nextJapaneseOffset = 0;
  bool _hasNextPage = true;
  bool isLoadingMore = false;
  static const _requestCacheDuration = Duration(seconds: 30);
  final Map<String, _FirstPageRequest> _firstPageRequests = {};
  final Map<String, _CachedDiscoverPage> _firstPageCache = {};
  final Map<String, Future<SourceWork>> _openWorkRequests = {};
  final Map<String, _CachedSourceWork> _openWorkCache = {};
  final Map<String, Future<void>> _cardThumbnailWrites = {};
  static const _maxConcurrentEaraDurationRequests = 2;
  final Map<String, Future<void>> _earaDurationRequests = {};
  final Map<String, DateTime> _earaDurationAttemptedAt = {};
  final Queue<_EaraDurationRequest> _earaDurationQueue = Queue();
  int _activeEaraDurationRequests = 0;
  static const _maxConcurrentJapaneseDurationRequests = 2;
  final Map<String, Future<void>> _japaneseDurationRequests = {};
  final Map<String, DateTime> _japaneseDurationAttemptedAt = {};
  final Queue<_JapaneseDurationRequest> _japaneseDurationQueue = Queue();
  int _activeJapaneseDurationRequests = 0;
  final Set<Future<void>> _pendingCardHydrations = {};
  final _japaneseEntries = <String, JapaneseAsmrEntry>{};
  List<SourceWork> _japaneseCards = const [];
  final _japanesePages = <Uri, JapaneseAsmrPage>{};
  Uri? _japaneseFeedRootUri;
  Uri? _japaneseNextPage;
  final Map<DiscoverHomePage, _JapaneseSearchSnapshot>
  _japaneseSearchSnapshots = {};
  bool _japaneseCacheOnly = false;
  bool _japanesePaginationPaused = false;
  String? japaneseNotice;
  bool get isJapaneseAsmr => selectedSource == japaneseAsmrSourceKey;
  List<String> get availableSources => [
    'eara',
    'asmr-one',
    if (japaneseAsmr != null) japaneseAsmrSourceKey,
  ];
  String get nextSource {
    final choices = availableSources;
    return choices[(choices.indexOf(selectedSource) + 1) % choices.length];
  }

  bool get hasNextPage => isJapaneseAsmr
      ? !_japanesePaginationPaused && _japaneseNextPage != null
      : _hasNextPage;
  int get feedGeneration => _requestGeneration;
  String get query => queryFor(selectedHomePage);
  String queryFor(DiscoverHomePage page) => isJapaneseAsmr
      ? japaneseArchiveQueryFor(page).keyword
      : _queries[page] ?? '';
  CatalogFilters get filters =>
      _pageFilters[selectedHomePage] ?? const CatalogFilters();
  CatalogFilters filtersFor(DiscoverHomePage page) =>
      _pageFilters[page] ?? const CatalogFilters();
  JapaneseAsmrBrowseQuery get japaneseArchiveQuery =>
      japaneseArchiveQueryFor(selectedHomePage);
  JapaneseAsmrBrowseQuery japaneseArchiveQueryFor(DiscoverHomePage page) =>
      _japaneseArchiveQueries[page] ?? const JapaneseAsmrBrowseQuery();

  void _onAccountChanged() {
    final token = account?.token;
    if (token == _lastAccountToken) return;
    _lastAccountToken = token;
    _searchReturnSnapshots
      ..remove(DiscoverHomePage.popular)
      ..remove(DiscoverHomePage.personalized);
    _popularGeneration++;
    _personalizedGeneration++;
    _clearPopularShelf();
    _clearPersonalizedShelf();
    final showPopular = settings?.settings.showWeeklyPopular ?? true;
    final showPersonalized =
        settings?.settings.showPersonalizedRecommendations ?? true;
    if (showPopular) {
      unawaited(_loadPopular());
    }
    if (showPersonalized) {
      unawaited(_loadPersonalized());
    }
    if (!showPopular && !showPersonalized) notifyListeners();
  }

  void _onSettingsChanged() {
    final nextPopular = settings?.settings.showWeeklyPopular;
    final nextPersonalized = settings?.settings.showPersonalizedRecommendations;
    final nextUuid = settings?.settings.recommenderUuid;
    final popularChanged = nextPopular != _lastShowPopular;
    final personalizedChanged =
        nextPersonalized != _lastShowPersonalized ||
        nextUuid != _lastRecommenderUuid;
    _lastShowPopular = nextPopular;
    _lastShowPersonalized = nextPersonalized;
    _lastRecommenderUuid = nextUuid;
    if (popularChanged) {
      _searchReturnSnapshots.remove(DiscoverHomePage.popular);
      _refreshPopular();
    }
    if (personalizedChanged) {
      _searchReturnSnapshots.remove(DiscoverHomePage.personalized);
      _refreshPersonalized();
    }
  }

  void _refreshPopular() {
    _popularGeneration++;
    _clearPopularShelf();
    if (!(settings?.settings.showWeeklyPopular ?? true)) {
      notifyListeners();
      return;
    }
    unawaited(_loadPopular());
  }

  void _refreshPersonalized() {
    _personalizedGeneration++;
    _clearPersonalizedShelf();
    if (!(settings?.settings.showPersonalizedRecommendations ?? true)) {
      notifyListeners();
      return;
    }
    unawaited(_loadPersonalized());
  }

  Future<void> loadFeed() async {
    if (isJapaneseAsmr) {
      await _loadJapaneseArchive(selectedHomePage);
      return;
    }
    _queries[DiscoverHomePage.warehouse] = '';
    _searchReturnSnapshots.remove(DiscoverHomePage.warehouse);
    if (!_popularInitialized &&
        (settings?.settings.showWeeklyPopular ?? true)) {
      unawaited(_loadPopular());
    } else if (!(settings?.settings.showWeeklyPopular ?? true)) {
      _popularInitialized = true;
    }
    if (!_personalizedInitialized &&
        (settings?.settings.showPersonalizedRecommendations ?? true)) {
      unawaited(_loadPersonalized());
    } else if (!(settings?.settings.showPersonalizedRecommendations ?? true)) {
      _personalizedInitialized = true;
    }
    await _loadFirstPage(useCache: true);
    await waitForPendingCardHydrations();
  }

  Future<void> selectHomePage(DiscoverHomePage page) async {
    if (selectedHomePage == page ||
        (isJapaneseAsmr && !_japaneseArchiveQueries.containsKey(page))) {
      return;
    }
    selectedHomePage = page;
    _log('主页分区切换 source=$selectedSource page=${page.name}');
    notifyListeners();
    if (isJapaneseAsmr) {
      await _loadJapaneseArchive(page);
      return;
    }
    if (page == DiscoverHomePage.popular &&
        (settings?.settings.showWeeklyPopular ?? true) &&
        !_popularInitialized &&
        !isLoadingPopular) {
      await _loadPopular();
    } else if (page == DiscoverHomePage.personalized &&
        (settings?.settings.showPersonalizedRecommendations ?? true) &&
        !_personalizedInitialized &&
        !isLoadingPersonalized) {
      await _loadPersonalized();
    }
  }

  Future<void> loadMoreForPage(DiscoverHomePage page) async {
    if (isJapaneseAsmr) {
      if (selectedHomePage == page) await _loadMoreJapanese();
      return;
    }
    switch (page) {
      case DiscoverHomePage.warehouse:
        await loadMore();
        return;
      case DiscoverHomePage.popular:
        await _loadPopular(append: true);
        return;
      case DiscoverHomePage.personalized:
        await _loadPersonalized(append: true);
        return;
    }
  }

  Future<void> cacheCardThumbnail(SourceWork sourceWork, File file) {
    // Japanese ASMR cards already use the disk image cache; no RJ is needed.
    if (sourceWork.sourceKey == japaneseAsmrSourceKey) {
      return Future<void>.value();
    }
    final cacheUrl = sourceWork.cardCoverUrl;
    if (cacheUrl == null || cacheUrl.trim().isEmpty) {
      return Future<void>.value();
    }
    final key = '${sourceWork.sourceKey}:${sourceWork.sourceId}:$cacheUrl';
    final pending = _cardThumbnailWrites[key];
    if (pending != null) return pending;
    late final Future<void> write;
    write = _writeCardThumbnail(sourceWork, file).whenComplete(() {
      if (identical(_cardThumbnailWrites[key], write)) {
        _cardThumbnailWrites.remove(key);
      }
    });
    _cardThumbnailWrites[key] = write;
    return write;
  }

  Future<void> ensureCardDuration(SourceWork work) {
    if (work.sourceKey == 'eara') return ensureEaraCardDuration(work);
    if (work.sourceKey == japaneseAsmrSourceKey) {
      return ensureJapaneseAsmrCardDuration(work);
    }
    return Future<void>.value();
  }

  Future<void> ensureEaraCardDuration(SourceWork work) {
    if (work.sourceKey != 'eara' ||
        work.sourceId.trim().isEmpty ||
        work.rj.trim().isEmpty ||
        work.duration != null ||
        _disposed) {
      return Future<void>.value();
    }
    final key = '${work.sourceKey}:${work.sourceId}';
    final pending = _earaDurationRequests[key];
    if (pending != null) return pending;
    final lastAttempt = _earaDurationAttemptedAt[key];
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) <= _requestCacheDuration) {
      return Future<void>.value();
    }

    final completion = Completer<void>();
    _earaDurationAttemptedAt[key] = DateTime.now();
    _earaDurationRequests[key] = completion.future;
    _earaDurationQueue.add(
      _EaraDurationRequest(key: key, work: work, completion: completion),
    );
    _pumpEaraDurationQueue();
    return completion.future;
  }

  Future<void> ensureJapaneseAsmrCardDuration(SourceWork work) {
    final archive = _japaneseEntries[work.sourceId];
    if (work.sourceKey != japaneseAsmrSourceKey ||
        work.sourceId.trim().isEmpty ||
        work.duration != null ||
        archive == null ||
        japaneseAsmr == null ||
        _disposed) {
      return Future<void>.value();
    }
    final key = '${work.sourceKey}:${work.sourceId}';
    final pending = _japaneseDurationRequests[key];
    if (pending != null) return pending;
    final lastAttempt = _japaneseDurationAttemptedAt[key];
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) <= _requestCacheDuration) {
      return Future<void>.value();
    }

    final completion = Completer<void>();
    _japaneseDurationAttemptedAt[key] = DateTime.now();
    _japaneseDurationRequests[key] = completion.future;
    _japaneseDurationQueue.add(
      _JapaneseDurationRequest(
        key: key,
        work: work,
        archive: archive,
        feedGeneration: _requestGeneration,
        completion: completion,
      ),
    );
    _pumpJapaneseDurationQueue();
    return completion.future;
  }

  void _pumpJapaneseDurationQueue() {
    while (!_disposed &&
        _activeJapaneseDurationRequests <
            _maxConcurrentJapaneseDurationRequests &&
        _japaneseDurationQueue.isNotEmpty) {
      final request = _japaneseDurationQueue.removeFirst();
      _activeJapaneseDurationRequests++;
      unawaited(
        _loadJapaneseCardDuration(request).whenComplete(() {
          if (identical(
            _japaneseDurationRequests[request.key],
            request.completion.future,
          )) {
            _japaneseDurationRequests.remove(request.key);
          }
          _activeJapaneseDurationRequests--;
          if (!request.completion.isCompleted) request.completion.complete();
          _pumpJapaneseDurationQueue();
        }),
      );
    }
  }

  Future<void> _loadJapaneseCardDuration(
    _JapaneseDurationRequest request,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final catalog = japaneseAsmr;
      if (catalog == null || !_isCurrentJapaneseDurationRequest(request)) {
        return;
      }
      var detail = await catalog.readDetail(request.archive);
      if (!_isCurrentJapaneseDurationRequest(request)) return;
      if (detail == null ||
          _japaneseCardDetailNeedsRefresh(request.work, detail)) {
        detail = await catalog.refreshDetail(
          request.archive,
          isCurrent: () => _isCurrentJapaneseDurationRequest(request),
        );
      }
      if (!_isCurrentJapaneseDurationRequest(request)) return;
      final duration = await catalog.resolveAudioDuration(
        detail,
        isCurrent: () => _isCurrentJapaneseDurationRequest(request),
      );
      if (!_isCurrentJapaneseDurationRequest(request)) return;
      final resolvedDetail = duration == null || duration <= Duration.zero
          ? detail
          : detail.copyWith(duration: duration);
      _replaceJapaneseCardFromDetail(request, resolvedDetail);
      if (duration == null || duration <= Duration.zero) {
        _log(
          'Japanese ASMR 卡片时长不可用 sourceId=${request.work.sourceId} '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        return;
      }

      _log(
        'Japanese ASMR 卡片时长已回填 sourceId=${request.work.sourceId} '
        'durationMs=${duration.inMilliseconds} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
    } catch (error) {
      _log(
        'Japanese ASMR 卡片时长请求失败 sourceId=${request.work.sourceId} '
        'errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
      );
    }
  }

  bool _japaneseCardDetailNeedsRefresh(
    SourceWork work,
    JapaneseAsmrEntry detail,
  ) {
    final hasCachedDuration =
        detail.duration != null && detail.duration! > Duration.zero;
    final hasAudioUrl = japaneseAsmrSafeAudioUrl(detail.audioUrl) != null;
    final hasCardDate =
        WorkCardMetadata.fromSourceWork(work)
            .valueFor(CardTagCategory.releaseDate) !=
        null;
    final hasDetailDate =
        detail.sitePublishedAt?.trim().isNotEmpty == true ||
        detail.releaseDate?.trim().isNotEmpty == true;
    return (!hasAudioUrl && !hasCachedDuration) ||
        (work.rj.trim().isEmpty && detail.rj == null) ||
        (!hasCardDate && !hasDetailDate);
  }

  bool _isCurrentJapaneseDurationRequest(_JapaneseDurationRequest request) =>
      !_disposed &&
      isJapaneseAsmr &&
      request.feedGeneration == _requestGeneration &&
      identical(_japaneseEntries[request.work.sourceId], request.archive);

  void _replaceJapaneseCardFromDetail(
    _JapaneseDurationRequest request,
    JapaneseAsmrEntry detailedEntry,
  ) {
    if (!_isCurrentJapaneseDurationRequest(request)) {
      return;
    }
    final catalog = japaneseAsmr;
    if (catalog == null) return;
    final detailedCard = catalog.cardFor(detailedEntry);
    _japaneseEntries[request.work.sourceId] = detailedEntry;
    var changed = false;
    List<SourceWork> replace(List<SourceWork> cards) {
      var listChanged = false;
      final next = cards
          .map((card) {
            if (card.sourceKey != request.work.sourceKey ||
                card.sourceId != request.work.sourceId) {
              return card;
            }
            final sameCover =
                detailedCard.coverUrl == null ||
                card.coverUrl == detailedCard.coverUrl;
            final updated = SourceWork(
              sourceKey: detailedCard.sourceKey,
              sourceId: detailedCard.sourceId,
              rj: detailedCard.rj,
              title: detailedCard.title,
              coverUrl: detailedCard.coverUrl ?? card.coverUrl,
              thumbnailCoverUrl: sameCover ? card.thumbnailCoverUrl : null,
              thumbnailBytes: sameCover ? card.thumbnailBytes : null,
              pageUrl: detailedCard.pageUrl ?? card.pageUrl,
              metadataJson: detailedCard.metadataJson,
              tags: detailedCard.tags,
              duration: detailedCard.duration,
              tracks: card.tracks,
            );
            if (_sameCardData(card, updated)) return card;
            changed = true;
            listChanged = true;
            return updated;
          })
          .toList(growable: false);
      return listChanged ? next : cards;
    }

    _japaneseCards = replace(_japaneseCards);
    results = replace(results);
    if (changed && !_disposed) {
      _showJapaneseResults();
      notifyListeners();
    }
  }

  void _pumpEaraDurationQueue() {
    while (!_disposed &&
        _activeEaraDurationRequests < _maxConcurrentEaraDurationRequests &&
        _earaDurationQueue.isNotEmpty) {
      final request = _earaDurationQueue.removeFirst();
      _activeEaraDurationRequests++;
      unawaited(
        _loadEaraCardDuration(request).whenComplete(() {
          if (identical(
            _earaDurationRequests[request.key],
            request.completion.future,
          )) {
            _earaDurationRequests.remove(request.key);
          }
          _activeEaraDurationRequests--;
          if (!request.completion.isCompleted) request.completion.complete();
          _pumpEaraDurationQueue();
        }),
      );
    }
  }

  Future<void> _loadEaraCardDuration(_EaraDurationRequest request) async {
    final stopwatch = Stopwatch()..start();
    try {
      final tracks = await source.getTracks(request.work.rj);
      final audioTracks = tracks
          .where((track) => classifyMedia(track) == MediaKind.audio)
          .toList(growable: false);
      if (audioTracks.isEmpty ||
          audioTracks.any(
            (track) =>
                track.duration == null || track.duration!.inMilliseconds <= 0,
          )) {
        _log(
          'Eara 卡片时长未回填 sourceId=${request.work.sourceId} '
          'audioTracks=${audioTracks.length} '
          'unknownDurations=${audioTracks.where((track) => track.duration == null).length}',
        );
        return;
      }

      final duration = audioTracks.fold<Duration>(
        Duration.zero,
        (total, track) => total + track.duration!,
      );
      if (duration <= Duration.zero) return;
      final updated = request.work.copyWith(duration: duration);
      try {
        await works.upsertSourceWork(updated);
      } catch (error) {
        _log(
          'Eara 卡片时长持久化失败 sourceId=${request.work.sourceId} '
          'errorType=${error.runtimeType}',
          level: DeveloperLogLevel.warning,
        );
      }
      _replaceEaraCardDuration(updated);
      _log(
        'Eara 卡片时长已回填 sourceId=${request.work.sourceId} '
        'audioTracks=${audioTracks.length} '
        'durationMs=${duration.inMilliseconds} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
    } catch (error) {
      _log(
        'Eara 卡片时长请求失败 sourceId=${request.work.sourceId} '
        'errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
      );
    }
  }

  void _replaceEaraCardDuration(SourceWork updated) {
    var changed = false;
    List<SourceWork> replace(List<SourceWork> cards) {
      var listChanged = false;
      final next = cards
          .map((card) {
            if (card.sourceKey != updated.sourceKey ||
                card.sourceId != updated.sourceId ||
                card.duration != null) {
              return card;
            }
            changed = true;
            listChanged = true;
            return card.copyWith(duration: updated.duration);
          })
          .toList(growable: false);
      return listChanged ? next : cards;
    }

    results = replace(results);
    popularWorks = replace(popularWorks);
    personalizedWorks = replace(personalizedWorks);
    for (final entry in _firstPageCache.entries.toList(growable: false)) {
      final cached = entry.value;
      final items = replace(cached.page.items);
      if (!identical(items, cached.page.items)) {
        _firstPageCache[entry.key] = _CachedDiscoverPage(
          page: _DiscoverPage(
            items: items,
            nextAsmrOnePage: cached.page.nextAsmrOnePage,
            nextJapaneseOffset: cached.page.nextJapaneseOffset,
            hasNextPage: cached.page.hasNextPage,
          ),
          loadedAt: cached.loadedAt,
        );
      }
    }
    for (final entry in _searchReturnSnapshots.entries.toList(
      growable: false,
    )) {
      final snapshot = entry.value;
      if (snapshot.sourceKey != updated.sourceKey) continue;
      final works = replace(snapshot.works);
      _searchReturnSnapshots[entry.key] = _SearchReturnSnapshot(
        sourceKey: snapshot.sourceKey,
        works: works,
        nextPage: snapshot.nextPage,
        nextOffset: snapshot.nextOffset,
        hasNextPage: snapshot.hasNextPage,
        error: snapshot.error,
      );
    }
    if (changed && !_disposed) notifyListeners();
  }

  Future<void> _writeCardThumbnail(SourceWork sourceWork, File file) async {
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      await works.persistCardCoverBytes(
        sourceKey: sourceWork.sourceKey,
        sourceId: sourceWork.sourceId,
        cardCoverUrl: sourceWork.cardCoverUrl!,
        bytes: bytes,
      );
    } catch (error) {
      _log(
        '卡片封面持久缓存失败 source=${sourceWork.sourceKey} '
        'sourceId=${sourceWork.sourceId} errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
    }
  }

  Future<List<SourceWork>> _hydrateCachedCardThumbnails(
    List<SourceWork> items,
  ) async {
    if (items.isEmpty) {
      return items;
    }
    final stopwatch = Stopwatch()..start();
    var cacheTransactionMs = 0;
    try {
      final cacheStopwatch = Stopwatch()..start();
      final cachedById = await works.upsertAndGetCachedSourceWorks(items);
      cacheStopwatch.stop();
      cacheTransactionMs = cacheStopwatch.elapsedMilliseconds;
      final hydratedItems = items
          .map((work) {
            final cached = cachedById[(work.sourceKey, work.sourceId)];
            if (cached == null) return work;
            return SourceWork(
              sourceKey: cached.sourceKey,
              sourceId: cached.sourceId,
              rj: cached.rj,
              title: cached.title,
              coverUrl: cached.coverUrl,
              thumbnailCoverUrl: cached.thumbnailCoverUrl,
              thumbnailBytes: cached.thumbnailBytes,
              pageUrl: cached.pageUrl,
              metadataJson: cached.metadataJson,
              tags: cached.tags,
              duration: cached.duration,
              tracks: work.tracks,
            );
          })
          .toList(growable: false);
      _log(
        '卡片页缓存水合完成 source=${items.first.sourceKey} '
        'count=${items.length} cacheTransactionMs=$cacheTransactionMs '
        'totalElapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return hydratedItems;
    } catch (error) {
      _log(
        '卡片缓存读取失败 count=${items.length} '
        'cacheTransactionMs=$cacheTransactionMs '
        'totalElapsedMs=${stopwatch.elapsedMilliseconds} '
        'errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      return items;
    }
  }

  Future<void> refreshHomePage(DiscoverHomePage page) async {
    if (isJapaneseAsmr) {
      await _loadJapaneseArchive(page, force: true);
      return;
    }
    switch (page) {
      case DiscoverHomePage.warehouse:
        await _loadFirstPage();
        return;
      case DiscoverHomePage.popular:
        await _loadPopular();
        return;
      case DiscoverHomePage.personalized:
        await _loadPersonalized();
        return;
    }
  }

  Future<void> search(String query) async {
    if (isJapaneseAsmr) {
      final page = selectedHomePage;
      final previous = japaneseArchiveQueryFor(page);
      final next = previous.withKeyword(query);
      _japaneseArchiveQueries[page] = next;
      if (next.keyword.isEmpty) {
        final snapshot = _japaneseSearchSnapshots.remove(page);
        if (snapshot != null) {
          _japaneseArchiveQueries[page] = snapshot.browseQuery;
          if (snapshot.cards.isNotEmpty || snapshot.feedRootUri != null) {
            ++_requestGeneration;
            _restoreJapaneseSearchSnapshot(snapshot);
            notifyListeners();
            return;
          }
        }
        _clearJapaneseResults();
        await _loadJapaneseArchive(page);
      } else {
        if (previous.keyword.isEmpty &&
            !_japaneseSearchSnapshots.containsKey(page)) {
          _japaneseSearchSnapshots[page] = _captureJapaneseSearchSnapshot(
            previous,
          );
        }
        await _loadJapaneseArchive(page);
      }
      return;
    }
    final page = selectedHomePage;
    final normalized = query.trim();
    final previousQuery = _queries[page] ?? '';
    if (normalized.isEmpty) {
      final snapshot = _searchReturnSnapshots.remove(page);
      _queries[page] = '';
      if (snapshot != null && snapshot.sourceKey == selectedSource) {
        _restoreSearchReturnSnapshot(page, snapshot);
        _log('退出作品搜索并恢复浏览进度 page=${page.name}');
        notifyListeners();
        return;
      }
    } else if (previousQuery.isEmpty) {
      final snapshot = _captureSearchReturnSnapshot(page);
      if (snapshot != null) _searchReturnSnapshots[page] = snapshot;
    }
    _queries[page] = normalized;
    _log('作品搜索 page=${page.name} queryLength=${normalized.length}');
    switch (page) {
      case DiscoverHomePage.warehouse:
        await _loadFirstPage();
        return;
      case DiscoverHomePage.popular:
        await _loadPopular();
        return;
      case DiscoverHomePage.personalized:
        await _loadPersonalized();
        return;
    }
  }

  Future<void> setFilters(CatalogFilters value) async {
    if (isJapaneseAsmr) return;
    _searchReturnSnapshots.remove(selectedHomePage);
    _pageFilters[selectedHomePage] = value;
    _log(
      '目录筛选变更 page=${selectedHomePage.name} '
      'sort=${value.sort.apiKey} direction=${value.direction.apiKey} '
      'subtitle=${value.hasSubtitle} translationOnly=${value.translationOnly}',
    );
    switch (selectedHomePage) {
      case DiscoverHomePage.warehouse:
        await _loadFirstPage();
        return;
      case DiscoverHomePage.popular:
        await _loadPopular();
        return;
      case DiscoverHomePage.personalized:
        await _loadPersonalized();
        return;
    }
  }

  Future<void> setJapaneseArchiveQuery(JapaneseAsmrBrowseQuery value) async {
    if (!isJapaneseAsmr) return;
    final next = JapaneseAsmrBrowseQuery(
      category: value.category,
      sort: value.sort,
      tagSlug: value.tagSlug,
    );
    final page = next.sort.isPopular
        ? DiscoverHomePage.popular
        : DiscoverHomePage.warehouse;
    final pageChanged = selectedHomePage != page;
    if (!pageChanged && japaneseArchiveQueryFor(page) == next) {
      return;
    }
    if (pageChanged) {
      selectedHomePage = page;
      notifyListeners();
    }
    _japaneseArchiveQueries[page] = next;
    _japaneseSearchSnapshots.remove(page);
    _log(
      'Japanese ASMR 归档筛选变更 page=${page.name} '
      'category=${next.category.slug.isEmpty ? 'all' : next.category.slug} '
      'sort=${next.sort.name}',
    );
    await _loadJapaneseArchive(page);
  }

  Future<void> setJapaneseTagArchive(String slug) async {
    if (!isJapaneseAsmr) return;
    const page = DiscoverHomePage.warehouse;
    final next = JapaneseAsmrBrowseQuery(tagSlug: slug);
    next.toUri();
    final pageChanged = selectedHomePage != page;
    if (!pageChanged && japaneseArchiveQueryFor(page) == next) return;
    if (pageChanged) {
      selectedHomePage = page;
      notifyListeners();
    }
    _japaneseSearchSnapshots.putIfAbsent(
      page,
      () => _captureJapaneseSearchSnapshot(japaneseArchiveQueryFor(page)),
    );
    _japaneseArchiveQueries[page] = next;
    _log('Japanese ASMR 标签归档变更 page=${page.name}');
    await _loadJapaneseArchive(page);
  }

  Future<void> loadMore() async {
    if (isJapaneseAsmr) {
      await _loadMoreJapanese();
      return;
    }
    if (isLoading || isLoadingMore || !_hasNextPage) return;
    final sourceKey = selectedSource;
    final generation = _requestGeneration;
    final query = _queries[DiscoverHomePage.warehouse]!;
    final pageFilters = _pageFilters[DiscoverHomePage.warehouse]!;
    var requestedAsmrPage = _nextAsmrOnePage;
    var japaneseOffset = _nextJapaneseOffset;
    var requestedPages = 0;
    var receivedCount = 0;
    final stopwatch = Stopwatch()..start();
    isLoadingMore = true;
    error = null;
    _log(
      '信息流加载更多开始 source=$sourceKey '
      'offset=$japaneseOffset page=$requestedAsmrPage',
    );
    notifyListeners();
    try {
      late _DiscoverPage page;
      late List<SourceWork> matchingWorks;
      do {
        page = await _fetchPage(
          sourceKey: sourceKey,
          query: query,
          filters: pageFilters,
          asmrPage: requestedAsmrPage,
          japaneseOffset: japaneseOffset,
          hydrateCardThumbnails: false,
        );
        requestedPages++;
        receivedCount += page.items.length;
        if (!_isCurrentRequest(generation, sourceKey)) return;
        _nextAsmrOnePage = page.nextAsmrOnePage;
        _nextJapaneseOffset = page.nextJapaneseOffset;
        _hasNextPage = page.hasNextPage;
        requestedAsmrPage = _nextAsmrOnePage;
        japaneseOffset = _nextJapaneseOffset;
        matchingWorks = _filterWorks(page.items, sourceKey, pageFilters);
      } while (matchingWorks.isEmpty &&
          _hasNextPage &&
          _shouldContinueSearchingForMatches(sourceKey, pageFilters));

      final known = {
        for (final item in results) '${item.sourceKey}:${item.sourceId}',
      };
      final additions = matchingWorks
          .where((item) => known.add('${item.sourceKey}:${item.sourceId}'))
          .toList(growable: false);
      if (additions.isNotEmpty) {
        results = [...results, ...additions];
      }
      _scheduleCardHydration(
        additions,
        requestGeneration: generation,
        sourceKey: sourceKey,
      );
      _log(
        '信息流加载更多完成 source=$sourceKey pages=$requestedPages '
        'received=$receivedCount '
        'added=${additions.length} total=${results.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
    } catch (requestError) {
      if (_isCurrentRequest(generation, sourceKey)) {
        error = '加载更多作品失败，请稍后重试';
        _log(
          '信息流加载更多失败 source=$sourceKey '
          'pages=$requestedPages errorType=${requestError.runtimeType} '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
          level: DeveloperLogLevel.warning,
        );
      }
    } finally {
      if (_isCurrentRequest(generation, sourceKey)) {
        isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  JapaneseAsmrEntry? japaneseEntryFor(SourceWork card) =>
      _japaneseEntries[card.sourceId];

  Future<void> _loadJapaneseArchive(
    DiscoverHomePage page, {
    bool force = false,
  }) async {
    if (!isJapaneseAsmr || selectedHomePage != page) return;
    final catalog = japaneseAsmr;
    final generation = ++_requestGeneration;
    final uri = japaneseArchiveQueryFor(page).toUri();
    _clearJapaneseResults();
    isLoading = catalog != null;
    isLoadingMore = false;
    error = catalog == null ? 'Japanese ASMR 数据源暂不可用' : null;
    japaneseNotice = null;
    _japaneseCacheOnly = false;
    _japanesePaginationPaused = false;
    retryAction = () => _loadJapaneseArchive(page, force: true);
    notifyListeners();
    if (catalog == null) return;

    bool current() => _isCurrentRequest(generation, japaneseAsmrSourceKey);
    final cached = await catalog.readPage(uri);
    if (!current()) return;
    if (cached != null) {
      _acceptJapanesePage(uri, cached.value, replace: true);
      notifyListeners();
      unawaited(_prepareJapaneseCardTags(generation, allowNetwork: false));
    }
    try {
      final isFresh =
          cached != null &&
          DateTime.now().difference(cached.storedAt) <
              JapaneseAsmrCatalog.pageFreshness;
      if (force || cached == null || !isFresh) {
        final page = await catalog.refreshPage(uri);
        if (!current()) return;
        _acceptJapanesePage(uri, page, replace: true);
      }
    } catch (issue) {
      if (!current()) return;
      _useJapaneseCacheAfter(
        issue,
        uri,
        hasCache: cached != null || _japaneseCards.isNotEmpty,
      );
      if (_japaneseCards.isEmpty) error = japaneseNotice;
    } finally {
      if (current()) {
        isLoading = false;
        notifyListeners();
        if (_japaneseCards.isNotEmpty) {
          unawaited(
            _prepareJapaneseCardTags(
              generation,
              allowNetwork: !_japaneseCacheOnly,
            ),
          );
        }
      }
    }
  }

  Future<void> _loadMoreJapanese({Uri? retryPage}) async {
    if (!isJapaneseAsmr) return;
    final catalog = japaneseAsmr;
    final uri = retryPage ?? _japaneseNextPage;
    final force = retryPage != null;
    if (catalog == null ||
        uri == null ||
        (!force && !hasNextPage) ||
        isLoading ||
        isLoadingMore) {
      return;
    }
    final activePage = selectedHomePage;
    final generation = _requestGeneration;
    bool current() => _isCurrentRequest(generation, japaneseAsmrSourceKey);
    Future<void> acceptPage(JapaneseAsmrPage page) async {
      await catalog.prepareCardTags(
        allowNetwork: false,
        voiceActors: page.items.expand((entry) => entry.voiceActors),
        categories: page.items.expand((entry) => entry.categories),
        archiveTagTokens: page.items.expand((entry) => entry.archiveTagTokens),
      );
      if (current()) _acceptJapanesePage(uri, page);
    }

    isLoadingMore = true;
    error = null;
    notifyListeners();
    try {
      final cached = await catalog.readPage(uri);
      if (!current()) return;
      if (_japaneseCacheOnly && !force) {
        if (cached != null) {
          await acceptPage(cached.value);
        } else {
          _japanesePaginationPaused = true;
        }
        return;
      }
      try {
        final isFresh =
            !force &&
            cached != null &&
            DateTime.now().difference(cached.storedAt) <
                JapaneseAsmrCatalog.pageFreshness;
        final page = isFresh ? cached.value : await catalog.refreshPage(uri);
        if (!current()) return;
        if (uri == _japaneseNextPage ||
            (force && _japanesePages.containsKey(uri))) {
          await acceptPage(page);
          if (!current()) return;
        }
        if (force) {
          _japaneseCacheOnly = false;
          _japanesePaginationPaused = false;
          japaneseNotice = null;
          retryAction = () => _loadJapaneseArchive(activePage, force: true);
        }
      } catch (issue) {
        if (!current()) return;
        _useJapaneseCacheAfter(
          issue,
          uri,
          hasCache: _japaneseCards.isNotEmpty || cached != null,
        );
        retryAction = () => _loadMoreJapanese(retryPage: uri);
        if (uri == _japaneseNextPage) {
          if (cached != null) {
            await acceptPage(cached.value);
          } else {
            _japanesePaginationPaused = true;
            if (results.isEmpty) error = japaneseNotice;
          }
        }
      }
    } finally {
      if (current()) {
        isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  void _useJapaneseCacheAfter(Object issue, Uri uri, {required bool hasCache}) {
    _japaneseCacheOnly = true;
    final needsVerification = issue is JapaneseAsmrChallengeException;
    japaneseNotice = switch ((needsVerification, hasCache)) {
      (true, true) => '自动验证未完成，正在显示缓存。可点重试再次加载。',
      (true, false) => '自动验证未完成。可点重试再次加载。',
      (false, true) => '暂时无法刷新，正在显示缓存',
      (false, false) => '暂时无法加载 Japanese ASMR',
    };
  }

  void _acceptJapanesePage(
    Uri uri,
    JapaneseAsmrPage page, {
    bool replace = false,
  }) {
    if (replace) {
      _japaneseEntries.clear();
      _japaneseCards = const [];
      _japanesePages.clear();
      _japaneseFeedRootUri = uri;
    }
    final refreshingLoadedPage = _japanesePages.containsKey(uri);
    var next = japaneseAsmrNextArchivePage(uri, page.nextPage);
    _japanesePages[uri] = next == page.nextPage
        ? page
        : JapaneseAsmrPage(items: page.items, nextPage: next);
    Iterable<JapaneseAsmrEntry> entries = page.items;
    if (refreshingLoadedPage) {
      // Retain already displayed offline pages only if the new chain still
      // reaches them. Keep the ordinary append path incremental.
      _japaneseEntries.clear();
      _japaneseCards = const [];
      final reachable = <Uri>{};
      final loaded = <JapaneseAsmrPage>[];
      next = _japaneseFeedRootUri ?? japaneseAsmrHomeUri;
      while (next != null && !reachable.contains(next)) {
        final current = _japanesePages[next];
        if (current == null) break;
        reachable.add(next);
        loaded.add(current);
        next = current.nextPage;
      }
      _japanesePages.removeWhere((uri, _) => !reachable.contains(uri));
      entries = loaded.expand((page) => page.items);
    }
    final catalog = japaneseAsmr!;
    final existingRjs = {
      for (final card in _japaneseCards)
        if (card.rj.isNotEmpty) card.rj,
    };
    final additions = <SourceWork>[];
    for (final entry in entries) {
      if (_japaneseEntries.containsKey(entry.postId)) continue;
      _japaneseEntries[entry.postId] = entry;
      final card = catalog.cardFor(entry);
      if (card.rj.isEmpty || existingRjs.add(card.rj)) additions.add(card);
    }
    if (additions.isNotEmpty) {
      _japaneseCards = [..._japaneseCards, ...additions];
    }
    _japaneseNextPage = next != null && !_japanesePages.containsKey(next)
        ? next
        : null;
    _showJapaneseResults();
  }

  Future<void> _prepareJapaneseCardTags(
    int generation, {
    required bool allowNetwork,
  }) async {
    final catalog = japaneseAsmr!;
    final entries = _japaneseEntries.values.toList(growable: false);
    final voiceActors = entries.expand((entry) => entry.voiceActors).toList();
    final categories = entries.expand((entry) => entry.categories).toList();
    final archiveTagTokens = entries
        .expand((entry) => entry.archiveTagTokens)
        .toList(growable: false);
    if (allowNetwork) {
      await catalog.prepareCardTags(
        allowNetwork: false,
        voiceActors: voiceActors,
        categories: categories,
        archiveTagTokens: archiveTagTokens,
      );
      _applyPreparedJapaneseCardTags(generation, catalog);
    }
    await catalog.prepareCardTags(
      allowNetwork: allowNetwork,
      voiceActors: voiceActors,
      categories: categories,
      archiveTagTokens: archiveTagTokens,
    );
    _applyPreparedJapaneseCardTags(generation, catalog);
  }

  void _applyPreparedJapaneseCardTags(
    int generation,
    JapaneseAsmrCatalog catalog,
  ) {
    if (!_isCurrentRequest(generation, japaneseAsmrSourceKey)) return;
    var changed = false;
    final tagged = [
      for (final card in _japaneseCards)
        (() {
          final localized = catalog.cardFor(_japaneseEntries[card.sourceId]!);
          if (listEquals(card.tags, localized.tags) &&
              card.metadataJson == localized.metadataJson) {
            return card;
          }
          changed = true;
          return card.copyWith(
            tags: localized.tags,
            metadataJson: localized.metadataJson,
          );
        })(),
    ];
    if (!changed) return;
    _japaneseCards = tagged;
    _showJapaneseResults();
    notifyListeners();
  }

  void _showJapaneseResults() {
    final term = query.toLowerCase();
    final remoteSearch =
        term.isNotEmpty &&
        _japaneseFeedRootUri?.queryParameters['s']?.trim().isNotEmpty == true;
    if (remoteSearch) {
      // The source already applied its full-text search. Do not hide valid
      // server results by applying the old local card-only filter again.
      results = _japaneseCards;
      return;
    }
    results = term.isEmpty
        ? _japaneseCards
        : _japaneseCards
              .where(
                (card) =>
                    card.rj.toLowerCase().contains(term) ||
                    card.title.toLowerCase().contains(term) ||
                    card.tags.any((tag) => tag.toLowerCase().contains(term)) ||
                    WorkCardMetadata.fromSourceWork(card).voiceActors.any(
                      (voiceActor) => voiceActor.toLowerCase().contains(term),
                    ),
              )
              .toList(growable: false);
  }

  void _clearJapaneseResults() {
    _japaneseEntries.clear();
    _japaneseCards = const [];
    _japanesePages.clear();
    _japaneseFeedRootUri = null;
    _japaneseNextPage = null;
    _japanesePaginationPaused = false;
    _japaneseCacheOnly = false;
    results = const [];
  }

  _JapaneseSearchSnapshot _captureJapaneseSearchSnapshot(
    JapaneseAsmrBrowseQuery browseQuery,
  ) => _JapaneseSearchSnapshot(
    browseQuery: browseQuery,
    entries: Map<String, JapaneseAsmrEntry>.from(_japaneseEntries),
    cards: List<SourceWork>.unmodifiable(_japaneseCards),
    pages: Map<Uri, JapaneseAsmrPage>.from(_japanesePages),
    feedRootUri: _japaneseFeedRootUri,
    nextPage: _japaneseNextPage,
    cacheOnly: _japaneseCacheOnly,
    paginationPaused: _japanesePaginationPaused,
    notice: japaneseNotice,
    error: error,
    retryAction: retryAction,
  );

  void _restoreJapaneseSearchSnapshot(_JapaneseSearchSnapshot snapshot) {
    _japaneseEntries
      ..clear()
      ..addAll(snapshot.entries);
    _japaneseCards = snapshot.cards;
    _japanesePages
      ..clear()
      ..addAll(snapshot.pages);
    _japaneseFeedRootUri = snapshot.feedRootUri;
    _japaneseNextPage = snapshot.nextPage;
    _japaneseCacheOnly = snapshot.cacheOnly;
    _japanesePaginationPaused = snapshot.paginationPaused;
    japaneseNotice = snapshot.notice;
    error = snapshot.error;
    retryAction = snapshot.retryAction;
    isLoading = false;
    isLoadingMore = false;
    _showJapaneseResults();
  }

  Future<void> _loadFirstPage({bool useCache = false}) {
    final sourceKey = selectedSource;
    final query = _queries[DiscoverHomePage.warehouse]!;
    final pageFilters = _pageFilters[DiscoverHomePage.warehouse]!;
    final cacheKey = _firstPageCacheKey(
      sourceKey: sourceKey,
      query: query,
      filters: pageFilters,
    );
    final now = DateTime.now();
    final cached = _firstPageCache[cacheKey];
    if (useCache &&
        cached != null &&
        now.difference(cached.loadedAt) <= _requestCacheDuration) {
      results = cached.page.items;
      _nextAsmrOnePage = cached.page.nextAsmrOnePage;
      _nextJapaneseOffset = cached.page.nextJapaneseOffset;
      _hasNextPage = cached.page.hasNextPage;
      isLoading = false;
      isLoadingMore = false;
      error = null;
      retryAction = null;
      _log('信息流首屏缓存命中 source=$sourceKey works=${cached.page.items.length}');
      if (query.isEmpty) {
        _scheduleCardHydration(
          cached.page.items,
          requestGeneration: _requestGeneration,
          sourceKey: sourceKey,
          firstPageCacheKey: cacheKey,
        );
      }
      notifyListeners();
      return Future<void>.value();
    }
    final pending = _firstPageRequests[cacheKey];
    if (pending != null && pending.generation == _requestGeneration) {
      return pending.future;
    }

    final generation = ++_requestGeneration;
    late final _FirstPageRequest request;
    final future =
        _fetchFirstPage(
          sourceKey: sourceKey,
          query: query,
          pageFilters: pageFilters,
          cacheKey: cacheKey,
          generation: generation,
        ).whenComplete(() {
          if (identical(_firstPageRequests[cacheKey], request)) {
            _firstPageRequests.remove(cacheKey);
          }
        });
    request = _FirstPageRequest(generation, future);
    _firstPageRequests[cacheKey] = request;
    return future;
  }

  Future<void> _fetchFirstPage({
    required String sourceKey,
    required String query,
    required CatalogFilters pageFilters,
    required String cacheKey,
    required int generation,
  }) async {
    final stopwatch = Stopwatch()..start();
    final isSearch = query.isNotEmpty;
    _nextAsmrOnePage = 1;
    _nextJapaneseOffset = 0;
    _hasNextPage = true;
    isLoadingMore = false;
    isLoading = true;
    error = null;
    retryAction = () => _loadFirstPage();
    _log(
      '信息流首屏请求开始 source=$sourceKey search=$isSearch '
      'queryLength=${query.length} sort=${pageFilters.sort.apiKey}',
    );
    notifyListeners();
    try {
      var asmrPage = 1;
      var japaneseOffset = 0;
      final hydrateCardThumbnails =
          query.isNotEmpty ||
          (sourceKey == 'asmr-one' &&
              (pageFilters.hasSubtitle || pageFilters.translationOnly));
      late _DiscoverPage page;
      late List<SourceWork> matchingWorks;
      do {
        page = await _fetchPage(
          sourceKey: sourceKey,
          query: query,
          filters: pageFilters,
          asmrPage: asmrPage,
          japaneseOffset: japaneseOffset,
          hydrateCardThumbnails: hydrateCardThumbnails,
        );
        if (!_isCurrentRequest(generation, sourceKey)) return;
        _nextAsmrOnePage = page.nextAsmrOnePage;
        _nextJapaneseOffset = page.nextJapaneseOffset;
        _hasNextPage = page.hasNextPage;
        asmrPage = _nextAsmrOnePage;
        japaneseOffset = _nextJapaneseOffset;
        matchingWorks = _filterWorks(page.items, sourceKey, pageFilters);
      } while (matchingWorks.isEmpty &&
          _hasNextPage &&
          _shouldContinueSearchingForMatches(sourceKey, pageFilters));

      if (_isCurrentRequest(generation, sourceKey)) {
        results = matchingWorks;
        retryAction = null;
        _firstPageCache[cacheKey] = _CachedDiscoverPage(
          page: _DiscoverPage(
            items: matchingWorks,
            nextAsmrOnePage: _nextAsmrOnePage,
            nextJapaneseOffset: _nextJapaneseOffset,
            hasNextPage: _hasNextPage,
          ),
          loadedAt: DateTime.now(),
        );
        if (!hydrateCardThumbnails) {
          _scheduleCardHydration(
            matchingWorks,
            requestGeneration: generation,
            sourceKey: sourceKey,
            firstPageCacheKey: cacheKey,
          );
        }
        if (_firstPageCache.length > 12) {
          final oldestKey = _firstPageCache.entries
              .reduce(
                (first, second) =>
                    first.value.loadedAt.isBefore(second.value.loadedAt)
                    ? first
                    : second,
              )
              .key;
          _firstPageCache.remove(oldestKey);
        }
        _log(
          '信息流首屏请求完成 source=$sourceKey '
          'works=${matchingWorks.length} elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
      }
    } catch (requestError) {
      if (_isCurrentRequest(generation, sourceKey)) {
        error = isSearch ? '搜索失败，请检查网络后重试' : '获取信息流失败，请稍后重试';
        _log(
          '信息流首屏请求失败 source=$sourceKey '
          'errorType=${requestError.runtimeType} '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
          level: DeveloperLogLevel.warning,
        );
      }
    } finally {
      if (_isCurrentRequest(generation, sourceKey)) {
        isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadPopular({bool append = false}) async {
    if (append && (isLoadingPopularMore || !hasNextPopularPage)) return;
    _popularInitialized = true;
    final shelfGeneration = append ? _popularGeneration : ++_popularGeneration;
    final repository = asmrOneSource;
    final token = account?.token;
    final requestToken = token;
    final query = _queries[DiscoverHomePage.popular]!;
    final pageFilters = _pageFilters[DiscoverHomePage.popular]!;
    if (repository == null || token == null || token.isEmpty) {
      popularWorks = const [];
      isLoadingPopular = false;
      isLoadingPopularMore = false;
      hasNextPopularPage = false;
      _nextPopularPage = 1;
      popularError = '登录 ASMR.ONE 后可加载仓库热门作品';
      notifyListeners();
      return;
    }
    if (append) {
      isLoadingPopularMore = true;
    } else {
      _nextPopularPage = 1;
      hasNextPopularPage = true;
      isLoadingPopular = true;
      isLoadingPopularMore = false;
    }
    popularError = null;
    notifyListeners();
    try {
      final page = await repository.listPopularWorks(
        token,
        keyword: query,
        page: append ? _nextPopularPage : 1,
        subtitle: pageFilters.hasSubtitle,
      );
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _popularGeneration) {
        final known = {
          if (append)
            for (final work in popularWorks)
              '${work.sourceKey}:${work.sourceId}',
        };
        final additions = page.items
            .where((work) => known.add('${work.sourceKey}:${work.sourceId}'))
            .toList(growable: false);
        if (append) {
          popularWorks = [...popularWorks, ...additions];
        } else {
          popularWorks = additions;
        }
        _nextPopularPage = page.page + 1;
        hasNextPopularPage = page.hasNextPage;
        _scheduleRecommendationCardHydration(
          additions,
          page: DiscoverHomePage.popular,
          requestToken: requestToken,
          shelfGeneration: shelfGeneration,
        );
      }
    } catch (requestError) {
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _popularGeneration) {
        popularError = '仓库热门暂时无法加载';
        _log(
          '热门作品加载失败 errorType=${requestError.runtimeType}',
          level: DeveloperLogLevel.warning,
        );
      }
    } finally {
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _popularGeneration) {
        isLoadingPopular = false;
        isLoadingPopularMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadPersonalized({bool append = false}) async {
    if (append && (isLoadingPersonalizedMore || !hasNextPersonalizedPage)) {
      return;
    }
    _personalizedInitialized = true;
    final shelfGeneration = append
        ? _personalizedGeneration
        : ++_personalizedGeneration;
    final repository = asmrOneSource;
    final token = account?.token;
    final requestToken = token;
    final recommenderUuid = settings?.settings.recommenderUuid;
    final query = _queries[DiscoverHomePage.personalized]!;
    final pageFilters = _pageFilters[DiscoverHomePage.personalized]!;
    if (repository == null || token == null || token.isEmpty) {
      personalizedWorks = const [];
      isLoadingPersonalized = false;
      isLoadingPersonalizedMore = false;
      hasNextPersonalizedPage = false;
      _nextPersonalizedPage = 1;
      personalizedError = '登录 ASMR.ONE 后可加载个性化推荐';
      notifyListeners();
      return;
    }
    if (recommenderUuid == null || recommenderUuid.isEmpty) {
      personalizedWorks = const [];
      isLoadingPersonalized = false;
      isLoadingPersonalizedMore = false;
      hasNextPersonalizedPage = false;
      _nextPersonalizedPage = 1;
      personalizedError = '请先在设置中配置推荐器 ID';
      notifyListeners();
      return;
    }
    if (append) {
      isLoadingPersonalizedMore = true;
    } else {
      _nextPersonalizedPage = 1;
      hasNextPersonalizedPage = true;
      isLoadingPersonalized = true;
      isLoadingPersonalizedMore = false;
    }
    personalizedError = null;
    notifyListeners();
    try {
      final page = await repository.listPersonalizedRecommendations(
        token,
        recommenderUuid: recommenderUuid,
        keyword: query,
        page: append ? _nextPersonalizedPage : 1,
        subtitle: pageFilters.hasSubtitle,
      );
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _personalizedGeneration) {
        final known = {
          if (append)
            for (final work in personalizedWorks)
              '${work.sourceKey}:${work.sourceId}',
        };
        final additions = page.items
            .where((work) => known.add('${work.sourceKey}:${work.sourceId}'))
            .toList(growable: false);
        personalizedWorks = append
            ? [...personalizedWorks, ...additions]
            : additions;
        _nextPersonalizedPage = page.page + 1;
        hasNextPersonalizedPage = page.hasNextPage;
        _scheduleRecommendationCardHydration(
          additions,
          page: DiscoverHomePage.personalized,
          requestToken: requestToken,
          shelfGeneration: shelfGeneration,
        );
      }
    } catch (_) {
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _personalizedGeneration) {
        personalizedError = '个性化推荐暂时无法加载';
      }
    } finally {
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _personalizedGeneration) {
        isLoadingPersonalized = false;
        isLoadingPersonalizedMore = false;
        notifyListeners();
      }
    }
  }

  void _clearPopularShelf() {
    popularWorks = const [];
    isLoadingPopular = false;
    isLoadingPopularMore = false;
    hasNextPopularPage = false;
    _nextPopularPage = 1;
    popularError = null;
  }

  void _clearPersonalizedShelf() {
    personalizedWorks = const [];
    isLoadingPersonalized = false;
    isLoadingPersonalizedMore = false;
    hasNextPersonalizedPage = false;
    _nextPersonalizedPage = 1;
    personalizedError = null;
  }

  Future<_DiscoverPage> _fetchPage({
    required String sourceKey,
    required String query,
    required CatalogFilters filters,
    required int asmrPage,
    required int japaneseOffset,
    bool hydrateCardThumbnails = true,
  }) async {
    if (sourceKey == 'asmr-one') {
      final repository = _requireAsmrOneSource();
      final requestStopwatch = Stopwatch()..start();
      final page = query.isEmpty
          ? await repository.listPublicWorks(page: asmrPage, filters: filters)
          : await repository.search(
              account?.token,
              query,
              page: asmrPage,
              filters: filters,
            );
      requestStopwatch.stop();
      final hydrationStopwatch = Stopwatch()..start();
      final items = hydrateCardThumbnails
          ? await _hydrateCachedCardThumbnails(page.items)
          : page.items;
      hydrationStopwatch.stop();
      _log(
        'ASMR.ONE 分页处理 page=${page.page} count=${page.items.length} '
        'requestParseMs=${requestStopwatch.elapsedMilliseconds} '
        'cacheHydrationMs=${hydrationStopwatch.elapsedMilliseconds} '
        'cacheHydrationDeferred=${!hydrateCardThumbnails}',
      );
      return _DiscoverPage(
        items: items,
        nextAsmrOnePage: page.page + 1,
        nextJapaneseOffset: japaneseOffset,
        hasNextPage: page.hasNextPage,
      );
    }
    const pageSize = 20;
    final requestStopwatch = Stopwatch()..start();
    final page = await source.search(
      query,
      limit: pageSize,
      offset: japaneseOffset,
    );
    requestStopwatch.stop();
    final nextOffset = page.offset + page.limit;
    final hasNextPage = page.total == null
        ? page.items.length >= page.limit
        : nextOffset < page.total!;
    final hydrationStopwatch = Stopwatch()..start();
    final items = hydrateCardThumbnails
        ? await _hydrateCachedCardThumbnails(page.items)
        : page.items;
    hydrationStopwatch.stop();
    _log(
      'Eara 分页处理 offset=$japaneseOffset count=${page.items.length} '
      'requestParseMs=${requestStopwatch.elapsedMilliseconds} '
      'cacheHydrationMs=${hydrationStopwatch.elapsedMilliseconds} '
      'cacheHydrationDeferred=${!hydrateCardThumbnails}',
    );
    return _DiscoverPage(
      items: items,
      nextAsmrOnePage: asmrPage,
      nextJapaneseOffset: nextOffset,
      hasNextPage: hasNextPage,
    );
  }

  Future<void> _hydrateAndReplaceCachedCardThumbnails(
    List<SourceWork> items, {
    required int requestGeneration,
    required String sourceKey,
    String? firstPageCacheKey,
  }) async {
    if (items.isEmpty) return;
    final hydratedItems = await _hydrateCachedCardThumbnails(items);
    if (!_isCurrentRequest(requestGeneration, sourceKey)) return;
    final hydratedByKey = {
      for (final item in hydratedItems)
        '${item.sourceKey}:${item.sourceId}': item,
    };
    var changed = false;
    final nextResults = results
        .map((current) {
          final cached =
              hydratedByKey['${current.sourceKey}:${current.sourceId}'];
          if (cached == null || _sameCardData(current, cached)) return current;
          changed = true;
          return cached;
        })
        .toList(growable: false);
    if (changed) {
      results = nextResults;
    }
    if (firstPageCacheKey != null) {
      final firstPage = _firstPageCache[firstPageCacheKey];
      if (firstPage != null) {
        var cacheChanged = false;
        final cachedItems = firstPage.page.items
            .map((current) {
              final cached =
                  hydratedByKey['${current.sourceKey}:${current.sourceId}'];
              if (cached == null || _sameCardData(current, cached)) {
                return current;
              }
              cacheChanged = true;
              return cached;
            })
            .toList(growable: false);
        if (cacheChanged) {
          _firstPageCache[firstPageCacheKey] = _CachedDiscoverPage(
            page: _DiscoverPage(
              items: cachedItems,
              nextAsmrOnePage: firstPage.page.nextAsmrOnePage,
              nextJapaneseOffset: firstPage.page.nextJapaneseOffset,
              hasNextPage: firstPage.page.hasNextPage,
            ),
            loadedAt: firstPage.loadedAt,
          );
        }
      }
    }
    if (changed) notifyListeners();
  }

  void _scheduleCardHydration(
    List<SourceWork> items, {
    required int requestGeneration,
    required String sourceKey,
    String? firstPageCacheKey,
  }) {
    if (items.isEmpty) return;
    late final Future<void> hydration;
    hydration = _hydrateAndReplaceCachedCardThumbnails(
      items,
      requestGeneration: requestGeneration,
      sourceKey: sourceKey,
      firstPageCacheKey: firstPageCacheKey,
    ).whenComplete(() => _pendingCardHydrations.remove(hydration));
    _pendingCardHydrations.add(hydration);
    unawaited(hydration);
  }

  void _scheduleRecommendationCardHydration(
    List<SourceWork> items, {
    required DiscoverHomePage page,
    required String? requestToken,
    required int shelfGeneration,
  }) {
    if (items.isEmpty) return;
    late final Future<void> hydration;
    hydration = _hydrateCachedCardThumbnails(items)
        .then((hydratedItems) {
          final isCurrentPage = switch (page) {
            DiscoverHomePage.popular => shelfGeneration == _popularGeneration,
            DiscoverHomePage.personalized =>
              shelfGeneration == _personalizedGeneration,
            DiscoverHomePage.warehouse => false,
          };
          if (!_isCurrentShelfRequest(requestToken) || !isCurrentPage) {
            return;
          }
          final hydratedByKey = {
            for (final item in hydratedItems)
              '${item.sourceKey}:${item.sourceId}': item,
          };
          final currentWorks = switch (page) {
            DiscoverHomePage.popular => popularWorks,
            DiscoverHomePage.personalized => personalizedWorks,
            DiscoverHomePage.warehouse => const <SourceWork>[],
          };
          var changed = false;
          final nextWorks = currentWorks
              .map((current) {
                final cached =
                    hydratedByKey['${current.sourceKey}:${current.sourceId}'];
                if (cached == null || _sameCardData(current, cached)) {
                  return current;
                }
                changed = true;
                return cached;
              })
              .toList(growable: false);
          if (!changed) return;
          switch (page) {
            case DiscoverHomePage.popular:
              popularWorks = nextWorks;
            case DiscoverHomePage.personalized:
              personalizedWorks = nextWorks;
            case DiscoverHomePage.warehouse:
              return;
          }
          notifyListeners();
        })
        .whenComplete(() => _pendingCardHydrations.remove(hydration));
    _pendingCardHydrations.add(hydration);
    unawaited(hydration);
  }

  Future<void> waitForPendingCardHydrations() async {
    while (_pendingCardHydrations.isNotEmpty) {
      await Future.wait(_pendingCardHydrations.toList(growable: false));
    }
  }

  bool _sameCardData(SourceWork first, SourceWork second) =>
      first.rj == second.rj &&
      first.title == second.title &&
      first.coverUrl == second.coverUrl &&
      first.thumbnailCoverUrl == second.thumbnailCoverUrl &&
      first.thumbnailBytes == second.thumbnailBytes &&
      first.pageUrl == second.pageUrl &&
      first.metadataJson == second.metadataJson &&
      listEquals(first.tags, second.tags) &&
      first.duration == second.duration;

  List<SourceWork> _filterWorks(
    List<SourceWork> items,
    String sourceKey,
    CatalogFilters filters,
  ) {
    if (sourceKey == 'asmr-one' && filters.hasSubtitle) {
      return items
          .where(
            (work) =>
                WorkCardMetadata.fromSourceWork(work)
                    .valueFor(CardTagCategory.subtitle) !=
                null,
          )
          .toList(growable: false);
    }
    if (sourceKey == 'asmr-one' && filters.translationOnly) {
      return items
          .where((work) => WorkCardMetadata.fromSourceWork(work).isTranslation)
          .toList(growable: false);
    }
    return items;
  }

  bool _shouldContinueSearchingForMatches(
    String sourceKey,
    CatalogFilters filters,
  ) => sourceKey == 'asmr-one' && filters.translationOnly;

  void selectSource(String sourceKey) {
    if (selectedSource == sourceKey) return;
    _log('作品来源切换 from=$selectedSource to=$sourceKey');
    selectedSource = sourceKey;
    selectedHomePage = DiscoverHomePage.warehouse;
    _searchReturnSnapshots.clear();
    ++_requestGeneration;
    _queries[DiscoverHomePage.warehouse] = '';
    _japaneseArchiveQueries.updateAll((_, value) => value.withKeyword(''));
    results = const [];
    _clearJapaneseResults();
    _japaneseSearchSnapshots.clear();
    japaneseNotice = null;
    popularError = null;
    personalizedError = null;
    error = null;
    retryAction = null;
    _hasNextPage = true;
    isLoadingMore = false;
    notifyListeners();
    loadFeed();
  }

  _SearchReturnSnapshot? _captureSearchReturnSnapshot(DiscoverHomePage page) {
    switch (page) {
      case DiscoverHomePage.warehouse:
        if (results.isEmpty) return null;
        return _SearchReturnSnapshot(
          sourceKey: selectedSource,
          works: results,
          nextPage: _nextAsmrOnePage,
          nextOffset: _nextJapaneseOffset,
          hasNextPage: _hasNextPage,
          error: error,
        );
      case DiscoverHomePage.popular:
        if (popularWorks.isEmpty) return null;
        return _SearchReturnSnapshot(
          sourceKey: selectedSource,
          works: popularWorks,
          nextPage: _nextPopularPage,
          hasNextPage: hasNextPopularPage,
          error: popularError,
        );
      case DiscoverHomePage.personalized:
        if (personalizedWorks.isEmpty) return null;
        return _SearchReturnSnapshot(
          sourceKey: selectedSource,
          works: personalizedWorks,
          nextPage: _nextPersonalizedPage,
          hasNextPage: hasNextPersonalizedPage,
          error: personalizedError,
        );
    }
  }

  void _restoreSearchReturnSnapshot(
    DiscoverHomePage page,
    _SearchReturnSnapshot snapshot,
  ) {
    switch (page) {
      case DiscoverHomePage.warehouse:
        _requestGeneration++;
        results = snapshot.works;
        _nextAsmrOnePage = snapshot.nextPage;
        _nextJapaneseOffset = snapshot.nextOffset;
        _hasNextPage = snapshot.hasNextPage;
        isLoading = false;
        isLoadingMore = false;
        error = snapshot.error;
        retryAction = null;
      case DiscoverHomePage.popular:
        _popularGeneration++;
        popularWorks = snapshot.works;
        _nextPopularPage = snapshot.nextPage;
        hasNextPopularPage = snapshot.hasNextPage;
        isLoadingPopular = false;
        isLoadingPopularMore = false;
        popularError = snapshot.error;
      case DiscoverHomePage.personalized:
        _personalizedGeneration++;
        personalizedWorks = snapshot.works;
        _nextPersonalizedPage = snapshot.nextPage;
        hasNextPersonalizedPage = snapshot.hasNextPage;
        isLoadingPersonalized = false;
        isLoadingPersonalizedMore = false;
        personalizedError = snapshot.error;
    }
  }

  AsmrOneRepository _requireAsmrOneSource() {
    final repository = asmrOneSource;
    if (repository == null) {
      throw StateError('ASMR.ONE source is unavailable');
    }
    return repository;
  }

  bool _isCurrentRequest(int generation, String sourceKey) =>
      generation == _requestGeneration && sourceKey == selectedSource;

  bool _isCurrentShelfRequest(String? token) =>
      !_disposed && account?.token == token;

  @override
  void dispose() {
    _disposed = true;
    _requestGeneration++;
    _popularGeneration++;
    _personalizedGeneration++;
    while (_earaDurationQueue.isNotEmpty) {
      final request = _earaDurationQueue.removeFirst();
      _earaDurationRequests.remove(request.key);
      if (!request.completion.isCompleted) request.completion.complete();
    }
    while (_japaneseDurationQueue.isNotEmpty) {
      final request = _japaneseDurationQueue.removeFirst();
      _japaneseDurationRequests.remove(request.key);
      if (!request.completion.isCompleted) request.completion.complete();
    }
    account?.removeListener(_onAccountChanged);
    settings?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  Future<void> importWork(SourceWork result) async {
    if (result.sourceKey == japaneseAsmrSourceKey) return;
    importing.add(result.rj);
    error = null;
    retryAction = () => importWork(result);
    notifyListeners();
    try {
      final token = account?.token;
      final tracks = result.sourceKey == 'asmr-one'
          ? await asmrOneSource!.getTracks(token, result.sourceId)
          : await source.getTracks(result.rj);
      final detailed = result.sourceKey == 'asmr-one'
          ? await asmrOneSource!.getWork(token, result.sourceId, tracks: tracks)
          : result.copyWith(tracks: tracks);
      await works.upsertSourceWork(detailed);
      imported.add(result.rj);
      retryAction = null;
    } catch (requestError) {
      error = '导入失败，请检查网络后重试';
      _log(
        '作品导入失败 source=${result.sourceKey} '
        'sourceId=${result.sourceId} errorType=${requestError.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
    } finally {
      importing.remove(result.rj);
      notifyListeners();
    }
  }

  Future<SourceWork> openWork(SourceWork result) {
    if (result.sourceKey == japaneseAsmrSourceKey) {
      return Future.value(result);
    }
    final cacheKey = [
      result.sourceKey,
      result.sourceId,
      if (result.sourceKey == 'asmr-one') asmrOneSource?.baseUri,
      if (result.sourceKey == 'asmr-one') account?.token,
    ].join('|');
    final now = DateTime.now();
    final cached = _openWorkCache[cacheKey];
    if (cached != null &&
        now.difference(cached.loadedAt) <= _requestCacheDuration) {
      return Future<SourceWork>.value(cached.work);
    }
    final pending = _openWorkRequests[cacheKey];
    if (pending != null) return pending;

    late final Future<SourceWork> request;
    request = _fetchOpenWork(result)
        .then((work) {
          _openWorkCache[cacheKey] = _CachedSourceWork(
            work: work,
            loadedAt: DateTime.now(),
          );
          if (_openWorkCache.length > 12) {
            final oldestKey = _openWorkCache.entries
                .reduce(
                  (first, second) =>
                      first.value.loadedAt.isBefore(second.value.loadedAt)
                      ? first
                      : second,
                )
                .key;
            _openWorkCache.remove(oldestKey);
          }
          return work;
        })
        .whenComplete(() {
          if (identical(_openWorkRequests[cacheKey], request)) {
            _openWorkRequests.remove(cacheKey);
          }
        });
    _openWorkRequests[cacheKey] = request;
    return request;
  }

  Future<SourceWork?> findAsmrOneWorkByRj(String rjInput) async {
    final rj = normalizeRj(rjInput);
    final repository = asmrOneSource;
    if (repository == null) return null;

    final cachedMatches =
        (await works.getWorkSummary(rj))?.sourceWorks
            .where((work) => work.sourceKey == 'asmr-one' && work.rj == rj)
            .toList(growable: false) ??
        const <SourceWork>[];
    if (cachedMatches.length > 1) {
      _log(
        '跨来源 ASMR.ONE 本地 RJ 匹配存在歧义 rj=$rj '
        'sourceIds=${cachedMatches.map((work) => work.sourceId).join(',')}',
        level: DeveloperLogLevel.warning,
      );
      return null;
    }
    final cached = cachedMatches.isEmpty ? null : cachedMatches.single;
    if (cached != null) {
      if (cached.tracks.isNotEmpty) return cached;
      final cachedTracks = await works.getSourceTracks(
        cached.sourceKey,
        cached.sourceId,
      );
      if (cachedTracks.isNotEmpty) return cached.copyWith(tracks: cachedTracks);
      try {
        return await openWork(cached);
      } on Object catch (error) {
        _log(
          '跨来源命中本地 ASMR.ONE 作品但详情刷新失败 rj=$rj '
          'errorType=${error.runtimeType}',
          level: DeveloperLogLevel.warning,
        );
        return cached;
      }
    }

    try {
      final page = await repository.search(account?.token, rj, pageSize: 50);
      final matches = <String, SourceWork>{
        for (final work in page.items)
          if (work.sourceKey == 'asmr-one' &&
              work.rj == rj &&
              work.sourceId.isNotEmpty)
            work.sourceId: work,
      };
      if (matches.length != 1) {
        _log(
          '跨来源 ASMR.ONE RJ 搜索结束 rj=$rj exactMatches=${matches.length}',
          level: matches.length > 1
              ? DeveloperLogLevel.warning
              : DeveloperLogLevel.info,
        );
        return null;
      }

      final match = matches.values.single;
      try {
        return await openWork(match);
      } on Object catch (error) {
        await works.upsertSourceWork(match);
        _log(
          '跨来源命中 ASMR.ONE 作品但曲目加载失败 rj=$rj '
          'sourceId=${match.sourceId} errorType=${error.runtimeType}',
          level: DeveloperLogLevel.warning,
        );
        return match;
      }
    } on Object catch (error) {
      _log(
        '跨来源 ASMR.ONE RJ 搜索失败 rj=$rj '
        'errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      rethrow;
    }
  }

  Future<SourceWork> _fetchOpenWork(SourceWork result) async {
    final stopwatch = Stopwatch()..start();
    _log(
      '作品详情请求开始 source=${result.sourceKey} '
      'sourceId=${result.sourceId} rj=${result.rj}',
    );
    importing.add(result.rj);
    error = null;
    notifyListeners();
    try {
      late final SourceWork detailed;
      final remoteStopwatch = Stopwatch()..start();
      if (result.sourceKey == 'asmr-one') {
        final repository = asmrOneSource!;
        final token = account?.token;
        final details = await Future.wait<Object>([
          repository.getTracks(token, result.sourceId),
          repository.getWork(token, result.sourceId),
        ]);
        final tracks = details[0] as List<TrackNode>;
        final metadata = details[1] as SourceWork;
        detailed = metadata.copyWith(tracks: tracks);
      } else {
        final tracks = await source.getTracks(result.rj);
        detailed = result.copyWith(tracks: tracks);
      }
      remoteStopwatch.stop();
      final persistStopwatch = Stopwatch()..start();
      await works.upsertSourceWork(detailed);
      persistStopwatch.stop();
      imported.add(result.rj);
      _log(
        '作品详情请求完成 source=${result.sourceKey} '
        'sourceId=${result.sourceId} tracks=${detailed.tracks.length} '
        'requestParseMs=${remoteStopwatch.elapsedMilliseconds} '
        'persistMs=${persistStopwatch.elapsedMilliseconds} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return detailed;
    } catch (requestError) {
      _log(
        '作品详情请求失败 source=${result.sourceKey} '
        'sourceId=${result.sourceId} errorType=${requestError.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
      );
      rethrow;
    } finally {
      importing.remove(result.rj);
      notifyListeners();
    }
  }

  String _firstPageCacheKey({
    required String sourceKey,
    required String query,
    required CatalogFilters filters,
  }) => [
    sourceKey,
    if (sourceKey == 'eara') source.backendBaseUri,
    if (sourceKey == 'asmr-one') asmrOneSource?.baseUri,
    query,
    filters.sort.apiKey,
    filters.direction.apiKey,
    filters.hasSubtitle,
    filters.translationOnly,
    filters.randomSeed,
    account?.token,
  ].join('|');

  void _log(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
  }) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(logs.record(message, level: level).catchError((_) {}));
  }
}

class _DiscoverPage {
  const _DiscoverPage({
    required this.items,
    required this.nextAsmrOnePage,
    required this.nextJapaneseOffset,
    required this.hasNextPage,
  });

  final List<SourceWork> items;
  final int nextAsmrOnePage;
  final int nextJapaneseOffset;
  final bool hasNextPage;
}

class _EaraDurationRequest {
  const _EaraDurationRequest({
    required this.key,
    required this.work,
    required this.completion,
  });

  final String key;
  final SourceWork work;
  final Completer<void> completion;
}

class _JapaneseDurationRequest {
  const _JapaneseDurationRequest({
    required this.key,
    required this.work,
    required this.archive,
    required this.feedGeneration,
    required this.completion,
  });

  final String key;
  final SourceWork work;
  final JapaneseAsmrEntry archive;
  final int feedGeneration;
  final Completer<void> completion;
}

class _CachedDiscoverPage {
  const _CachedDiscoverPage({required this.page, required this.loadedAt});

  final _DiscoverPage page;
  final DateTime loadedAt;
}

class _SearchReturnSnapshot {
  const _SearchReturnSnapshot({
    required this.sourceKey,
    required this.works,
    required this.nextPage,
    this.nextOffset = 0,
    required this.hasNextPage,
    this.error,
  });

  final String sourceKey;
  final List<SourceWork> works;
  final int nextPage;
  final int nextOffset;
  final bool hasNextPage;
  final String? error;
}

class _JapaneseSearchSnapshot {
  const _JapaneseSearchSnapshot({
    required this.browseQuery,
    required this.entries,
    required this.cards,
    required this.pages,
    required this.feedRootUri,
    required this.nextPage,
    required this.cacheOnly,
    required this.paginationPaused,
    required this.notice,
    required this.error,
    required this.retryAction,
  });

  final JapaneseAsmrBrowseQuery browseQuery;
  final Map<String, JapaneseAsmrEntry> entries;
  final List<SourceWork> cards;
  final Map<Uri, JapaneseAsmrPage> pages;
  final Uri? feedRootUri;
  final Uri? nextPage;
  final bool cacheOnly;
  final bool paginationPaused;
  final String? notice;
  final String? error;
  final Future<void> Function()? retryAction;
}

class _FirstPageRequest {
  const _FirstPageRequest(this.generation, this.future);

  final int generation;
  final Future<void> future;
}

class _CachedSourceWork {
  const _CachedSourceWork({required this.work, required this.loadedAt});

  final SourceWork work;
  final DateTime loadedAt;
}
