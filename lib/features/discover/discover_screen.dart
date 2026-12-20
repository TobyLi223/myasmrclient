import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/card_tag_category.dart';
import '../../domain/catalog_filters.dart';
import '../../domain/content_language_filter.dart';
import '../../domain/global_keyword_filter.dart';
import '../../domain/source_work.dart';
import '../../domain/work_card_metadata.dart';
import '../../data/local/local_subtitle_library.dart';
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

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    this.controller,
    this.account,
    this.library,
    this.playback,
    this.mediaHeaders,
    this.settings,
    this.subtitleLibrary,
    this.isFeedPage = true,
  });

  final DiscoverController? controller;
  final AsmrOneAccountController? account;
  final LibraryController? library;
  final PlaybackController? playback;
  final MediaHeadersLoader? mediaHeaders;
  final AppSettingsController? settings;
  final LocalSubtitleLibrary? subtitleLibrary;

  /// Kept for callers from older widget tests; home is now the only discovery
  /// surface, so both feed and search use this same screen.
  final bool isFeedPage;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _query = TextEditingController();
  late final PageController _pageController;
  List<LocalSubtitleEntry> _subtitleMatches = const [];
  bool _subtitleSearchActive = false;
  bool _editingQuery = false;
  bool _homeTabsVisible = true;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: widget.controller?.selectedHomePage.index ?? 0,
    );
    widget.controller?.loadFeed();
  }

  @override
  void didUpdateWidget(covariant DiscoverScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      widget.controller?.loadFeed();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _submitSearch(String query) {
    final normalized = query.trim();
    final controller = widget.controller;
    if (controller == null) return;
    if (controller.selectedHomePage == DiscoverHomePage.warehouse) {
      final useSubtitleSearch =
          widget.settings?.settings.subtitleBodySearchEnabled ?? false;
      setState(() {
        _editingQuery = false;
        _subtitleSearchActive = useSubtitleSearch && normalized.isNotEmpty;
        _subtitleMatches = _subtitleSearchActive
            ? widget.subtitleLibrary
                      ?.searchBody(normalized)
                      .take(30)
                      .toList() ??
                  const []
            : const [];
      });
    } else {
      _editingQuery = false;
    }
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
        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: PageView(
                  key: const ValueKey('home-pages'),
                  controller: _pageController,
                  onPageChanged: (index) {
                    _editingQuery = false;
                    _setHomeTabsVisible(true);
                    unawaited(
                      controller.selectHomePage(DiscoverHomePage.values[index]),
                    );
                  },
                  children: [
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
                      subtitleEntries: _subtitleMatches,
                      showSubtitleEntries: _subtitleSearchActive,
                    ),
                    _buildRecommendationPage(
                      page: DiscoverHomePage.popular,
                      works: visiblePopularWorks,
                      enabled: settings?.showWeeklyPopular ?? true,
                      loading: controller.isLoadingPopular,
                      loadingMore: controller.isLoadingPopularMore,
                      hasNextPage: controller.hasNextPopularPage,
                      error: controller.popularError,
                      controller: controller,
                    ),
                    _buildRecommendationPage(
                      page: DiscoverHomePage.personalized,
                      works: visiblePersonalizedWorks,
                      enabled:
                          settings?.showPersonalizedRecommendations ?? true,
                      loading: controller.isLoadingPersonalized,
                      loadingMore: controller.isLoadingPersonalizedMore,
                      hasNextPage: controller.hasNextPersonalizedPage,
                      error: controller.personalizedError,
                      controller: controller,
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: GlassSurface(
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
                                  key: const ValueKey('home-search-query'),
                                  controller: _query,
                                  textAlign: TextAlign.start,
                                  textAlignVertical: TextAlignVertical.center,
                                  textInputAction: TextInputAction.search,
                                  maxLines: 1,
                                  cursorHeight: 18,
                                  onChanged: (_) {
                                    _editingQuery = true;
                                    setState(() {});
                                  },
                                  onSubmitted: _submitSearch,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(fontSize: 14, height: 1.0),
                                  decoration: InputDecoration(
                                    hintText: '搜索 RJ 号、作品名或标签',
                                    hintStyle: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(fontSize: 14, height: 1.0),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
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
                                          visualDensity: VisualDensity.compact,
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 30,
                                                height: 30,
                                              ),
                                          padding: EdgeInsets.zero,
                                          onPressed: () {
                                            _query.clear();
                                            _submitSearch('');
                                          },
                                          icon: const Icon(
                                            Icons.close,
                                            size: 17,
                                          ),
                                        ),
                                      IconButton(
                                        key: const ValueKey(
                                          'discover-open-filters',
                                        ),
                                        tooltip: '筛选与排序',
                                        visualDensity: VisualDensity.compact,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 30,
                                              height: 30,
                                            ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () =>
                                            _openFilters(controller),
                                        icon: const Icon(Icons.tune, size: 17),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message:
                            '当前${controller.selectedSource == 'eara' ? 'Eara' : 'ASMR.ONE'}，长按切换',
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
                                            (controller.selectedSource == 'eara'
                                                    ? const Color(0xFFC2185B)
                                                    : const Color(0xFF168EF2))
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
                                                    .withValues(alpha: 0.45),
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
                    ],
                  ),
                ),
              ),
              if (showHomeTabs)
                Positioned(
                  top: 44,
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
    required List<LocalSubtitleEntry> subtitleEntries,
    required bool showSubtitleEntries,
  }) => _HomeFeedPage(
    key: ValueKey('home-scroll-${page.name}'),
    onLoadMore: () => controller.loadMoreForPage(page),
    onScrollVisibilityChanged: _setHomeTabsVisible,
    builder: (context, constraints, scrollController) {
      final hasWorks = works.isNotEmpty;
      final hasError = controller.error != null;
      final headerExtent = controller.selectedSource == 'eara'
          ? _homeSearchExtent
          : _homeHeaderExtent;
      final slivers = <Widget>[
        SliverToBoxAdapter(child: SizedBox(height: headerExtent)),
        if (showSubtitleEntries)
          SliverToBoxAdapter(
            child: _SubtitleSearchShelf(
              entries: subtitleEntries,
              onSelect: (entry) {
                _query.text = entry.rj;
                _submitSearch(entry.rj);
              },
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
                      : () => _openWork(context, controller, result),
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
          child: SizedBox(height: miniPlayerInset(widget.playback)),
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
            SliverToBoxAdapter(child: SizedBox(height: headerExtent)),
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
                    expandContent: true,
                    homeFeedStyle: true,
                    onTap: () =>
                        _openWork(context, controller, visibleWorks[index]),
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
              child: SizedBox(height: miniPlayerInset(widget.playback)),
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
    final filters = await showModalBottomSheet<CatalogFilters>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (_) => GlassSurface(
        borderRadius: 18,
        blurSigma: 34,
        padding: const EdgeInsets.only(top: 8),
        child: _CatalogFilterSheet(
          initial: controller.filters,
          showCatalogOptions:
              controller.selectedSource == 'asmr-one' &&
              controller.selectedHomePage == DiscoverHomePage.warehouse,
          title:
              controller.selectedSource == 'eara' ||
                  controller.selectedHomePage != DiscoverHomePage.warehouse
              ? '字幕筛选'
              : '排序与筛选',
        ),
      ),
    );
    if (filters != null) await controller.setFilters(filters);
  }

  void _selectSource(DiscoverController controller, String sourceKey) {
    _setHomeTabsVisible(true);
    _query.clear();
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

  Future<void> _openWork(
    BuildContext context,
    DiscoverController controller,
    SourceWork item,
  ) async {
    final library = widget.library;
    if (library == null) return;
    try {
      await controller.openWork(item);
      await library.load();
      final work = await library.works.getWork(item.rj);
      if (work != null && context.mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => WorkDetailScreen(
              work: work,
              repository: library.works,
              onChanged: library.load,
              playback: widget.playback,
              mediaHeaders: widget.mediaHeaders,
              account: widget.account,
              favoriteSourceKey: item.sourceKey,
              subtitleLibrary: widget.subtitleLibrary,
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('打开作品失败，请稍后重试')));
      }
    }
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
      DiscoverHomePage.warehouse => '仓库',
      DiscoverHomePage.popular => '热门',
      DiscoverHomePage.personalized => '个性化推荐',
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

class _SubtitleSearchShelf extends StatelessWidget {
  const _SubtitleSearchShelf({required this.entries, required this.onSelect});

  final List<LocalSubtitleEntry> entries;
  final ValueChanged<LocalSubtitleEntry> onSelect;

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      key: const ValueKey('subtitle-search-results'),
      leading: const Icon(Icons.subtitles_outlined),
      title: Text('字幕正文匹配（${entries.length}）'),
      subtitle: Text(entries.isEmpty ? '未找到字幕正文匹配' : '点击 RJ 号查看对应作品'),
      children: [
        for (final entry in entries)
          ListTile(
            key: ValueKey('subtitle-search-${entry.rj}-${entry.fileName}'),
            leading: const Icon(Icons.article_outlined),
            title: Text(entry.rj),
            subtitle: Text(
              '${entry.fileName}\n${_subtitleExcerpt(entry.text)}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => onSelect(entry),
          ),
      ],
    ),
  );

  String _subtitleExcerpt(String text) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return normalized.length > 180
        ? '${normalized.substring(0, 180)}…'
        : normalized;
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
    required this.showCatalogOptions,
    required this.title,
  });

  final CatalogFilters initial;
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

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
          if (widget.showCatalogOptions) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<CatalogSortOption>(
              key: const ValueKey('discover-sort-option'),
              initialValue: _filters.sort,
              decoration: const InputDecoration(labelText: '排序方式'),
              dropdownColor: Theme.of(context).colorScheme.surface
                  .withValues(alpha: 0.84),
              items: [
                for (final option in CatalogSortOption.values)
                  DropdownMenuItem(value: option, child: Text(option.label)),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _filters = _filters.copyWith(sort: value));
                }
              },
            ),
            const SizedBox(height: 10),
            SegmentedButton<SortDirection>(
              segments: const [
                ButtonSegment(
                  value: SortDirection.ascending,
                  label: Text('升序'),
                  icon: Icon(Icons.arrow_upward),
                ),
                ButtonSegment(
                  value: SortDirection.descending,
                  label: Text('降序'),
                  icon: Icon(Icons.arrow_downward),
                ),
              ],
              selected: {_filters.direction},
              onSelectionChanged: (value) => setState(
                () => _filters = _filters.copyWith(direction: value.first),
              ),
            ),
            if (_filters.sort == CatalogSortOption.random) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _seed,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '随机种子'),
              ),
            ],
          ],
          Material(
            color: Colors.transparent,
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              tileColor: Theme.of(context).colorScheme.surface
                  .withValues(alpha: 0.12),
              key: const ValueKey('discover-subtitle-filter'),
              title: const Text('有字幕作品'),
              value: _filters.hasSubtitle,
              onChanged: (value) => setState(
                () => _filters = _filters.copyWith(hasSubtitle: value),
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (widget.showCatalogOptions) ...[
            const SizedBox(height: 4),
            Material(
              color: Colors.transparent,
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                tileColor: Theme.of(context).colorScheme.surface
                    .withValues(alpha: 0.12),
                key: const ValueKey('discover-translation-filter'),
                title: const Text('只看翻译版'),
                value: _filters.translationOnly,
                onChanged: (value) => setState(
                  () => _filters = _filters.copyWith(translationOnly: value),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.surface
                      .withValues(alpha: 0.26),
                ),
                child: const Text('取消'),
              ),
              const Spacer(),
              FilledButton(
                key: const ValueKey('discover-apply-filters'),
                onPressed: () {
                  final seed = int.tryParse(_seed.text);
                  Navigator.pop(
                    context,
                    _filters.copyWith(randomSeed: seed ?? _filters.randomSeed),
                  );
                },
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary
                      .withValues(alpha: 0.84),
                ),
                child: const Text('应用'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
