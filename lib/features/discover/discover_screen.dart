import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/catalog_term.dart';
import '../../domain/catalog_filters.dart';
import '../../domain/content_language_filter.dart';
import '../../domain/global_keyword_filter.dart';
import '../../domain/japanese_asmr_archive_query.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/source_display_name.dart';
import '../../domain/source_work.dart';
import '../../domain/work.dart';
import '../../domain/work_card_metadata.dart';
import '../../app/route_names.dart';
import '../../app/detail_navigation_gate.dart';
import '../account/asmr_one_account_controller.dart';
import '../library/library_controller.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/app_settings_controller.dart';
import '../settings/translation_service_scope.dart';
import '../work/japanese_asmr_detail_screen.dart';
import '../work/work_detail_screen.dart';
import '../media/media_file_service.dart';
import '../media/media_download_service.dart';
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

String _workMetadataKey(SourceWork work) =>
    '${work.sourceKey}|${work.sourceId}';

JapaneseAsmrCategoryFilter? _japaneseAsmrAgeFilter(String value) {
  final normalized = value.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
  if (normalized.contains('r18g') || normalized.contains('extreme')) {
    return JapaneseAsmrCategoryFilter.extreme;
  }
  if (normalized.contains('r15')) return JapaneseAsmrCategoryFilter.r15;
  if (normalized.contains('全年齢') ||
      normalized.contains('全年齡') ||
      normalized.contains('allages') ||
      normalized.startsWith('sfw')) {
    return JapaneseAsmrCategoryFilter.sfw;
  }
  if (normalized.contains('r18') ||
      normalized.contains('adult') ||
      normalized.contains('nsfw') ||
      normalized.contains('maniax')) {
    return JapaneseAsmrCategoryFilter.maniax;
  }
  return null;
}

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    this.controller,
    this.account,
    this.library,
    this.playback,
    this.mediaHeaders,
    this.settings,
    this.onSwipePastLastPage,
    this.isFeedPage = true,
  });

  final DiscoverController? controller;
  final AsmrOneAccountController? account;
  final LibraryController? library;
  final PlaybackController? playback;
  final MediaHeadersLoader? mediaHeaders;
  final AppSettingsController? settings;
  final VoidCallback? onSwipePastLastPage;

  /// Kept for callers from older widget tests; home is now the only discovery
  /// surface, so both feed and search use this same screen.
  final bool isFeedPage;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _query = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _searchTapRegionGroup = Object();
  late final PageController _pageController;
  Timer? _suggestionTimer;
  int _suggestionRequestId = 0;
  List<_SearchTermSuggestion> _termSuggestions = const [];
  String _suggestionQuery = '';
  String? _selectedSuggestion;
  final Map<DiscoverHomePage, _VisibleWorksSnapshot> _visibleWorksSnapshots =
      {};
  String? _observedSourceKey;
  DiscoverHomePage? _observedHomePage;
  bool _editingQuery = false;
  final ValueNotifier<bool> _homeTabsVisible = ValueNotifier(true);
  int? _forwardSwipePointer;
  Offset? _forwardSwipeOrigin;
  bool _forwardSwipeStartedAtEnd = false;
  bool _forwardSwipeTriggered = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: widget.controller?.selectedHomePage.index ?? 0,
    );
    _observedSourceKey = widget.controller?.selectedSource;
    _observedHomePage = widget.controller?.selectedHomePage;
    _searchFocusNode.addListener(_onSearchFocusChanged);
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
      _observedHomePage = widget.controller?.selectedHomePage;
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
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _suggestionTimer?.cancel();
    _query.dispose();
    _searchFocusNode.dispose();
    _pageController.dispose();
    _homeTabsVisible.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final controller = widget.controller;
    if (controller == null) {
      return;
    }
    final sourceChanged = controller.selectedSource != _observedSourceKey;
    final pageChanged = controller.selectedHomePage != _observedHomePage;
    if (!sourceChanged && !pageChanged) return;
    _observedSourceKey = controller.selectedSource;
    _observedHomePage = controller.selectedHomePage;
    if (sourceChanged) {
      _dismissSearchSuggestions();
      _editingQuery = false;
      _query.clear();
    }
    if (pageChanged &&
        _pageController.hasClients &&
        (_pageController.page?.round() ?? -1) !=
            controller.selectedHomePage.index) {
      _pageController.animateToPage(
        controller.selectedHomePage.index,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _submitSearch(String query) {
    final normalized = query.trim();
    final controller = widget.controller;
    if (controller == null) return;
    _searchText(normalized, controller);
  }

  void _searchText(String query, DiscoverController controller) {
    _editingQuery = false;
    _suggestionTimer?.cancel();
    _suggestionRequestId++;
    _rememberSearch(query);
    _searchFocusNode.unfocus();
    unawaited(controller.search(query));
  }

  void _onSearchFocusChanged() {
    if (!_searchFocusNode.hasFocus) {
      _suggestionTimer?.cancel();
      _suggestionRequestId++;
    }
    if (mounted) setState(() {});
  }

  void _dismissSearchSuggestions() {
    if (!_searchFocusNode.hasFocus) return;
    _searchFocusNode.unfocus();
  }

  void _clearOrDismissSearch() {
    if (_query.text.isEmpty) {
      _dismissSearchSuggestions();
      return;
    }
    _query.clear();
    _onSearchChanged('');
  }

  void _onSearchChanged(String value) {
    _editingQuery = true;
    _selectedSuggestion = null;
    setState(() {});
    _suggestionTimer?.cancel();
    final query = value.trim();
    final requestId = ++_suggestionRequestId;
    if (query.isEmpty) {
      _termSuggestions = const [];
      _suggestionQuery = query;
      return;
    }
    if (widget.controller?.isJapaneseAsmr == true) {
      _suggestionTimer = Timer(const Duration(milliseconds: 140), () {
        unawaited(_loadJapaneseTagSuggestions(query, requestId));
      });
      return;
    }
    if (widget.controller?.selectedSource != 'asmr-one') {
      _termSuggestions = const [];
      _suggestionQuery = query;
      return;
    }
    _suggestionTimer = Timer(const Duration(milliseconds: 140), () {
      unawaited(_loadTermSuggestions(query, requestId));
    });
  }

  Future<void> _loadJapaneseTagSuggestions(String query, int requestId) async {
    final controller = widget.controller;
    final catalog = controller?.japaneseAsmr;
    if (controller == null || !controller.isJapaneseAsmr || catalog == null) {
      return;
    }
    final tagQuery = query.split('+').last.trim();
    await catalog.prepareCardTags(allowNetwork: true);
    final tags = catalog.suggestTags(tagQuery);
    if (!mounted || requestId != _suggestionRequestId) return;
    setState(() {
      _suggestionQuery = query;
      _termSuggestions = [
        for (final tag in tags)
          _SearchTermSuggestion(
            title: tag.label,
            value: tag.slug,
            japaneseTag: tag,
          ),
      ];
    });
  }

  Future<void> _loadTermSuggestions(String query, int requestId) async {
    final controller = widget.controller;
    if (controller == null || controller.selectedSource != 'asmr-one') return;
    try {
      final ageTermsRequest = controller.works.suggestCanonicalAgeRatings(
        query: query,
      );
      final groups = await Future.wait([
        controller.works.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.tag,
          query: query,
          limit: 12,
        ),
        controller.works.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.circle,
          query: query,
          limit: 8,
        ),
        controller.works.suggestCatalogTerms(
          sourceKey: 'asmr-one',
          kind: CatalogTermKind.voiceActor,
          query: query,
          limit: 8,
        ),
      ]);
      final ageTerms = await ageTermsRequest;
      if (!mounted || requestId != _suggestionRequestId) return;
      setState(() {
        _suggestionQuery = query;
        _termSuggestions = [
          for (var index = 0; index < groups.length; index++)
            for (final value in groups[index])
              _SearchTermSuggestion(
                kind: CatalogTermKind.values[index],
                value: value,
              ),
          for (final term in ageTerms) ...[
            _SearchTermSuggestion(
              title: '${term.names.first.value}  ${term.includeExpression}',
              value: term.includeExpression,
            ),
            _SearchTermSuggestion(
              title: '${term.names.first.value}  ${term.excludeExpression}',
              value: term.excludeExpression,
            ),
          ],
        ];
      });
    } on Object {
      if (!mounted || requestId != _suggestionRequestId) return;
      setState(() {
        _suggestionQuery = query;
        _termSuggestions = const [];
      });
    }
  }

  void _rememberSearch(String query) {
    final settings = widget.settings;
    if (settings == null || query.isEmpty) return;
    final history = [
      query,
      ...settings.settings.recentSearches.where((entry) => entry != query),
    ].take(12).toList(growable: false);
    unawaited(settings.setRecentSearches(history));
  }

  void _removeRecentSearch(String query) {
    final settings = widget.settings;
    if (settings == null) return;
    final history = settings.settings.recentSearches
        .where((entry) => entry != query)
        .toList(growable: false);
    unawaited(settings.setRecentSearches(history));
  }

  Future<void> _selectSuggestion(String query, String key) async {
    if (_selectedSuggestion == key) return;
    setState(() => _selectedSuggestion = key);
    await Future<void>.delayed(const Duration(milliseconds: 110));
    if (!mounted) return;
    _query.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _submitSearch(query);
  }

  Future<void> _selectJapaneseTagSuggestion(
    JapaneseAsmrTag tag,
    String key,
    DiscoverController controller,
  ) async {
    if (_selectedSuggestion == key) return;
    setState(() => _selectedSuggestion = key);
    await Future<void>.delayed(const Duration(milliseconds: 110));
    if (!mounted ||
        !identical(widget.controller, controller) ||
        !controller.isJapaneseAsmr) {
      return;
    }
    final catalog = controller.japaneseAsmr;
    if (catalog == null) return;
    final parts = _query.text
        .split('+')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    final slugs = <String>[];
    for (final part in parts.take(parts.length - 1)) {
      final resolved = catalog.resolveTagLabel(part);
      if (resolved != null && !slugs.contains(resolved.slug)) {
        slugs.add(resolved.slug);
      }
    }
    final currentSlug = controller.japaneseArchiveQuery.tagSlug;
    if (parts.length <= 1 &&
        currentSlug != null &&
        _query.text.trim() == catalog.displayTagLabels(currentSlug)) {
      for (final slug in currentSlug.split('+')) {
        if (!slugs.contains(slug)) slugs.add(slug);
      }
    }
    if (!slugs.contains(tag.slug)) slugs.add(tag.slug);
    if (slugs.isEmpty) return;

    final combinedSlugs = slugs.join('+');
    final display = catalog.displayTagLabels(combinedSlugs);
    _query.value = TextEditingValue(
      text: display,
      selection: TextSelection.collapsed(offset: display.length),
    );
    _editingQuery = false;
    _suggestionTimer?.cancel();
    _suggestionRequestId++;
    _searchFocusNode.unfocus();
    unawaited(controller.setJapaneseTagArchive(combinedSlugs));
  }

  void _onAgeTagTap(String value, DiscoverController controller) {
    if (controller.isJapaneseAsmr) {
      final category = _japaneseAsmrAgeFilter(value);
      if (category == null) {
        _searchText(value, controller);
      } else {
        final sort = controller.japaneseArchiveQuery.sort;
        _query.clear();
        _editingQuery = false;
        _suggestionTimer?.cancel();
        _suggestionRequestId++;
        _searchFocusNode.unfocus();
        unawaited(
          controller.setJapaneseArchiveQuery(
            JapaneseAsmrBrowseQuery(category: category, sort: sort),
          ),
        );
      }
      return;
    }
    if (controller.selectedSource != 'asmr-one') {
      _searchText(value, controller);
      return;
    }
    final normalized = value.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
    final age = normalized.contains('全年龄') || normalized.contains('allages')
        ? 'general'
        : normalized == 'r15' || normalized == 'r15+'
        ? 'r15'
        : normalized == 'r18' || normalized == 'adult'
        ? 'adult'
        : null;
    if (age == null) {
      _query.text = value;
      _submitSearch(value);
      return;
    }
    final query = r'$age:' + age + r'$';
    _query.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _submitSearch(query);
  }

  void _onJapaneseTagTap(
    String label,
    SourceWork work,
    DiscoverController controller,
  ) {
    final entry = controller.japaneseEntryFor(work);
    final tag = entry == null
        ? null
        : controller.japaneseAsmr?.cardTagForLabel(entry, label);
    if (tag == null) {
      _query.text = label;
      _searchText(label, controller);
      return;
    }
    final display =
        controller.japaneseAsmr?.displayTagLabels(tag.slug) ?? tag.label;
    _query.value = TextEditingValue(
      text: display,
      selection: TextSelection.collapsed(offset: display.length),
    );
    _editingQuery = false;
    _selectedSuggestion = null;
    _suggestionTimer?.cancel();
    _suggestionRequestId++;
    _searchFocusNode.unfocus();
    unawaited(controller.setJapaneseTagArchive(tag.slug));
  }

  Widget _buildSearchSuggestionPanel(
    BuildContext context,
    DiscoverController controller,
    List<String> recentSearches,
  ) {
    final colors = Theme.of(context).colorScheme;
    final query = _query.text.trim();
    final isHistory = query.isEmpty;
    final matchingTerms =
        isHistory ||
            (controller.selectedSource != 'asmr-one' &&
                !controller.isJapaneseAsmr) ||
            _suggestionQuery.toLowerCase() != query.toLowerCase()
        ? const <_SearchTermSuggestion>[]
        : _termSuggestions;
    final hasRows = isHistory
        ? recentSearches.isNotEmpty
        : matchingTerms.isNotEmpty;
    final maxHeight = (MediaQuery.sizeOf(context).height * 0.48).clamp(
      180.0,
      380.0,
    );

    return Material(
      color: colors.surface,
      elevation: 7,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant, width: 1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 5),
                child: Text(
                  isHistory ? '最近搜索' : '搜索建议',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!hasRows)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Text(
                    isHistory ? '暂无搜索历史' : '本地目录中没有匹配项',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(7, 0, 7, 7),
                    children: isHistory
                        ? [
                            for (final entry in recentSearches)
                              _searchSuggestionTile(
                                context,
                                title: entry,
                                query: entry,
                                keyValue: 'history:$entry',
                                onDismissed: () => _removeRecentSearch(entry),
                              ),
                          ]
                        : [
                            for (final kind in CatalogTermKind.values)
                              for (final term in matchingTerms.where(
                                (entry) => entry.kind == kind,
                              )) ...[
                                _searchSuggestionTile(
                                  context,
                                  title: term.value,
                                  query: term.value,
                                  keyValue:
                                      '${kind.storageKey}:${term.value}:include',
                                ),
                                _searchSuggestionTile(
                                  context,
                                  title: '-${term.value}',
                                  query: '-${term.value}',
                                  keyValue:
                                      '${kind.storageKey}:${term.value}:exclude',
                                ),
                              ],
                            for (final term in matchingTerms.where(
                              (entry) => entry.kind == null,
                            ))
                              _searchSuggestionTile(
                                context,
                                title: term.title ?? term.value,
                                query: term.value,
                                keyValue: term.japaneseTag == null
                                    ? 'age:${term.value}'
                                    : 'japanese-tag-${term.japaneseTag!.slug}',
                                onSelected: term.japaneseTag == null
                                    ? null
                                    : () => unawaited(
                                        _selectJapaneseTagSuggestion(
                                          term.japaneseTag!,
                                          'japanese-tag-${term.japaneseTag!.slug}',
                                          controller,
                                        ),
                                      ),
                              ),
                          ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchSuggestionTile(
    BuildContext context, {
    required String title,
    required String query,
    required String keyValue,
    VoidCallback? onSelected,
    VoidCallback? onDismissed,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selectedSuggestion == keyValue;
    final tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : colors.surface,
          border: Border.all(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 0.7,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('search-suggestion-$keyValue'),
            borderRadius: BorderRadius.circular(10),
            onTap: onSelected ?? () => _selectSuggestion(query, keyValue),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.0,
                        color: selected
                            ? colors.onSecondaryContainer
                            : colors.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (onDismissed == null) return tile;
    return Dismissible(
      key: ValueKey('dismiss-$keyValue'),
      direction: DismissDirection.endToStart,
      background: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        decoration: BoxDecoration(
          color: colors.error,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.delete_outline, color: colors.onError),
      ),
      onDismissed: (_) => onDismissed(),
      child: tile,
    );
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
        final controllerSearchText = controller.isJapaneseAsmr
            ? controller.japaneseArchiveQuery.keyword.isNotEmpty
                  ? controller.japaneseArchiveQuery.keyword
                  : controller.japaneseAsmr?.displayTagLabels(
                          controller.japaneseArchiveQuery.tagSlug,
                        ) ??
                        ''
            : controller.query;
        if (!_editingQuery && _query.text != controllerSearchText) {
          _query.value = TextEditingValue(
            text: controllerSearchText,
            selection: TextSelection.collapsed(
              offset: controllerSearchText.length,
            ),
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
        final globalFilterText = settings?.globalFilterText ?? '';
        final contentLanguage = settings?.contentLanguage ?? 'all';
        final visibleWorks = _visibleWorksFor(
          page: DiscoverHomePage.warehouse,
          sourceKey: controller.selectedSource,
          sourceWorks: controller.results,
          globalFilterText: globalFilterText,
          contentLanguage: contentLanguage,
        );
        final visiblePopularWorks = _visibleWorksFor(
          page: DiscoverHomePage.popular,
          sourceKey: controller.selectedSource,
          sourceWorks: controller.isJapaneseAsmr
              ? controller.results
              : controller.popularWorks,
          globalFilterText: globalFilterText,
          contentLanguage: contentLanguage,
        );
        final visiblePersonalizedWorks = _visibleWorksFor(
          page: DiscoverHomePage.personalized,
          sourceKey: controller.selectedSource,
          sourceWorks: controller.personalizedWorks,
          globalFilterText: globalFilterText,
          contentLanguage: contentLanguage,
        );
        final showHomeTabs =
            controller.selectedSource == 'asmr-one' ||
            controller.isJapaneseAsmr;
        final homeTabPages = controller.isJapaneseAsmr
            ? const [DiscoverHomePage.warehouse, DiscoverHomePage.popular]
            : DiscoverHomePage.values;
        final homePages = [
          _buildHomeFeedPage(
            page: DiscoverHomePage.warehouse,
            works: visibleWorks.works,
            metadataById: visibleWorks.metadataById,
            itemIds: visibleWorks.itemIds,
            controller: controller,
            settings: settings,
            categoryOrder: categoryOrder,
            visibleCategories: visibleCategories,
            minimumCardWidth: minimumCardWidth,
            globalFilterText: globalFilterText,
            contentLanguage: contentLanguage,
            globalFilterHidesAll:
                controller.results.isNotEmpty && visibleWorks.works.isEmpty,
          ),
          if (showHomeTabs)
            if (controller.isJapaneseAsmr)
              _buildHomeFeedPage(
                page: DiscoverHomePage.popular,
                works: visiblePopularWorks.works,
                metadataById: visiblePopularWorks.metadataById,
                itemIds: visiblePopularWorks.itemIds,
                controller: controller,
                settings: settings,
                categoryOrder: categoryOrder,
                visibleCategories: visibleCategories,
                minimumCardWidth: minimumCardWidth,
                globalFilterText: globalFilterText,
                contentLanguage: contentLanguage,
                globalFilterHidesAll:
                    controller.results.isNotEmpty &&
                    visiblePopularWorks.works.isEmpty,
              )
            else
              _buildRecommendationPage(
                page: DiscoverHomePage.popular,
                works: visiblePopularWorks.works,
                metadataById: visiblePopularWorks.metadataById,
                itemIds: visiblePopularWorks.itemIds,
                settings: settings,
                categoryOrder: categoryOrder,
                visibleCategories: visibleCategories,
                enabled: settings?.showWeeklyPopular ?? true,
                loading: controller.isLoadingPopular,
                loadingMore: controller.isLoadingPopularMore,
                hasNextPage: controller.hasNextPopularPage,
                error: controller.popularError,
                controller: controller,
                globalFilterText: globalFilterText,
                contentLanguage: contentLanguage,
              ),
          if (showHomeTabs && !controller.isJapaneseAsmr)
            _buildRecommendationPage(
              page: DiscoverHomePage.personalized,
              works: visiblePersonalizedWorks.works,
              metadataById: visiblePersonalizedWorks.metadataById,
              itemIds: visiblePersonalizedWorks.itemIds,
              settings: settings,
              categoryOrder: categoryOrder,
              visibleCategories: visibleCategories,
              enabled: settings?.showPersonalizedRecommendations ?? true,
              loading: controller.isLoadingPersonalized,
              loadingMore: controller.isLoadingPersonalizedMore,
              hasNextPage: controller.hasNextPersonalizedPage,
              error: controller.personalizedError,
              controller: controller,
              globalFilterText: globalFilterText,
              contentLanguage: contentLanguage,
            ),
        ];
        final safeAreaTop = MediaQuery.paddingOf(context).top;
        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (event) => _handleForwardSwipeStart(
                    event,
                    lastPageIndex: homePages.length - 1,
                  ),
                  onPointerMove: _handleForwardSwipeMove,
                  onPointerUp: _handleForwardSwipeEnd,
                  onPointerCancel: _handleForwardSwipeEnd,
                  child: PageView(
                    key: const ValueKey('home-pages'),
                    controller: _pageController,
                    physics: const PageScrollPhysics(),
                    onPageChanged: (index) {
                      if (index < 0 ||
                          index >= DiscoverHomePage.values.length) {
                        return;
                      }
                      _dismissSearchSuggestions();
                      _editingQuery = false;
                      _setHomeTabsVisible(true);
                      _observedHomePage = DiscoverHomePage.values[index];
                      unawaited(
                        controller.selectHomePage(
                          DiscoverHomePage.values[index],
                        ),
                      );
                    },
                    children: homePages,
                  ),
                ),
              ),
              Positioned(
                top: safeAreaTop,
                left: 8,
                right: 8,
                child: KeyedSubtree(
                  key: const ValueKey('home-top-controls-surface'),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: TapRegion(
                                groupId: _searchTapRegionGroup,
                                onTapOutside: (_) =>
                                    _dismissSearchSuggestions(),
                                child: GestureDetector(
                                  key: const ValueKey(
                                    'home-search-touch-target',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _searchFocusNode.requestFocus,
                                  child: SizedBox(
                                    height: 44,
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: GlassSurface(
                                        key: const ValueKey(
                                          'home-search-surface',
                                        ),
                                        borderRadius: 11,
                                        blurSigma: 24,
                                        color: Colors.transparent,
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
                                                textInputAction:
                                                    TextInputAction.search,
                                                maxLines: 1,
                                                cursorHeight: 18,
                                                onChanged: (_) {
                                                  _onSearchChanged(_query.text);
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
                                                  hintText:
                                                      controller.isJapaneseAsmr
                                                      ? '搜索 Japanese ASMR'
                                                      : '搜索 RJ 号、作品名或标签',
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
                                                  child: Icon(
                                                    Icons.search,
                                                    size: 17,
                                                  ),
                                                ),
                                              ),
                                              Positioned(
                                                right: 2,
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (_query
                                                            .text
                                                            .isNotEmpty ||
                                                        _searchFocusNode
                                                            .hasFocus)
                                                      IconButton(
                                                        key: const ValueKey(
                                                          'home-search-clear',
                                                        ),
                                                        tooltip:
                                                            _query.text.isEmpty
                                                            ? '关闭搜索历史'
                                                            : '清除搜索',
                                                        visualDensity:
                                                            VisualDensity
                                                                .compact,
                                                        constraints:
                                                            const BoxConstraints.tightFor(
                                                              width: 30,
                                                              height: 30,
                                                            ),
                                                        padding:
                                                            EdgeInsets.zero,
                                                        onPressed:
                                                            _clearOrDismissSearch,
                                                        icon: const Icon(
                                                          Icons.close,
                                                          size: 17,
                                                        ),
                                                      ),
                                                    if (controller
                                                                .selectedSource ==
                                                            'asmr-one' ||
                                                        controller
                                                            .isJapaneseAsmr)
                                                      Semantics(
                                                        button: true,
                                                        label:
                                                            _filterSemanticsLabel(
                                                              controller,
                                                            ),
                                                        child: Tooltip(
                                                          message:
                                                              _filterSemanticsLabel(
                                                                controller,
                                                              ),
                                                          child: IconButton(
                                                            key: const ValueKey(
                                                              'discover-open-filters',
                                                            ),
                                                            tooltip: null,
                                                            visualDensity:
                                                                VisualDensity
                                                                    .compact,
                                                            constraints:
                                                                const BoxConstraints.tightFor(
                                                                  width: 30,
                                                                  height: 30,
                                                                ),
                                                            padding:
                                                                EdgeInsets.zero,
                                                            onPressed: () =>
                                                                _openFilters(
                                                                  controller,
                                                                ),
                                                            icon: const Icon(
                                                              Icons.tune,
                                                              size: 17,
                                                            ),
                                                          ),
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
                            ),
                            const SizedBox(width: 6),
                            Semantics(
                              button: true,
                              label: _sourceSemanticsLabel(controller),
                              child: Tooltip(
                                message: _sourceSemanticsLabel(controller),
                                child: SizedBox(
                                  height: 44,
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: GlassSurface(
                                      borderRadius: 24,
                                      blurSigma: 24,
                                      color: _homeSourceGlassColor(
                                        context,
                                        controller.selectedSource,
                                      ),
                                      padding: const EdgeInsets.all(1),
                                      child: InkWell(
                                        key: const ValueKey(
                                          'home-switch-source',
                                        ),
                                        customBorder: const CircleBorder(),
                                        onTap: () => _selectSource(
                                          controller,
                                          controller.nextSource,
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
                                                    color: _homeSourceTint(
                                                      controller.selectedSource,
                                                    ).withValues(alpha: 0.82),
                                                    shape: BoxShape.circle,
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color: _homeSourceTint(
                                                          controller
                                                              .selectedSource,
                                                        ).withValues(alpha: 0.45),
                                                        blurRadius: 7,
                                                        spreadRadius: 1,
                                                      ),
                                                    ],
                                                  ),
                                                  child: SizedBox.square(
                                                    dimension: 11,
                                                    child: Center(
                                                      child: Text(
                                                        controller.selectedSource ==
                                                                'eara'
                                                            ? 'E'
                                                            : controller
                                                                  .isJapaneseAsmr
                                                            ? 'J'
                                                            : 'A',
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 7,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          height: 1,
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
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (showHomeTabs)
                        ValueListenableBuilder<bool>(
                          valueListenable: _homeTabsVisible,
                          builder: (context, visible, _) => AnimatedSize(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: AnimatedSlide(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              offset: visible
                                  ? Offset.zero
                                  : const Offset(0, -1.8),
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 140),
                                opacity: visible ? 1 : 0,
                                child: _homePageTabs(
                                  controller,
                                  pages: homeTabPages,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_searchFocusNode.hasFocus)
                Positioned(
                  top: safeAreaTop + 48,
                  left: 12,
                  right: 12,
                  child: TapRegion(
                    groupId: _searchTapRegionGroup,
                    child: _buildSearchSuggestionPanel(
                      context,
                      controller,
                      widget.settings?.settings.recentSearches ?? const [],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  _VisibleWorksSnapshot _visibleWorksFor({
    required DiscoverHomePage page,
    required String sourceKey,
    required List<SourceWork> sourceWorks,
    required String globalFilterText,
    required String contentLanguage,
  }) {
    final previous = _visibleWorksSnapshots[page];
    if (previous != null &&
        identical(previous.sourceWorks, sourceWorks) &&
        previous.sourceKey == sourceKey &&
        previous.globalFilterText == globalFilterText &&
        previous.contentLanguage == contentLanguage) {
      return previous;
    }

    final canAppendToPrevious =
        previous != null &&
        previous.sourceKey == sourceKey &&
        previous.globalFilterText == globalFilterText &&
        previous.contentLanguage == contentLanguage &&
        sourceWorks.length > previous.sourceWorks.length &&
        _hasSamePrefix(previous.sourceWorks, sourceWorks);
    final appendFrom = canAppendToPrevious ? previous : null;
    final startIndex = appendFrom?.sourceWorks.length ?? 0;
    final metadataById = <String, WorkCardMetadata>{
      if (appendFrom != null) ...appendFrom.metadataById,
    };
    final globalFilter = GlobalKeywordFilter.parse(globalFilterText);
    bool matches(SourceWork work) {
      final metadata = WorkCardMetadata.fromSourceWork(work);
      final matches =
          globalFilter.matches(
            title: work.title,
            rj: work.rj,
            tags: work.tags,
            voiceActors:
                metadata.valueFor(CardTagCategory.voiceActors)?.split(',') ??
                const [],
            circles:
                metadata.valueFor(CardTagCategory.circle)?.split(',') ??
                const [],
          ) &&
          ContentLanguageFilter.matches(
            choice: contentLanguage,
            metadata: metadata,
          );
      if (matches) metadataById[_workMetadataKey(work)] = metadata;
      return matches;
    }

    final works = <SourceWork>[
      if (appendFrom != null) ...appendFrom.works,
      for (final work in sourceWorks.skip(startIndex))
        if (matches(work)) work,
    ];
    final snapshot = _VisibleWorksSnapshot(
      sourceKey: sourceKey,
      sourceWorks: sourceWorks,
      globalFilterText: globalFilterText,
      contentLanguage: contentLanguage,
      works: List.unmodifiable(works),
      metadataById: Map.unmodifiable(metadataById),
      itemIds: List.unmodifiable([
        for (final work in works) '${work.sourceKey}:${work.sourceId}',
      ]),
    );
    _visibleWorksSnapshots[page] = snapshot;
    return snapshot;
  }

  bool _hasSamePrefix(List<SourceWork> prefix, List<SourceWork> values) {
    for (var index = 0; index < prefix.length; index++) {
      if (!identical(prefix[index], values[index])) return false;
    }
    return true;
  }

  void _selectHomePage(DiscoverHomePage page) {
    final controller = widget.controller;
    if (controller == null) return;
    _dismissSearchSuggestions();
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
    required Map<String, WorkCardMetadata> metadataById,
    required List<String> itemIds,
    required DiscoverController controller,
    required dynamic settings,
    required List<CardTagCategory> categoryOrder,
    required Set<CardTagCategory> visibleCategories,
    required int minimumCardWidth,
    required String globalFilterText,
    required String contentLanguage,
    required bool globalFilterHidesAll,
  }) => _HomeFeedPage(
    key: ValueKey('home-scroll-${page.name}'),
    onLoadMore: () => controller.loadMoreForPage(page),
    onUserScrollStart: _dismissSearchSuggestions,
    onScrollVisibilityChanged: _setHomeTabsVisible,
    hasNextPage: controller.hasNextPage,
    isLoading: controller.isLoading,
    isLoadingMore: controller.isLoadingMore,
    error: controller.error,
    isActivePage: controller.selectedHomePage == page,
    scrollStateKey: [
      page.name,
      controller.selectedSource,
      controller.queryFor(page),
      if (controller.isJapaneseAsmr) ...[
        controller.japaneseArchiveQueryFor(page).category.name,
        controller.japaneseArchiveQueryFor(page).sort.name,
        controller.japaneseArchiveQueryFor(page).tagSlug ?? '',
      ],
      controller.filtersFor(page).sort.apiKey,
      controller.filtersFor(page).direction.apiKey,
      controller.filtersFor(page).hasSubtitle,
      controller.filtersFor(page).translationOnly,
      controller.filtersFor(page).randomSeed,
    ].join('|'),
    resetKey: [
      page.name,
      controller.selectedSource,
      controller.feedGeneration,
      controller.queryFor(page),
      controller.filtersFor(page).sort.apiKey,
      controller.filtersFor(page).direction.apiKey,
      controller.filtersFor(page).hasSubtitle,
      controller.filtersFor(page).translationOnly,
      controller.filtersFor(page).randomSeed,
      globalFilterText,
      contentLanguage,
    ].join('|'),
    itemIds: itemIds,
    builder: (context, constraints, scrollController) {
      final hasWorks = works.isNotEmpty;
      final hasError = controller.error != null;
      final emptyFeedIsLoading =
          !hasWorks &&
          (controller.isLoading ||
              (controller.results.isEmpty &&
                  controller.hasNextPage &&
                  !hasError));
      _continueEmptyFeedIfNeeded(controller, page);
      final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
      final headerExtent = controller.selectedSource != 'eara'
          ? _homeHeaderExtent
          : _homeSearchExtent;
      final slivers = <Widget>[
        SliverToBoxAdapter(
          child: SizedBox(
            height: MediaQuery.paddingOf(context).top + headerExtent,
          ),
        ),
        if (controller.isJapaneseAsmr && controller.japaneseNotice != null)
          SliverToBoxAdapter(
            child: MaterialBanner(
              content: Text(controller.japaneseNotice!),
              actions: [
                TextButton(
                  onPressed: controller.retryAction,
                  child: const Text('重试'),
                ),
              ],
            ),
          )
        else if (hasError && controller.results.isEmpty)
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
        if (!hasWorks && !emptyFeedIsLoading)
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
        if (emptyFeedIsLoading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              key: ValueKey('home-empty-feed-loading'),
              child: CircularProgressIndicator(),
            ),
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
                unawaited(controller.ensureCardDuration(result));
                return WorkCard(
                  key: ValueKey(
                    'home-feed-work-${result.sourceKey}-${result.sourceId}',
                  ),
                  work: result,
                  cardMetadata: metadataById[_workMetadataKey(result)],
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
                    _searchText(tag, controller);
                  },
                  onJapaneseTagTap: controller.isJapaneseAsmr
                      ? (tag) => _onJapaneseTagTap(tag, result, controller)
                      : null,
                  onAgeTap: (age) => _onAgeTagTap(age, controller),
                  onEditionTap: (rj) => _searchRelatedRj(controller, rj),
                  onCoverFileLoaded: (file) {
                    unawaited(controller.cacheCardThumbnail(result, file));
                  },
                  onTap: controller.isJapaneseAsmr || widget.library != null
                      ? () => _openWork(controller, result)
                      : null,
                );
              },
            ),
          ),
        if (hasWorks && controller.hasNextPage && !controller.isLoading)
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
        onRefresh: () => controller.isJapaneseAsmr
            ? controller.refreshHomePage(page)
            : page == DiscoverHomePage.warehouse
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

  void _continueEmptyFeedIfNeeded(
    DiscoverController controller,
    DiscoverHomePage page,
  ) {
    if ((!controller.isJapaneseAsmr && page != DiscoverHomePage.warehouse) ||
        controller.selectedHomePage != page ||
        controller.results.isNotEmpty ||
        controller.isLoading ||
        controller.isLoadingMore ||
        !controller.hasNextPage ||
        controller.error != null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(widget.controller, controller) ||
          controller.selectedHomePage != page ||
          controller.results.isNotEmpty ||
          controller.isLoading ||
          controller.isLoadingMore ||
          !controller.hasNextPage ||
          controller.error != null) {
        return;
      }
      unawaited(controller.loadMoreForPage(page));
    });
  }

  Widget _buildRecommendationPage({
    required DiscoverHomePage page,
    required List<SourceWork> works,
    required Map<String, WorkCardMetadata> metadataById,
    required List<String> itemIds,
    required dynamic settings,
    required List<CardTagCategory> categoryOrder,
    required Set<CardTagCategory> visibleCategories,
    required bool enabled,
    required bool loading,
    required bool loadingMore,
    required bool hasNextPage,
    required String? error,
    required DiscoverController controller,
    required String globalFilterText,
    required String contentLanguage,
  }) => _HomeFeedPage(
    key: ValueKey('home-scroll-${page.name}'),
    onLoadMore: () => controller.loadMoreForPage(page),
    onUserScrollStart: _dismissSearchSuggestions,
    onScrollVisibilityChanged: _setHomeTabsVisible,
    hasNextPage: hasNextPage,
    isLoading: loading,
    isLoadingMore: loadingMore,
    error: error,
    isActivePage: controller.selectedHomePage == page,
    scrollStateKey: [
      page.name,
      controller.selectedSource,
      controller.queryFor(page),
      controller.filtersFor(page).sort.apiKey,
      controller.filtersFor(page).direction.apiKey,
      controller.filtersFor(page).hasSubtitle,
      controller.filtersFor(page).translationOnly,
      controller.filtersFor(page).randomSeed,
    ].join('|'),
    resetKey: [
      page.name,
      controller.selectedSource,
      controller.feedGeneration,
      controller.queryFor(page),
      controller.filtersFor(page).sort.apiKey,
      controller.filtersFor(page).direction.apiKey,
      controller.filtersFor(page).hasSubtitle,
      controller.filtersFor(page).translationOnly,
      controller.filtersFor(page).randomSeed,
      globalFilterText,
      contentLanguage,
    ].join('|'),
    itemIds: itemIds,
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
                  itemBuilder: (context, index) {
                    final work = visibleWorks[index];
                    return WorkCard(
                      key: ValueKey(
                        'home-feed-work-${work.sourceKey}-${work.sourceId}',
                      ),
                      work: work,
                      cardMetadata: metadataById[_workMetadataKey(work)],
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
                        _searchText(tag, controller);
                      },
                      onJapaneseTagTap: controller.isJapaneseAsmr
                          ? (tag) => _onJapaneseTagTap(tag, work, controller)
                          : null,
                      onAgeTap: (age) => _onAgeTagTap(age, controller),
                      onEditionTap: (rj) => _searchRelatedRj(controller, rj),
                      onCoverFileLoaded: (file) {
                        unawaited(controller.cacheCardThumbnail(work, file));
                      },
                      onTap: () => _openWork(controller, work),
                    );
                  },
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

  Widget _homePageTabs(
    DiscoverController controller, {
    required List<DiscoverHomePage> pages,
  }) => LayoutBuilder(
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
              for (final page in pages)
                Expanded(
                  child: _HomePageTab(
                    page: page,
                    selected: controller.selectedHomePage == page,
                    isJapaneseAsmr: controller.isJapaneseAsmr,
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
    if (controller.isJapaneseAsmr) {
      await _openJapaneseAsmrFilters(controller);
      return;
    }
    final initialFilters = controller.filters;
    var draftFilters = initialFilters;
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: '关闭排序与筛选',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(dialogContext);
        final width = (size.width * 0.58).clamp(200.0, 480.0).toDouble();
        final maxHeight = (size.height * 0.72).clamp(320.0, 620.0).toDouble();
        final isCatalogPage =
            controller.selectedSource == 'asmr-one' &&
            controller.selectedHomePage == DiscoverHomePage.warehouse;
        final supportsSubtitleFilter = controller.selectedSource == 'asmr-one';
        return SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 48, 8, 8),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: width,
                  maxHeight: maxHeight,
                ),
                child: Material(
                  key: const ValueKey('discover-filter-panel-surface'),
                  color: Theme.of(dialogContext).colorScheme.surface.withValues(
                    alpha: Theme.of(dialogContext).brightness == Brightness.dark
                        ? 0.72
                        : 0.84,
                  ),
                  elevation: 4,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: GlassSurface(
                    borderRadius: 18,
                    blurSigma: 18,
                    color: Colors.transparent,
                    padding: const EdgeInsets.all(8),
                    child: RepaintBoundary(
                      child: SingleChildScrollView(
                        child: _CatalogFilterSheet(
                          initial: initialFilters,
                          onChanged: (value) {
                            draftFilters = value;
                            if (!_sameCatalogFilters(initialFilters, value)) {
                              unawaited(controller.setFilters(value));
                            }
                          },
                          sortingEnabled: isCatalogPage,
                          subtitleFilterEnabled: supportsSubtitleFilter,
                          translationFilterEnabled: isCatalogPage,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: ScaleTransition(
              alignment: Alignment.topRight,
              scale: Tween<double>(begin: 0.96, end: 1).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
              child: child,
            ),
          ),
    );
    if (!mounted || _sameCatalogFilters(controller.filters, draftFilters)) {
      return;
    }
    await controller.setFilters(draftFilters);
  }

  Future<void> _openJapaneseAsmrFilters(DiscoverController controller) async {
    _dismissSearchSuggestions();
    final page = controller.selectedHomePage;
    final initial = controller.japaneseArchiveQuery;
    final selected = await showGeneralDialog<JapaneseAsmrBrowseQuery>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: '关闭 Japanese ASMR 筛选',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(dialogContext);
        final width = (size.width * 0.72).clamp(260.0, 520.0).toDouble();
        final maxHeight = (size.height * 0.78).clamp(360.0, 700.0).toDouble();
        return SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 48, 8, 8),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: width,
                  maxHeight: maxHeight,
                ),
                child: Material(
                  key: const ValueKey('japanese-asmr-filter-panel-surface'),
                  color: Theme.of(dialogContext).colorScheme.surface,
                  elevation: 5,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: SingleChildScrollView(
                      child: _JapaneseAsmrFilterSheet(
                        initial: initial,
                        onSelected: (value) =>
                            Navigator.of(dialogContext).pop(value),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: ScaleTransition(
              alignment: Alignment.topRight,
              scale: Tween<double>(begin: 0.96, end: 1).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
              child: child,
            ),
          ),
    );
    if (!mounted ||
        selected == null ||
        !identical(widget.controller, controller) ||
        !controller.isJapaneseAsmr ||
        controller.selectedHomePage != page) {
      return;
    }
    _query.clear();
    _editingQuery = false;
    await controller.setJapaneseArchiveQuery(selected);
  }

  void _selectSource(DiscoverController controller, String sourceKey) {
    _dismissSearchSuggestions();
    _setHomeTabsVisible(true);
    _query.clear();
    _editingQuery = false;
    controller.selectSource(sourceKey);
  }

  void _setHomeTabsVisible(bool visible) {
    if (_homeTabsVisible.value == visible || !mounted) return;
    _homeTabsVisible.value = visible;
  }

  void _handleForwardSwipeStart(
    PointerDownEvent event, {
    required int lastPageIndex,
  }) {
    if (_forwardSwipePointer != null) return;
    _forwardSwipePointer = event.pointer;
    _forwardSwipeOrigin = event.position;
    _forwardSwipeStartedAtEnd =
        (_pageController.page ?? _pageController.initialPage) >=
        lastPageIndex - 0.05;
    _forwardSwipeTriggered = false;
  }

  void _handleForwardSwipeMove(PointerMoveEvent event) {
    if (event.pointer != _forwardSwipePointer ||
        _forwardSwipeOrigin == null ||
        !_forwardSwipeStartedAtEnd ||
        _forwardSwipeTriggered) {
      return;
    }
    final delta = event.position - _forwardSwipeOrigin!;
    if (delta.dx <= -72 && delta.dx.abs() > delta.dy.abs() * 1.2) {
      _forwardSwipeTriggered = true;
    }
  }

  void _handleForwardSwipeEnd(PointerEvent event) {
    if (event.pointer != _forwardSwipePointer) return;
    final shouldForwardSwipe =
        event is PointerUpEvent && _forwardSwipeTriggered;
    _forwardSwipePointer = null;
    _forwardSwipeOrigin = null;
    _forwardSwipeStartedAtEnd = false;
    _forwardSwipeTriggered = false;
    if (!shouldForwardSwipe) return;

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) widget.onSwipePastLastPage?.call();
      })
      ..scheduleFrame();
  }

  String _filterSemanticsLabel(DiscoverController controller) {
    if (controller.isJapaneseAsmr) {
      final query = controller.japaneseArchiveQuery;
      final popular = controller.selectedHomePage == DiscoverHomePage.popular;
      final defaultSort = popular
          ? JapaneseAsmrSortMode.popularAllTime
          : JapaneseAsmrSortMode.recent;
      final active =
          query.keyword.isEmpty &&
          (query.category != JapaneseAsmrCategoryFilter.all ||
              query.sort != defaultSort ||
              query.tagSlug != null);
      final title = popular ? 'Japanese ASMR 热门时段' : 'Japanese ASMR 分类、分级与排序';
      return active ? '$title，已启用筛选' : title;
    }
    final active = !_sameCatalogFilters(
      controller.filters,
      const CatalogFilters(),
    );
    return active ? '筛选与排序，已启用筛选' : '筛选与排序';
  }

  String _sourceSemanticsLabel(DiscoverController controller) {
    final sourceName = sourceDisplayName(controller.selectedSource);
    return '当前数据源：$sourceName。点击切换，长按选择数据源';
  }

  Color _homeGlassColor(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Colors.white.withValues(alpha: isDark ? 0.09 : 0.16);
  }

  Color _homeSourceTint(String sourceKey) => switch (sourceKey) {
    'eara' => const Color(0xFFC2185B),
    japaneseAsmrSourceKey => japaneseAsmrSourceTint,
    _ => const Color(0xFF168EF2),
  };

  Color _homeSourceGlassColor(BuildContext context, String sourceKey) {
    final tint = _homeSourceTint(sourceKey);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Color.alphaBlend(
      tint.withValues(alpha: isDark ? 0.16 : 0.10),
      _homeGlassColor(context),
    );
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
              for (final sourceKey in controller.availableSources)
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    key: ValueKey('source-choice-$sourceKey'),
                    title: Text(sourceDisplayName(sourceKey)),
                    trailing: controller.selectedSource == sourceKey
                        ? const Icon(Icons.check_circle)
                        : null,
                    onTap: () => Navigator.pop(context, sourceKey),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) _selectSource(controller, selected);
  }

  void _searchRelatedRj(DiscoverController controller, String rj) {
    _query.value = TextEditingValue(
      text: rj,
      selection: TextSelection.collapsed(offset: rj.length),
    );
    _editingQuery = false;
    _searchFocusNode.unfocus();
    unawaited(controller.search(rj));
  }

  Future<void> _openWork(DiscoverController controller, SourceWork item) async {
    final library = widget.library;
    if (library == null && item.sourceKey != japaneseAsmrSourceKey) return;
    final navigationKey = '${item.sourceKey}:${item.sourceId}';
    if (!DetailNavigationGate.shared.tryEnter(navigationKey)) return;
    final translationService = TranslationServiceScope.maybeOf(context);
    try {
      if (item.sourceKey == japaneseAsmrSourceKey) {
        final catalog = controller.japaneseAsmr;
        final entry = controller.japaneseEntryFor(item);
        if (catalog == null || entry == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: workDetailRouteName),
            builder: (detailContext) {
              final detail = JapaneseAsmrDetailScreen(
                entry: entry,
                loadCachedDetail: () => catalog.readDetail(entry),
                loadDetail: () => catalog.refreshDetail(entry),
                displayTags: catalog.displayTags,
                displayVoiceActors: catalog.displayVoiceActors,
                onSubmitComment:
                    ({required postId, required author, required comment}) =>
                        catalog.repository.submitComment(
                          postId: postId,
                          author: author,
                          comment: comment,
                        ),
                onPlay: widget.playback == null
                    ? null
                    : (article, {initialPosition}) async {
                        final source = catalog.sourceForDetail(article);
                        final tracks = audioTracksForSource(
                          source,
                          workTitle: source.title,
                        );
                        final result = await widget.playback!
                            .playQueueWhenReady(
                              tracks,
                              restoreSavedPosition: true,
                              initialPosition: initialPosition,
                            );
                        if (result != QueueLoadResult.loaded) {
                          throw StateError(
                            widget.playback!.errorMessage ?? '无法启动音频播放',
                          );
                        }
                      },
                onDownload: (article) async {
                  final source = catalog.sourceForDetail(article);
                  final work = Work(
                    rj: source.rj,
                    title: source.title,
                    sourceWorks: [source],
                    isFavorite: false,
                  );
                  final track = source.tracks.single;
                  final uri = Uri.parse(track.streamUrl ?? track.downloadUrl!);
                  final extension = uri.pathSegments.last.split('.').last;
                  final relativePath = mediaRelativePath(
                    sourceName: sourceDisplayName(source.sourceKey),
                    rj: mediaDownloadWorkDirectoryId(source),
                    parentFolders: const [],
                    fileName:
                        '${safeMediaPathSegment(source.title, fallback: 'main-audio')}.$extension',
                  );
                  await mediaDownloadService.enqueue(
                    mediaDownloadRequestForTrack(
                      source: source,
                      track: track,
                      work: work,
                      relativePath: relativePath,
                      headers: await _japaneseAsmrMediaHeaders(
                        widget.mediaHeaders,
                        source.sourceKey,
                        uri,
                      ),
                    ),
                  );
                },
                resolveLocalWork: library == null
                    ? null
                    : (article) => library.works.getWork(article.rj!),
                onOpenLocalWork: library == null
                    ? null
                    : (work) => _openLinkedJapaneseWork(
                        detailContext,
                        controller,
                        work,
                      ),
              );
              return translationService == null
                  ? detail
                  : TranslationServiceScope(
                      service: translationService,
                      child: detail,
                    );
            },
          ),
        );
        return;
      }
      final work = _workForCard(library!.libraryWorkByRj(item.rj), item);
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
            onLoadSimilarWorks: (work) async =>
                (await controller.source.recommendationsForWork(work)).items,
            onFindAsmrOneWorkByRj: controller.findAsmrOneWorkByRj,
            developerLogs: controller.developerLogs,
            mediaHeaders: widget.mediaHeaders,
            account: widget.account,
            favoriteSourceKey: item.sourceKey,
          ),
        ),
      );
    } catch (error) {
      final logs = controller.developerLogs;
      if (logs != null) {
        unawaited(
          logs
              .record(
                '打开作品失败 source=${item.sourceKey} '
                'sourceId=${item.sourceId} errorType=${error.runtimeType}',
                level: DeveloperLogLevel.warning,
              )
              .catchError((_) {}),
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('打开作品失败，请稍后重试')));
      }
    } finally {
      DetailNavigationGate.shared.leave(navigationKey);
    }
  }

  Future<void> _openLinkedJapaneseWork(
    BuildContext detailContext,
    DiscoverController controller,
    Work work,
  ) async {
    final library = widget.library;
    if (library == null || !detailContext.mounted || !mounted) return;
    final preferred = work.sourceWorks
        .where((source) => source.sourceKey != japaneseAsmrSourceKey)
        .firstOrNull;
    await Navigator.of(detailContext).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: workDetailRouteName),
        builder: (_) => WorkDetailScreen(
          work: work,
          repository: library.works,
          onChanged: library.load,
          playback: widget.playback,
          initialSourceKey: preferred?.sourceKey ?? japaneseAsmrSourceKey,
          onLoadSourceTracks: controller.openWork,
          onLoadSimilarWorks: (work) async =>
              (await controller.source.recommendationsForWork(work)).items,
          onFindAsmrOneWorkByRj: controller.findAsmrOneWorkByRj,
          developerLogs: controller.developerLogs,
          mediaHeaders: widget.mediaHeaders,
          account: widget.account,
          favoriteSourceKey: japaneseAsmrSourceKey,
        ),
      ),
    );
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

Future<Map<String, String>> _japaneseAsmrMediaHeaders(
  MediaHeadersLoader? loader,
  String sourceKey,
  Uri uri,
) async => await loader?.call(sourceKey, uri) ?? const {};

class _VisibleWorksSnapshot {
  const _VisibleWorksSnapshot({
    required this.sourceKey,
    required this.sourceWorks,
    required this.globalFilterText,
    required this.contentLanguage,
    required this.works,
    required this.metadataById,
    required this.itemIds,
  });

  final String sourceKey;
  final List<SourceWork> sourceWorks;
  final String globalFilterText;
  final String contentLanguage;
  final List<SourceWork> works;
  final Map<String, WorkCardMetadata> metadataById;
  final List<String> itemIds;
}

class _SearchTermSuggestion {
  const _SearchTermSuggestion({
    this.kind,
    this.title,
    this.japaneseTag,
    required this.value,
  });

  final CatalogTermKind? kind;
  final String? title;
  final JapaneseAsmrTag? japaneseTag;
  final String value;
}

class _HomePageTab extends StatelessWidget {
  const _HomePageTab({
    required this.page,
    required this.selected,
    required this.isJapaneseAsmr,
    required this.onTap,
  });

  final DiscoverHomePage page;
  final bool selected;
  final bool isJapaneseAsmr;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = switch (page) {
      DiscoverHomePage.warehouse => isJapaneseAsmr ? '最新' : '全部',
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
    required this.onUserScrollStart,
    required this.onScrollVisibilityChanged,
    required this.hasNextPage,
    required this.isLoading,
    required this.isLoadingMore,
    required this.error,
    required this.isActivePage,
    required this.scrollStateKey,
    required this.resetKey,
    required this.itemIds,
    required this.builder,
  });

  final Future<void> Function() onLoadMore;
  final VoidCallback onUserScrollStart;
  final ValueChanged<bool> onScrollVisibilityChanged;
  final bool hasNextPage;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final bool isActivePage;
  final String scrollStateKey;
  final String resetKey;
  final List<String> itemIds;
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
  late String _observedResetKey;
  late String _observedScrollStateKey;
  late List<String> _observedItemIds;
  final Map<String, double> _savedScrollOffsets = {};
  bool _preloadCheckScheduled = false;
  bool _loadingMore = false;
  bool _restoringScrollOffset = false;
  String? _pendingScrollRestoreKey;
  var _scrollRestoreGeneration = 0;
  double _lastScrollPixels = 0;

  @override
  void initState() {
    super.initState();
    _observedResetKey = widget.resetKey;
    _observedScrollStateKey = widget.scrollStateKey;
    // IDs come from the immutable _VisibleWorksSnapshot. Sharing this list
    // keeps repeated loading notifications from copying or scanning the feed.
    _observedItemIds = widget.itemIds;
    _scrollController = ScrollController()..addListener(_checkLoadMore);
  }

  @override
  void didUpdateWidget(covariant _HomeFeedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Capture the current offset before a loading state removes the old results,
    // then restore the destination after its replacement data arrives.
    if (widget.scrollStateKey != _observedScrollStateKey) {
      if (_scrollController.hasClients) {
        _savedScrollOffsets[_observedScrollStateKey] =
            _scrollController.position.pixels;
      }
      final nextScrollStateKey = widget.scrollStateKey;
      _observedScrollStateKey = nextScrollStateKey;
      if (widget.isLoading) {
        _pendingScrollRestoreKey = nextScrollStateKey;
      } else {
        _pendingScrollRestoreKey = null;
        _restoreScrollState(nextScrollStateKey);
      }
      while (_savedScrollOffsets.length > 12) {
        _savedScrollOffsets.remove(_savedScrollOffsets.keys.first);
      }
    } else if (!widget.isLoading &&
        _pendingScrollRestoreKey == widget.scrollStateKey) {
      _pendingScrollRestoreKey = null;
      _restoreScrollState(widget.scrollStateKey);
    }
    final reset = widget.resetKey != _observedResetKey;
    final previousItemCount = _observedItemIds.length;
    final itemCount = widget.itemIds.length;
    final becameActive = !oldWidget.isActivePage && widget.isActivePage;
    _observedResetKey = widget.resetKey;
    _observedItemIds = widget.itemIds;
    if (reset || itemCount != previousItemCount || becameActive) {
      _schedulePreloadCheck();
    }
  }

  void _restoreScrollState(String scrollStateKey) {
    final restoreOffset = _savedScrollOffsets[scrollStateKey];
    final restoreGeneration = ++_scrollRestoreGeneration;
    // Masonry slivers can correct a restored offset during their first layout.
    _restoringScrollOffset = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || restoreGeneration != _scrollRestoreGeneration) return;
      if (widget.scrollStateKey == scrollStateKey &&
          _scrollController.hasClients) {
        final position = _scrollController.position;
        _scrollController.jumpTo(
          (restoreOffset ?? position.minScrollExtent).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      }
      setState(() => _restoringScrollOffset = false);
    });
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
    if (!_scrollController.hasClients || _restoringScrollOffset) {
      return;
    }
    final position = _scrollController.position;
    final pixels = position.pixels;
    if (widget.isActivePage) {
      if (pixels <= 0) {
        widget.onScrollVisibilityChanged(true);
      } else if (pixels > 160 && pixels > _lastScrollPixels + 0.5) {
        widget.onScrollVisibilityChanged(false);
      } else if (pixels < _lastScrollPixels - 0.5) {
        widget.onScrollVisibilityChanged(true);
      }
    }
    _lastScrollPixels = pixels;
    _schedulePreloadCheck();
  }

  bool get _canCheckPreload =>
      widget.isActivePage &&
      widget.itemIds.isNotEmpty &&
      widget.hasNextPage &&
      !widget.isLoading &&
      !widget.isLoadingMore &&
      widget.error == null &&
      !_loadingMore;

  void _checkLoadMoreAfterLayout() {
    if (!_scrollController.hasClients ||
        _restoringScrollOffset ||
        !_canCheckPreload) {
      return;
    }
    final position = _scrollController.position;
    if (position.extentAfter <= position.viewportDimension) {
      unawaited(_loadMore());
    }
  }

  void _schedulePreloadCheck() {
    if (!_canCheckPreload || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.viewportDimension <= 0 ||
        position.extentAfter > position.viewportDimension ||
        _preloadCheckScheduled) {
      return;
    }
    _preloadCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadCheckScheduled = false;
      if (mounted) _checkLoadMoreAfterLayout();
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    _loadingMore = true;
    try {
      await widget.onLoadMore();
    } finally {
      _loadingMore = false;
      _schedulePreloadCheck();
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      widget.onUserScrollStart();
    }
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.forward) {
        widget.onScrollVisibilityChanged(true);
      } else if (notification.direction == ScrollDirection.reverse &&
          notification.metrics.pixels > 160) {
        widget.onScrollVisibilityChanged(false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, constraints) => Offstage(
        key: const ValueKey('home-feed-scroll-restoring'),
        offstage: _restoringScrollOffset,
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: widget.builder(context, constraints, _scrollController),
        ),
      ),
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

class _JapaneseAsmrFilterSheet extends StatelessWidget {
  const _JapaneseAsmrFilterSheet({
    required this.initial,
    required this.onSelected,
  });

  final JapaneseAsmrBrowseQuery initial;
  final ValueChanged<JapaneseAsmrBrowseQuery> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final showSelection = initial.keyword.isEmpty;
    const browseGroups = <(String, List<JapaneseAsmrSortMode>)>[
      (
        '发布日期与标题',
        [
          JapaneseAsmrSortMode.recent,
          JapaneseAsmrSortMode.oldest,
          JapaneseAsmrSortMode.titleAscending,
          JapaneseAsmrSortMode.titleDescending,
        ],
      ),
      (
        '评论',
        [
          JapaneseAsmrSortMode.commentsWeek,
          JapaneseAsmrSortMode.commentsTwoWeeks,
          JapaneseAsmrSortMode.commentsMonth,
          JapaneseAsmrSortMode.commentsSixMonths,
          JapaneseAsmrSortMode.commentsYear,
          JapaneseAsmrSortMode.commentsAllTime,
        ],
      ),
    ];
    Widget sortOption(JapaneseAsmrSortMode sort) => _japaneseFilterOption(
      context,
      key: ValueKey('japanese-asmr-sort-${sort.name}'),
      label: sort.label,
      selected: showSelection && initial.sort == sort,
      colors: colors,
      onTap: () => onSelected(
        JapaneseAsmrBrowseQuery(
          category: initial.category,
          sort: sort,
          tagSlug: initial.tagSlug,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _japaneseFilterHeading(context, 'Rating'),
        Wrap(
          spacing: 4,
          runSpacing: 2,
          children: [
            for (final category in JapaneseAsmrCategoryFilter.values)
              _japaneseFilterOption(
                context,
                key: ValueKey('japanese-asmr-rating-${category.name}'),
                label: category.label,
                selected: showSelection && initial.category == category,
                colors: colors,
                onTap: () => onSelected(
                  JapaneseAsmrBrowseQuery(
                    category: category,
                    sort: initial.sort,
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Divider(
            height: 1,
            color: colors.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        _japaneseFilterHeading(context, '热门时段'),
        for (final sort in JapaneseAsmrSortMode.values)
          if (sort.isPopular) sortOption(sort),
        _japaneseFilterHeading(context, 'Sort posts by'),
        for (final (heading, sorts) in browseGroups) ...[
          _japaneseFilterSubheading(context, heading),
          for (final sort in sorts) sortOption(sort),
        ],
      ],
    );
  }
}

Widget _japaneseFilterHeading(BuildContext context, String label) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 2, 4, 5),
  child: Text(
    label,
    style: Theme.of(context).textTheme.titleSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurface,
      fontWeight: FontWeight.w700,
    ),
  ),
);

Widget _japaneseFilterSubheading(BuildContext context, String label) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 5, 4, 1),
  child: Text(
    label,
    style: Theme.of(context).textTheme.labelMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    ),
  ),
);

Widget _japaneseFilterOption(
  BuildContext context, {
  required Key key,
  required String label,
  required bool selected,
  required ColorScheme colors,
  required VoidCallback onTap,
}) {
  final foreground = selected ? colors.onPrimary : colors.onSurface;
  return Material(
    color: Colors.transparent,
    child: InkWell(
      key: key,
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.72)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 15,
              color: foreground,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: foreground,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CatalogFilterSheet extends StatefulWidget {
  const _CatalogFilterSheet({
    required this.initial,
    required this.onChanged,
    required this.sortingEnabled,
    required this.subtitleFilterEnabled,
    required this.translationFilterEnabled,
  });

  final CatalogFilters initial;
  final ValueChanged<CatalogFilters> onChanged;
  final bool sortingEnabled;
  final bool subtitleFilterEnabled;
  final bool translationFilterEnabled;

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
    final leftSortGroups = <(String, List<CatalogSortOption>)>[
      (
        '时间',
        const [CatalogSortOption.releaseDate, CatalogSortOption.collectionDate],
      ),
      (
        '评价',
        const [
          CatalogSortOption.userRating,
          CatalogSortOption.totalRating,
          CatalogSortOption.reviewCount,
        ],
      ),
    ];
    final rightSortGroups = <(String, List<CatalogSortOption>)>[
      (
        '属性',
        const [
          CatalogSortOption.sales,
          CatalogSortOption.price,
          CatalogSortOption.rjNumber,
          CatalogSortOption.ageRating,
        ],
      ),
      ('其他', const [CatalogSortOption.random]),
    ];

    Widget sortOption(CatalogSortOption option) => _choiceRow(
      key: ValueKey('discover-sort-${option.name}'),
      label: option.label,
      selected: _filters.sort == option,
      enabled: widget.sortingEnabled,
      colors: colors,
      onTap: () => _updateFilters(_filters.copyWith(sort: option)),
    );

    Widget sortGroup((String, List<CatalogSortOption>) group) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupLabel(group.$1, colors),
        for (final option in group.$2) sortOption(option),
        if (group.$2.contains(CatalogSortOption.random) &&
            widget.sortingEnabled &&
            _filters.sort == CatalogSortOption.random)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
            child: TextField(
              controller: _seed,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '随机种子',
                isDense: true,
              ),
              onChanged: (value) {
                final seed = int.tryParse(value);
                if (seed != null) {
                  _updateFilters(_filters.copyWith(randomSeed: seed));
                }
              },
            ),
          ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _groupLabel('方向', colors),
                  for (final direction in SortDirection.values)
                    _choiceRow(
                      key: ValueKey('discover-direction-${direction.name}'),
                      label: direction.label,
                      selected: _filters.direction == direction,
                      enabled: widget.sortingEnabled,
                      colors: colors,
                      onTap: () => _updateFilters(
                        _filters.copyWith(direction: direction),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _groupLabel('筛选', colors),
                  _choiceRow(
                    key: const ValueKey('discover-subtitle-filter'),
                    label: '仅字幕',
                    selected: _filters.hasSubtitle,
                    enabled: widget.subtitleFilterEnabled,
                    colors: colors,
                    inMutuallyExclusiveGroup: false,
                    onTap: () => _updateFilters(
                      _filters.copyWith(hasSubtitle: !_filters.hasSubtitle),
                    ),
                  ),
                  _choiceRow(
                    key: const ValueKey('discover-translation-filter'),
                    label: '翻译版',
                    selected: _filters.translationOnly,
                    enabled: widget.translationFilterEnabled,
                    colors: colors,
                    inMutuallyExclusiveGroup: false,
                    onTap: () => _updateFilters(
                      _filters.copyWith(
                        translationOnly: !_filters.translationOnly,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _sectionDivider(colors),
        const SizedBox(height: 6),
        KeyedSubtree(
          key: const ValueKey('discover-sort-grid'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final group in leftSortGroups) sortGroup(group),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final group in rightSortGroups) sortGroup(group),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choiceRow({
    required Key key,
    required String label,
    required bool selected,
    required bool enabled,
    required ColorScheme colors,
    bool inMutuallyExclusiveGroup = true,
    required VoidCallback onTap,
  }) {
    final foreground = selected
        ? colors.onPrimary
        : enabled
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: 0.38);
    return Semantics(
      button: true,
      enabled: enabled,
      checked: selected,
      inMutuallyExclusiveGroup: inMutuallyExclusiveGroup,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(8),
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: selected
                  ? colors.primary.withValues(alpha: 0.56)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SizedBox(
              height: 30,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontSize: 14,
                      height: 1.0,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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

  Widget _groupLabel(String label, ColorScheme colors) => Padding(
    padding: const EdgeInsets.only(left: 8, bottom: 2),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        label,
        style: TextStyle(
          color: colors.onSurfaceVariant.withValues(alpha: 0.78),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget _sectionDivider(ColorScheme colors) => Divider(
    height: 1,
    thickness: 1,
    indent: 4,
    endIndent: 4,
    color: colors.outlineVariant.withValues(alpha: 0.65),
  );
}
