import 'package:asmr_client/domain/catalog_filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('exposes catalog labels paired with their Kikoeru API dimensions', () {
    expect(
      CatalogSortOption.values
          .map((option) => (option.label, option.apiKey))
          .toList(),
      [
        ('发布时间', 'release'),
        ('收录时间', 'create_date'),
        ('销量', 'dl_count'),
        ('价格', 'price'),
        ('我的评价', 'rating'),
        ('总评价', 'rate_average_2dp'),
        ('评论数量', 'review_count'),
        ('作品 ID', 'id'),
        ('年龄分级', 'nsfw'),
        ('随机排序', 'random'),
      ],
    );
    expect(SortDirection.ascending.apiKey, 'asc');
    expect(SortDirection.descending.apiKey, 'desc');
  });

  test('serializes direction, subtitles, translation, and random seed', () {
    const filters = CatalogFilters(
      sort: CatalogSortOption.random,
      direction: SortDirection.ascending,
      hasSubtitle: true,
      translationOnly: true,
      randomSeed: 728,
    );

    expect(filters.queryParameters(page: 3, pageSize: 20), {
      'order': 'random',
      'sort': 'asc',
      'page': '3',
      'pageSize': '20',
      'subtitle': '1',
      'includeTranslationWorks': 'true',
      'seed': '728',
    });
  });

  test('translation-only filter is disabled by default', () {
    expect(const CatalogFilters().translationOnly, isFalse);
  });

  test('release and collection use distinct fields and preserve direction', () {
    expect(
      const CatalogFilters(
        sort: CatalogSortOption.releaseDate,
        direction: SortDirection.ascending,
      ).queryParameters(page: 1, pageSize: 20),
      {
        'order': 'release',
        'sort': 'asc',
        'page': '1',
        'pageSize': '20',
        'subtitle': '0',
        'includeTranslationWorks': 'true',
      },
    );
    expect(
      const CatalogFilters(
        sort: CatalogSortOption.collectionDate,
        direction: SortDirection.descending,
      ).queryParameters(page: 1, pageSize: 20),
      {
        'order': 'create_date',
        'sort': 'desc',
        'page': '1',
        'pageSize': '20',
        'subtitle': '0',
        'includeTranslationWorks': 'true',
      },
    );
  });
}
