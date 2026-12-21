import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/card_tag_category.dart';
import '../../domain/catalog_filters.dart';
import '../../domain/content_language_filter.dart';
import '../../domain/global_keyword_filter.dart';
import '../../domain/source_work.dart';
import '../../domain/work.dart';
import '../../domain/work_card_metadata.dart';
import '../../app/route_names.dart';
import '../account/asmr_one_account_controller.dart';
import '../library/library_controller.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/app_settings_controller.dart';
import '../work/work_detail_screen.dart';
import '../media/media_file_service.dart';
import '../../widgets/glass_surface.dart';
import 'discover_controller.dart';
import 'work_card.dart';

const double _homeHeaderExtent = 82;
const double _homeSearchExtent = 44;

bool _sameCatalogFilters(CatalogFilters first, CatalogFilters second) =>
    first.sort == second.sort &&
    first.direction == second.direction &&
    first.hasSubtitle == second.hasSubtitle &&
    first.translationOnly == second.translationOnly &&
    first.randomSeed == second.randomSeed;

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    this.controller,
    this.account,
    this.library,
    this.playback,
    this.mediaHeaders,
    this.settings,
    this.isFeedPage = true,
  });

  final DiscoverController? controller;
  final AsmrOneAccountController? account;
  final LibraryController? library;
  final PlaybackController? playback;
  final MediaHeadersLoader? mediaHeaders;
  final AppSettingsController? settings;

  /// Kept for callers from older widget tests; home is now the only discovery
  /// surface, so both feed and search use this same screen.
  final bool isFeedPage;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _query = TextEditingController();
  final _searchFocusNode = FocusNode();
  late final PageController _pageController;
  String? _observedSourceKey;
  bool _editingQuery = false;
  bool _homeTabsVisible = true;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: widget.controller?.selectedHomePage.index ?? 0,
    );
    _observedSourceKey = widget.controller?.selectedSource;
    widget.controller?.addListener(_onControllerChanged);
    widget.controller?.loadFeed();
  }

  @override
  void didUpdateWidget(covariant DiscoverScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
      _observedSourceKey = widget.controller?.selectedSource;
      _editingQuery = false;
      if (widget.controller != null && _pageController.hasClients) {
        _pageController.jumpToPage(widget.controller!.selectedHomePage.index);
      }
      widget.controller?.loadFeed();
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerChanged);
    _query.dispose();
    _searchFocusNode.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final controller = widget.controller;
    if (controller == null || controller.selectedSource == _observedSourceKey) {
      return;
    }
    _observedSourceKey = controller.selectedSource;
    _editingQuery = false;
    _query.clear();
    if (_pageController.hasClients &&
        _pageController.page != controller.selectedHomePage.index) {
      _pageController.jumpToPage(controller.selectedHomePage.index);
    }
  }

  void _submitSearch(String query) {
    final normalized = query.trim();
    final controller = widget.controller;
    if (controller == null) return;
    _editingQuery = false;
    controller.search(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const Center(child: Text('信息流暂不可用'));
    }

    return AnimatedBuilder(
      animation: Listenable.merge([
        controller,
        if (widget.settings != null) widget.settings!,
        if (widget.playback != null) widget.playback!,
      ]),
      builder: (context, _) {
        if (!_editingQuery && _query.text != controller.query) {
          _query.value = TextEditingValue(
            text: controller.query,
            selection: TextSelection.collapsed(offset: controller.query.length),
          );
        }
        final settings = widget.settings?.settings;
        final categoryOrder =
            settings?.cardTagOrder ?? CardTagCategory.defaults;
        final visibleCategories =
            settings?.visibleCardTags ?? CardTagCategory.defaults.toSet();
        final isLandscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final minimumCardWidth = isLandscape
            ? settings?.cardMinWidthLandscape ?? 360
            : settings?.cardMinWidth ?? 170;
        final globalFilter = GlobalKeywordFilter.parse(
          settings?.globalFilterText ?? '',
        );
        final contentLanguage = settings?.contentLanguage ?? 'all';
        bool passesGlobalFilter(SourceWork work) {
          final metadata = WorkCardMetadata.fromSourceWork(work);
          return globalFilter.matches(
            title: work.title,
            rj: work.rj,
            tags: work.tags,
            voiceActors:
                metadata.valueFor(CardTagCategory.voiceActors)?.split(',') ??
                const [],
            circles:
                metadata.valueFor(CardTagCategory.circle)?.split(',') ??
                const [],
          );
        }

        bool passesContentLanguage(SourceWork work) =>
            ContentLanguageFilter.matches(
              choice: contentLanguage,
              metadata: WorkCardMetadata.fromSourceWork(work),
            );

        final visibleWorks = controller.results
            .where(
              (work) => passesGlobalFilter(work) && passesContentLanguage(work),
            )
            .toList(growable: false);
        final visiblePopularWorks = controller.popularWorks
            .where(
              (work) => passesGlobalFilter(work) && passesContentLanguage(work),
            )
            .toList(growable: false);
        final visiblePersonalizedWorks = controller.personalizedWorks
            .where(
              (work) => passesGlobalFilter(work) && passesContentLanguage(work),
            )
            .toList(growable: false);
        final showHomeTabs = controller.selectedSource != 'eara';
        final homePages = [
          _buildHomeFeedPage(
            page: DiscoverHomePage.warehouse,
            works: visibleWorks,
            controller: controller,
            settings: settings,
            categoryOrder: categoryOrder,
            visibleCategories: visibleCategories,
            minimumCardWidth: minimumCardWidth,
            globalFilterHidesAll:
                controller.results.isNotEmpty && visibleWorks.isEmpty,
          ),
          if (showHomeTabs)
            _buildRecommendationPage(
              page: DiscoverHomePage.popular,
              works: visiblePopularWorks,
              settings: settings,
              categoryOrder: categoryOrder,
              visibleCategories: visibleCategories,
              enabled: settings?.showWeeklyPopular ?? true,
              loading: controller.isLoadingPopular,
              loadingMore: controller.isLoadingPopularMore,
              hasNextPage: controller.hasNextPopularPage,
              error: controller.popularError,
              controller: controller,
            ),
          if (showHomeTabs)
            _buildRecommendationPage(
              page: DiscoverHomePage.personalized,
              works: visiblePersonalizedWorks,
              settings: settings,
              categoryOrder: categoryOrder,
              visibleCategories: visibleCategories,
              enabled: settings?.showPersonalizedRecommendations ?? true,
              loading: controller.isLoadingPersonalized,
              loadingMore: controller.isLoadingPersonalizedMore,
              hasNextPage: controller.hasNextPersonalizedPage,
              error: controller.personalizedError,
              controller: controller,
            ),
        ];
        final safeAreaTop = MediaQuery.paddingOf(context).top;
        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: PageView(
                  key: const ValueKey('home-pages'),
                  controller: _pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: (index) {
                    _editingQuery = false;
                    _setHomeTabsVisible(true);
                    unawaited(
                      controller.selectHomePage(DiscoverHomePage.values[index]),
                    );
                  },
                  children: homePages,
                ),
              ),
              Positioned(
                top: safeAreaTop,
                left: 0,
                right: 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          key: const ValueKey('home-search-touch-target'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _searchFocusNode.requestFocus,
                          child: SizedBox(
                            height: 44,
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: GlassSurface(
                                key: const ValueKey('home-search-surface'),
                                borderRadius: 11,
                                blurSigma: 24,
                                color: _homeGlassColor(context),
                                padding: EdgeInsets.zero,
                                child: SizedBox(
                                  height: 40,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      TextField(
                                        key: const ValueKey(
                                          'home-search-query',
                                        ),
                                        controller: _query,
                                        focusNode: _searchFocusNode,
                                        textAlign: TextAlign.start,
                                        textAlignVertical:
                                            TextAlignVertical.center,
                                        textInputAction: TextInputAction.search,
                                        maxLines: 1,
                                        cursorHeight: 18,
                                        onChanged: (_) {
                                          _editingQuery = true;
                                          setState(() {});
                                        },
                                        onSubmitted: _submitSearch,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              fontSize: 14,
                                              height: 1.0,
                                            ),
                                        decoration: InputDecoration(
                                          hintText: '搜索 RJ 号、作品名或标签',
                                          hintStyle: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontSize: 14,
                                                height: 1.0,
                                              ),
                                          border: InputBorder.none,
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                horizontal: 42,
                                                vertical: 0,
                                              ),
                                        ),
                                      ),
                                      const Positioned(
                                        left: 8,
                                        child: IgnorePointer(
                                          child: Icon(Icons.search, size: 17),
                                        ),
                                      ),
                                      Positioned(
                                        right: 2,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (_query.text.isNotEmpty)
                                              IconButton(
                                                key: const ValueKey(
                                                  'home-search-clear',
                                                ),
                                                tooltip: '清除搜索',
                                                visualDensity:
                                                    VisualDensity.compact,
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                      width: 30,
                                                      height: 30,
                                                    ),
                                                padding: EdgeInsets.zero,
                                                onPressed: () {
                                                  _query.clear();
                                                  _editingQuery = true;
                                                  setState(() {});
                                                },
                                                icon: const Icon(
                                                  Icons.close,
                                                  size: 17,
                                                ),
                                              ),
                                            if (controller.selectedSource ==
                                                'asmr-one')
                                              IconButton(
                                                key: const ValueKey(
                                                  'discover-open-filters',
                                                ),
                                                tooltip: '筛选与排序',
                                                visualDensity:
                                                    VisualDensity.compact,
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                      width: 30,
                                                      height: 30,
                                                    ),
                                                padding: EdgeInsets.zero,
                                                onPressed: () =>
                                                    _openFilters(controller),
                                                icon: const Icon(
                                                  Icons.tune,
                                                  size: 17,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message:
                            '当前${controller.selectedSource == 'eara' ? 'Eara' : 'ASMR.ONE'}，长按切换',
                        child: SizedBox(
                          height: 44,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: GlassSurface(
                              borderRadius: 24,
                              blurSigma: 24,
                              color: _homeGlassColor(context),
                              padding: const EdgeInsets.all(1),
                              child: InkWell(
                                key: const ValueKey('home-switch-source'),
                                customBorder: const CircleBorder(),
                                onTap: () => _selectSource(
                                  controller,
                                  controller.selectedSource == 'eara'
                                      ? 'asmr-one'
                                      : 'eara',
                                ),
                                onLongPress: _openSourcePicker,
                                child: SizedBox.square(
                                  dimension: 38,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Icon(
                                        Icons.swap_horiz,
                                        size: 20,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                      Center(
                                        child: DecoratedBox(
                                          key: ValueKey(
                                            'home-source-accent-${controller.selectedSource}',
                                          ),
                                          decoration: BoxDecoration(
                                            color:
                                                (controller.selectedSource ==
                                                            'eara'
                                                        ? const Color(
                                                            0xFFC2185B,
                                                          )
                                                        : const Color(
                                                            0xFF168EF2,
                                                          ))
                                                    .withValues(alpha: 0.82),
                                            shape: BoxShape.circle,
                                            boxShadow: [
                                              BoxShadow(
                                                color:
                                                    (controller.selectedSource ==
                                                                'eara'
                                                            ? const Color(
                                                                0xFFC2185B,
                                                              )
                                                            : const Color(
                                                                0xFF168EF2,
                                                              ))
                                                        .withValues(
                                                          alpha: 0.45,
                                                        ),
                                                blurRadius: 7,
                                                spreadRadius: 1,
                                              ),
                                            ],
                                          ),
                                          child: const SizedBox.square(
                                            dimension: 7,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (showHomeTabs)
                Positioned(
                  top: safeAreaTop + _homeSearchExtent,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: !_homeTabsVisible,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      offset: _homeTabsVisible
                          ? Offset.zero
                          : const Offset(0, -1.8),
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 140),
                        opacity: _homeTabsVisible ? 1 : 0,
                        child: _homePageTabs(controller),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _selectHomePage(DiscoverHomePage page) {
    final controller = widget.controller;
    if (controller == null) return;
    _editingQuery = false;
    unawaited(controller.selectHomePage(page));
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page.index,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildHomeFeedPage({
    required DiscoverHomePage page,
    required List<SourceWork> works,
    required DiscoverController controller,
    required dynamic settings,
    required List<CardTagCategory> categoryOrder,
    required Set<CardTagCategory> visibleCategories,
    required int minimumCardWidth,
    required bool globalFilterHidesAll,
  }) => _HomeFeedPage(
    key: ValueKey('home-scroll-${page.name}'),
    onLoadMore: () => controller.loadMoreForPage(page),
    onScrollVisibilityChanged: _setHomeTabsVisible,
    builder: (context, constraints, scrollController) {
      final hasWorks = works.isNotEmpty;
      final hasError = controller.error != null;
      final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
      final headerExtent = controller.selectedSource == 'eara'
          ? _homeSearchExtent
          : _homeHeaderExtent;
      final slivers = <Widget>[
        SliverToBoxAdapter(
          child: SizedBox(
            height: MediaQuery.paddingOf(context).top + headerExtent,
          ),
        ),
        if (hasError && controller.results.isEmpty)
          SliverToBoxAdapter(
            child: MaterialBanner(
              content: Text(controller.error!),
              actions: [
                TextButton(
                  onPressed: controller.retryAction,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        if (!hasWorks && !controller.isLoading)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                globalFilterHidesAll
                    ? '作品均被全局筛选条件隐藏'
                    : _query.text.isEmpty
                    ? '暂时没有作品'
                    : '没有找到相关作品',
              ),
            ),
          ),
        if (controller.isLoading && !hasWorks)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          ),
        if (hasWorks)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 8),
            sliver: WorkCardGridSliver(
              columnCount: workCardColumnCount(
                constraints.maxWidth,
                minimumCardWidth,
              ),
              itemCount: works.length,
              masonry: true,
              itemBuilder: (context, index) {
                final result = works[index];
                return WorkCard(
                  work: result,
                  account: widget.account,
                  orderedCategories: categoryOrder,
                  visibleCategories: visibleCategories,
                  categoryColorKeys: settings?.cardTagColors ?? const {},
                  valueColorKeys: settings?.cardValueColors ?? const {},
                  colorCardsByAge: settings?.colorCardsByAge ?? false,
                  expandContent: true,
                  homeFeedStyle: true,
                  onTagTap: (tag) {
                    _query.text = tag;
                    FocusScope.of(context).unfocus();
                    controller.search(tag);
                  },
                  onTap: widget.library == null
                      ? null
                      : () => _openWork(controller, result),
                );
              },
            ),
          ),
        if (controller.hasNextPage)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: _LoadMoreCard(
                loading: controller.isLoadingMore,
                error: controller.error,
                onTap: controller.loadMore,
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: mainShellBottomInset(
              widget.playback,
              safeAreaBottom: safeAreaBottom,
            ),
          ),
        ),
      ];
      return RefreshIndicator(
        onRefresh: () => page == DiscoverHomePage.warehouse
            ? (_query.text.trim().isEmpty
                  ? controller.loadFeed()
                  : controller.search(_query.text))
            : controller.loadMoreForPage(page),
        child: CustomScrollView(
          key: ValueKey('home-work-grid-${page.name}'),
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: slivers,
        ),
      );
    },
  );

  Widget _buildRecommendationPage({
    required DiscoverHomePage page,
    required List<SourceWork> works,
    required dynamic settings,
    required List<CardTagCategory> categoryOrder,
    required Set<CardTagCategory> visibleCategories,
    required bool enabled,
    required bool loading,
    required bool loadingMore,
    required bool hasNextPage,
    required String? error,
    required DiscoverController controller,
  }) => _HomeFeedPage(
    key: ValueKey('home-scroll-${page.name}'),
    onLoadMore: () => controller.loadMoreForPage(page),
    onScrollVisibilityChanged: _setHomeTabsVisible,
    builder: (context, constraints, scrollController) {
      final visibleWorks = enabled ? works : const <SourceWork>[];
      final statusMessage = !enabled ? '此推荐分页已在设置中关闭' : error;
      final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
      final headerExtent = controller.selectedSource == 'eara'
          ? _homeSearchExtent
          : _homeHeaderExtent;
      return RefreshIndicator(
        onRefresh: () => controller.refreshHomePage(page),
        child: CustomScrollView(
          key: ValueKey('home-work-grid-${page.name}'),
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height: MediaQuery.paddingOf(context).top + headerExtent,
              ),
            ),
            if (visibleWorks.isEmpty && loading && enabled)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (visibleWorks.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        error == null
                            ? Icons.inbox_outlined
                            : Icons.cloud_off_outlined,
                        size: 36,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 8),
                      Text(statusMessage ?? '暂无作品'),
                      if (error != null || enabled) ...[
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () => controller.refreshHomePage(page),
                          icon: const Icon(Icons.refresh),
                          label: const Text('重新加载'),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(4, 3, 4, 8),
                sliver: WorkCardGridSliver(
                  columnCount: workCardColumnCount(constraints.maxWidth, 170),
                  itemCount: visibleWorks.length,
                  masonry: true,
                  itemBuilder: (context, index) => WorkCard(
                    work: visibleWorks[index],
                    account: widget.account,
                    orderedCategories: categoryOrder,
                    visibleCategories: visibleCategories,
                    categoryColorKeys: settings?.cardTagColors ?? const {},
                    valueColorKeys: settings?.cardValueColors ?? const {},
                    colorCardsByAge: settings?.colorCardsByAge ?? false,
                    expandContent: true,
                    homeFeedStyle: true,
                    onTagTap: (tag) {
                      _query.text = tag;
                      FocusScope.of(context).unfocus();
                      controller.search(tag);
                    },
                    onTap: () => _openWork(controller, visibleWorks[index]),
                  ),
                ),
              ),
            if (enabled && hasNextPage)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: _LoadMoreCard(
                    loading: loadingMore,
                    error: error,
                    onTap: () => controller.loadMoreForPage(page),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: mainShellBottomInset(
                  widget.playback,
                  safeAreaBottom: safeAreaBottom,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _homePageTabs(DiscoverController controller) => LayoutBuilder(
    builder: (context, constraints) => Align(
      alignment: Alignment.center,
      child: SizedBox(
        width: (constraints.maxWidth * 0.62).clamp(220.0, 380.0),
        child: GlassSurface(
          borderRadius: 18,
          blurSigma: 24,
          color: _homeGlassColor(context),
          padding: const EdgeInsets.all(2),
          child: Row(
            children: [
              for (final page in DiscoverHomePage.values)
                Expanded(
                  child: _HomePageTab(
                    page: page,
                    selected: controller.selectedHomePage == page,
                    onTap: () => _selectHomePage(page),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _openFilters(DiscoverController controller) async {
    final initialFilters = controller.filters;
    var draftFilters = initialFilters;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 480,
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
              ),
              child: GlassSurface(
                borderRadius: 24,
                blurSigma: 24,
                color: _homeGlassColor(sheetContext),
                padding: const EdgeInsets.all(16),
                child: SingleChildScrollView(
                  child: _CatalogFilterSheet(
                    initial: initialFilters,
                    onChanged: (value) => draftFilters = value,
                    showCatalogOptions:
                        controller.selectedSource == 'asmr-one' &&
                        controller.selectedHomePage ==
                            DiscoverHomePage.warehouse,
                    title:
                        controller.selectedSource == 'eara' ||
                            controller.selectedHomePage !=
                                DiscoverHomePage.warehouse
                        ? '字幕筛选'
                        : '排序与筛选',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || _sameCatalogFilters(initialFilters, draftFilters)) return;
    await controller.setFilters(draftFilters);
  }

  void _selectSource(DiscoverController controller, String sourceKey) {
    _setHomeTabsVisible(true);
    _query.clear();
    _editingQuery = false;
    controller.selectSource(sourceKey);
  }

  void _setHomeTabsVisible(bool visible) {
    if (_homeTabsVisible == visible || !mounted) return;
    setState(() => _homeTabsVisible = visible);
  }

  Color _homeGlassColor(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Colors.white.withValues(alpha: isDark ? 0.09 : 0.16);
  }

  Future<void> _openSourcePicker() async {
    final controller = widget.controller;
    if (controller == null) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: GlassSurface(
          borderRadius: 18,
          blurSigma: 34,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in const [
                ('eara', 'Eara'),
                ('asmr-one', 'ASMR.ONE'),
              ])
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    key: ValueKey('source-choice-${entry.$1}'),
                    title: Text(entry.$2),
                    trailing: controller.selectedSource == entry.$1
                        ? const Icon(Icons.check_circle)
                        : null,
                    onTap: () => Navigator.pop(context, entry.$1),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) _selectSource(controller, selected);
  }

  Future<void> _openWork(DiscoverController controller, SourceWork item) async {
    final library = widget.library;
    if (library == null) return;
    try {
      Work? cached;
      for (final candidate in library.library) {
        if (candidate.rj == item.rj) {
          cached = candidate;
          break;
        }
      }
      final work = _workForCard(cached, item);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: workDetailRouteName),
          builder: (_) => WorkDetailScreen(
            work: work,
            repository: library.works,
            onChanged: library.load,
            playback: widget.playback,
            initialSourceKey: item.sourceKey,
            onLoadSourceTracks: controller.openWork,
            developerLogs: controller.developerLogs,
            mediaHeaders: widget.mediaHeaders,
            account: widget.account,
            favoriteSourceKey: item.sourceKey,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('打开作品失败，请稍后重试')));
      }
    }
  }

  Work _workForCard(Work? cached, SourceWork item) {
    if (cached == null) {
      return Work(
        rj: item.rj,
        title: item.title,
        sourceWorks: [item],
        isFavorite: false,
      );
    }
    final sourceExists = cached.sourceWorks.any(
      (source) =>
          source.sourceKey == item.sourceKey &&
          source.sourceId == item.sourceId,
    );
    return Work(
      rj: cached.rj,
      title: cached.title,
      sourceWorks: sourceExists
          ? cached.sourceWorks
          : [...cached.sourceWorks, item],
      isFavorite: cached.isFavorite,
      isCloudFavorite: cached.isCloudFavorite,
      localFavoriteSources: cached.localFavoriteSources,
      notes: cached.notes,
      favoritedAt: cached.favoritedAt,
      savedUpdatedAt: cached.savedUpdatedAt,
      listeningState: cached.listeningState,
    );
  }
}

class _HomePageTab extends StatelessWidget {
  const _HomePageTab({
    required this.page,
    required this.selected,
    required this.onTap,
  });

  final DiscoverHomePage page;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = switch (page) {
      DiscoverHomePage.warehouse => '全部',
      DiscoverHomePage.popular => '热门',
      DiscoverHomePage.personalized => '推荐',
    };
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.56)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('home-tab-${page.name}'),
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 30,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected ? colors.onPrimary : colors.onSurface,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeFeedPage extends StatefulWidget {
  const _HomeFeedPage({
    super.key,
    required this.onLoadMore,
    required this.onScrollVisibilityChanged,
    required this.builder,
  });

  final Future<void> Function() onLoadMore;
  final ValueChanged<bool> onScrollVisibilityChanged;
  final Widget Function(
    BuildContext context,
    BoxConstraints constraints,
    ScrollController scrollController,
  )
  builder;

  @override
  State<_HomeFeedPage> createState() => _HomeFeedPageState();
}

class _HomeFeedPageState extends State<_HomeFeedPage>
    with AutomaticKeepAliveClientMixin {
  late final ScrollController _scrollController;
  bool _loadingMore = false;
  double _lastScrollPixels = 0;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_checkLoadMore);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_checkLoadMore)
      ..dispose();
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  void _checkLoadMore() {
    if (!_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    final pixels = position.pixels;
    if (pixels <= 0) {
      widget.onScrollVisibilityChanged(true);
    } else if (pixels > _lastScrollPixels + 0.5) {
      widget.onScrollVisibilityChanged(false);
    } else if (pixels < _lastScrollPixels - 0.5) {
      widget.onScrollVisibilityChanged(true);
    }
    _lastScrollPixels = pixels;
    if (_loadingMore || position.extentAfter > 500) return;
    unawaited(_loadMore());
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    _loadingMore = true;
    try {
      await widget.onLoadMore();
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, constraints) =>
          widget.builder(context, constraints, _scrollController),
    );
  }
}

class _LoadMoreCard extends StatelessWidget {
  const _LoadMoreCard({
    required this.loading,
    required this.error,
    required this.onTap,
  });

  final bool loading;
  final String? error;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Center(
    child: loading
        ? const CircularProgressIndicator()
        : TextButton.icon(
            onPressed: onTap,
            icon: Icon(error == null ? Icons.expand_more : Icons.refresh),
            label: Text(error == null ? '加载更多' : '加载失败，点击重试'),
          ),
  );
}

class _CatalogFilterSheet extends StatefulWidget {
  const _CatalogFilterSheet({
    required this.initial,
    required this.onChanged,
    required this.showCatalogOptions,
    required this.title,
  });

  final CatalogFilters initial;
  final ValueChanged<CatalogFilters> onChanged;
  final bool showCatalogOptions;
  final String title;

  @override
  State<_CatalogFilterSheet> createState() => _CatalogFilterSheetState();
}

class _CatalogFilterSheetState extends State<_CatalogFilterSheet> {
  late CatalogFilters _filters;
  late final TextEditingController _seed;

  @override
  void initState() {
    super.initState();
    _filters = widget.initial;
    _seed = TextEditingController(text: '${_filters.randomSeed}');
  }

  @override
  void dispose() {
    _seed.dispose();
    super.dispose();
  }

  void _updateFilters(CatalogFilters value) {
    setState(() => _filters = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: textTheme.titleMedium),
        if (widget.showCatalogOptions) ...[
          const SizedBox(height: 12),
          Text('排序方式', style: textTheme.labelMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              for (final option in CatalogSortOption.values)
                ChoiceChip(
                  key: ValueKey('discover-sort-${option.name}'),
                  label: Text(option.label),
                  selected: _filters.sort == option,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  backgroundColor: colors.surface.withValues(alpha: 0.20),
                  selectedColor: colors.primary.withValues(alpha: 0.18),
                  side: BorderSide(
                    color: colors.outline.withValues(alpha: 0.18),
                  ),
                  onSelected: (_) =>
                      _updateFilters(_filters.copyWith(sort: option)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final direction in SortDirection.values)
                ChoiceChip(
                  key: ValueKey('discover-direction-${direction.name}'),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        direction == SortDirection.ascending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Text(direction.label),
                    ],
                  ),
                  selected: _filters.direction == direction,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  backgroundColor: colors.surface.withValues(alpha: 0.20),
                  selectedColor: colors.primary.withValues(alpha: 0.18),
                  side: BorderSide(
                    color: colors.outline.withValues(alpha: 0.18),
                  ),
                  onSelected: (_) =>
                      _updateFilters(_filters.copyWith(direction: direction)),
                ),
            ],
          ),
          if (_filters.sort == CatalogSortOption.random) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _seed,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '随机种子'),
              onChanged: (value) {
                final seed = int.tryParse(value);
                if (seed != null) {
                  _updateFilters(_filters.copyWith(randomSeed: seed));
                }
              },
            ),
          ],
        ],
        const SizedBox(height: 10),
        GlassSurface(
          borderRadius: 14,
          blurSigma: 18,
          color: Colors.white.withValues(alpha: isDark ? 0.09 : 0.16),
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  key: const ValueKey('discover-subtitle-filter'),
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  title: const Text('有字幕作品'),
                  value: _filters.hasSubtitle,
                  onChanged: (value) =>
                      _updateFilters(_filters.copyWith(hasSubtitle: value)),
                ),
                if (widget.showCatalogOptions) ...[
                  Divider(
                    height: 1,
                    indent: 12,
                    endIndent: 12,
                    color: colors.outline.withValues(alpha: 0.16),
                  ),
                  SwitchListTile(
                    key: const ValueKey('discover-translation-filter'),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    title: const Text('只看翻译版'),
                    value: _filters.translationOnly,
                    onChanged: (value) => _updateFilters(
                      _filters.copyWith(translationOnly: value),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
