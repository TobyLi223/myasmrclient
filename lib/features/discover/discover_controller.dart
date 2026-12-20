import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/local/work_repository.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../data/remote/eara_repository.dart';
import '../account/asmr_one_account_controller.dart';
import '../../domain/source_work.dart';
import '../../domain/catalog_filters.dart';
import '../../domain/rj_number.dart';
import '../../domain/work_card_metadata.dart';
import '../settings/app_settings_controller.dart';

enum DiscoverHomePage { warehouse, popular, personalized }

class DiscoverController extends ChangeNotifier {
  DiscoverController({
    required this.source,
    required this.works,
    this.asmrOneSource,
    this.account,
    this.settings,
    this.localSubtitleRjs = const {},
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
  final AsmrOneAccountController? account;
  final AppSettingsController? settings;
  final Set<String> localSubtitleRjs;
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
  final Map<DiscoverHomePage, CatalogFilters> _pageFilters = {
    for (final page in DiscoverHomePage.values) page: const CatalogFilters(),
  };
  bool _popularInitialized = false;
  bool _personalizedInitialized = false;
  int _nextAsmrOnePage = 1;
  int _nextJapaneseOffset = 0;
  bool _hasNextPage = true;
  bool isLoadingMore = false;
  bool get hasNextPage => _hasNextPage;
  String get query => _queries[selectedHomePage] ?? '';
  CatalogFilters get filters =>
      _pageFilters[selectedHomePage] ?? const CatalogFilters();

  void _onAccountChanged() {
    final token = account?.token;
    if (token == _lastAccountToken) return;
    _lastAccountToken = token;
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
      _refreshPopular();
    }
    if (personalizedChanged) {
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
    _queries[DiscoverHomePage.warehouse] = '';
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
    await _loadFirstPage();
  }

  Future<void> selectHomePage(DiscoverHomePage page) async {
    if (selectedHomePage == page) return;
    selectedHomePage = page;
    notifyListeners();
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

  Future<void> refreshHomePage(DiscoverHomePage page) async {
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
    _queries[selectedHomePage] = query.trim();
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

  Future<void> setFilters(CatalogFilters value) async {
    _pageFilters[selectedHomePage] = value;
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

  Future<void> loadMore() async {
    if (isLoading || isLoadingMore || !_hasNextPage) return;
    final sourceKey = selectedSource;
    final generation = _requestGeneration;
    final query = _queries[DiscoverHomePage.warehouse]!;
    final pageFilters = _pageFilters[DiscoverHomePage.warehouse]!;
    var requestedAsmrPage = _nextAsmrOnePage;
    var japaneseOffset = _nextJapaneseOffset;
    isLoadingMore = true;
    error = null;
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
        );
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
      results = [
        ...results,
        ...matchingWorks.where(
          (item) => known.add('${item.sourceKey}:${item.sourceId}'),
        ),
      ];
    } catch (_) {
      if (_isCurrentRequest(generation, sourceKey)) {
        error = '加载更多作品失败，请稍后重试';
      }
    } finally {
      if (_isCurrentRequest(generation, sourceKey)) {
        isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadFirstPage() async {
    final sourceKey = selectedSource;
    final query = _queries[DiscoverHomePage.warehouse]!;
    final pageFilters = _pageFilters[DiscoverHomePage.warehouse]!;
    final isSearch = query.isNotEmpty;
    final generation = ++_requestGeneration;
    _nextAsmrOnePage = 1;
    _nextJapaneseOffset = 0;
    _hasNextPage = true;
    isLoadingMore = false;
    isLoading = true;
    error = null;
    retryAction = () => _loadFirstPage();
    notifyListeners();
    try {
      var asmrPage = 1;
      var japaneseOffset = 0;
      late _DiscoverPage page;
      late List<SourceWork> matchingWorks;
      do {
        page = await _fetchPage(
          sourceKey: sourceKey,
          query: query,
          filters: pageFilters,
          asmrPage: asmrPage,
          japaneseOffset: japaneseOffset,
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
      }
    } catch (_) {
      if (_isCurrentRequest(generation, sourceKey)) {
        error = isSearch ? '搜索失败，请检查网络后重试' : '获取信息流失败，请稍后重试';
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
    final shelfGeneration = ++_popularGeneration;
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
        localSubtitledWorks: localSubtitleRjs.toList()..sort(),
      );
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _popularGeneration) {
        if (append) {
          final known = {
            for (final work in popularWorks)
              '${work.sourceKey}:${work.sourceId}',
          };
          popularWorks = [
            ...popularWorks,
            ...page.items.where(
              (work) => known.add('${work.sourceKey}:${work.sourceId}'),
            ),
          ];
        } else {
          popularWorks = page.items;
        }
        _nextPopularPage = page.page + 1;
        hasNextPopularPage = page.hasNextPage;
      }
    } catch (_) {
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _popularGeneration) {
        popularError = '仓库热门暂时无法加载';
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
    final shelfGeneration = ++_personalizedGeneration;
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
        localSubtitledWorks: localSubtitleRjs.toList()..sort(),
      );
      if (_isCurrentShelfRequest(requestToken) &&
          shelfGeneration == _personalizedGeneration) {
        personalizedWorks = append
            ? [...personalizedWorks, ...page.items]
            : page.items;
        _nextPersonalizedPage = page.page + 1;
        hasNextPersonalizedPage = page.hasNextPage;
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
  }) async {
    if (sourceKey == 'asmr-one') {
      final repository = _requireAsmrOneSource();
      final page = query.isEmpty
          ? await repository.listPublicWorks(page: asmrPage, filters: filters)
          : await repository.search(
              account?.token,
              query,
              page: asmrPage,
              filters: filters,
            );
      return _DiscoverPage(
        items: page.items,
        nextAsmrOnePage: page.page + 1,
        nextJapaneseOffset: japaneseOffset,
        hasNextPage: page.hasNextPage,
      );
    }
    const pageSize = 20;
    final page = await source.search(
      query,
      limit: pageSize,
      offset: japaneseOffset,
    );
    final nextOffset = page.offset + page.limit;
    final hasNextPage = page.total == null
        ? page.items.length >= page.limit
        : nextOffset < page.total!;
    return _DiscoverPage(
      items: page.items,
      nextAsmrOnePage: asmrPage,
      nextJapaneseOffset: nextOffset,
      hasNextPage: hasNextPage,
    );
  }

  List<SourceWork> _filterWorks(
    List<SourceWork> items,
    String sourceKey,
    CatalogFilters filters,
  ) {
    if (sourceKey == 'eara' && filters.hasSubtitle) {
      return items
          .where((work) => _hasLocalSubtitle(work.rj))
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
  ) => sourceKey == 'eara'
      ? filters.hasSubtitle
      : sourceKey == 'asmr-one' && filters.translationOnly;

  bool _hasLocalSubtitle(String rj) {
    try {
      return localSubtitleRjs.contains(normalizeRj(rj));
    } on FormatException {
      return false;
    }
  }

  void selectSource(String sourceKey) {
    if (selectedSource == sourceKey) return;
    selectedSource = sourceKey;
    ++_requestGeneration;
    _queries[DiscoverHomePage.warehouse] = '';
    results = const [];
    popularError = null;
    personalizedError = null;
    error = null;
    retryAction = null;
    _hasNextPage = true;
    isLoadingMore = false;
    notifyListeners();
    loadFeed();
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
    account?.removeListener(_onAccountChanged);
    settings?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  Future<void> importWork(SourceWork result) async {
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
    } catch (_) {
      error = '导入失败，请检查网络后重试';
    } finally {
      importing.remove(result.rj);
      notifyListeners();
    }
  }

  Future<SourceWork> openWork(SourceWork result) async {
    importing.add(result.rj);
    error = null;
    notifyListeners();
    try {
      final tracks = result.sourceKey == 'asmr-one'
          ? await asmrOneSource!.getTracks(account?.token, result.sourceId)
          : await source.getTracks(result.rj);
      final detailed = result.sourceKey == 'asmr-one'
          ? await asmrOneSource!.getWork(
              account?.token,
              result.sourceId,
              tracks: tracks,
            )
          : result.copyWith(tracks: tracks);
      await works.upsertSourceWork(detailed);
      imported.add(result.rj);
      return detailed;
    } finally {
      importing.remove(result.rj);
      notifyListeners();
    }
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
