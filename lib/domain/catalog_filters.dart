enum SortDirection {
  ascending('asc', '升序'),
  descending('desc', '降序');

  const SortDirection(this.apiKey, this.label);
  final String apiKey;
  final String label;
}

enum CatalogSortOption {
  releaseDate('release', '发布时间'),
  collectionDate('create_date', '收录时间'),
  sales('dl_count', '销量'),
  price('price', '价格'),
  userRating('rating', '我的评价'),
  totalRating('rate_average_2dp', '总评价'),
  reviewCount('review_count', '评论数量'),
  rjNumber('id', '作品 ID'),
  ageRating('nsfw', '年龄分级'),
  random('random', '随机排序');

  const CatalogSortOption(this.apiKey, this.label);
  final String apiKey;
  final String label;
}

class CatalogFilters {
  const CatalogFilters({
    this.sort = CatalogSortOption.collectionDate,
    this.direction = SortDirection.descending,
    this.hasSubtitle = false,
    this.translationOnly = false,
    this.randomSeed = 21,
  });

  final CatalogSortOption sort;
  final SortDirection direction;
  final bool hasSubtitle;
  final bool translationOnly;
  final int randomSeed;

  CatalogFilters copyWith({
    CatalogSortOption? sort,
    SortDirection? direction,
    bool? hasSubtitle,
    bool? translationOnly,
    int? randomSeed,
  }) => CatalogFilters(
    sort: sort ?? this.sort,
    direction: direction ?? this.direction,
    hasSubtitle: hasSubtitle ?? this.hasSubtitle,
    translationOnly: translationOnly ?? this.translationOnly,
    randomSeed: randomSeed ?? this.randomSeed,
  );

  Map<String, String> queryParameters({
    required int page,
    required int pageSize,
  }) => {
    'order': sort.apiKey,
    'sort': direction.apiKey,
    'page': '${page < 1 ? 1 : page}',
    'pageSize': '${pageSize < 1 ? 1 : pageSize}',
    'subtitle': hasSubtitle ? '1' : '0',
    'includeTranslationWorks': 'true',
    if (sort == CatalogSortOption.random) 'seed': '$randomSeed',
  };
}
