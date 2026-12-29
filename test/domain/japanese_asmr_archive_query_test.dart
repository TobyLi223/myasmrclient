import 'package:asmr_client/domain/japanese_asmr_archive_query.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asmr_client/data/remote/japanese_asmr_url_policy.dart';

void main() {
  test('popular sort modes serialize the supported time windows', () {
    const cases = <(JapaneseAsmrSortMode, Map<String, String>)>[
      (
        JapaneseAsmrSortMode.popularRecent,
        {'orderby': 'post_views', 'order': 'desc', 'date': 'recent'},
      ),
      (
        JapaneseAsmrSortMode.popularWeek,
        {'orderby': 'post_views', 'order': 'desc', 'date': 'week'},
      ),
      (
        JapaneseAsmrSortMode.popularMonth,
        {'orderby': 'post_views', 'order': 'desc', 'date': 'month'},
      ),
      (
        JapaneseAsmrSortMode.popularSixMonths,
        {'orderby': 'post_views', 'order': 'desc', 'date': '6_months'},
      ),
      (
        JapaneseAsmrSortMode.popularYear,
        {'orderby': 'post_views', 'order': 'desc', 'date': 'year'},
      ),
      (
        JapaneseAsmrSortMode.popularAllTime,
        {'orderby': 'post_views', 'order': 'desc'},
      ),
    ];

    for (final (sort, expectedQuery) in cases) {
      final uri = JapaneseAsmrBrowseQuery(sort: sort).toUri();

      expect(uri.path, '/', reason: '$sort should target the archive root');
      expect(uri.queryParameters, expectedQuery, reason: '$sort');
    }
  });

  test(
    'rating and orientation filters target their published site archives',
    () {
      const cases = <(JapaneseAsmrCategoryFilter, String)>[
        (JapaneseAsmrCategoryFilter.sfw, '/category/rating/sfw/'),
        (JapaneseAsmrCategoryFilter.r15, '/category/rating/r-15/'),
        (JapaneseAsmrCategoryFilter.maniax, '/category/rating/maniax/'),
        (JapaneseAsmrCategoryFilter.yuri, '/tag/yuri-girls-love/'),
        (JapaneseAsmrCategoryFilter.otokoNoKo, '/category/otokonoko/'),
        (JapaneseAsmrCategoryFilter.futanari, '/category/futanari/'),
        (JapaneseAsmrCategoryFilter.extreme, '/category/rating/extreme/'),
        (JapaneseAsmrCategoryFilter.hidden, '/category/hidden/'),
      ];

      for (final (category, expectedPath) in cases) {
        final uri = JapaneseAsmrBrowseQuery(category: category).toUri();

        expect(uri.path, expectedPath, reason: '$category');
      }
    },
  );

  test('keyword search keeps the site form URL even over a browse filter', () {
    final uri = const JapaneseAsmrBrowseQuery(
      keyword: '  耳かき & 作品+  ',
      category: JapaneseAsmrCategoryFilter.r15,
      sort: JapaneseAsmrSortMode.popularMonth,
    ).toUri();

    expect(uri.path, '/');
    expect(uri.queryParameters, {'s': '耳かき & 作品+'});
    expect(uri.toString(), contains('%E8%80%B3%E3%81%8B%E3%81%8D'));
  });

  test('rating archive preserves sort on later pages', () {
    final uri = const JapaneseAsmrBrowseQuery(
      category: JapaneseAsmrCategoryFilter.r15,
      sort: JapaneseAsmrSortMode.popularMonth,
    ).toUri(page: 2);

    expect(uri.path, '/category/rating/r-15/page/2/');
    expect(uri.queryParameters, {
      'orderby': 'post_views',
      'order': 'desc',
      'date': 'month',
    });
  });

  test('category and tag archives preserve the selected sort', () {
    final categoryUri = const JapaneseAsmrBrowseQuery(
      category: JapaneseAsmrCategoryFilter.r15,
      sort: JapaneseAsmrSortMode.popularMonth,
    ).toUri(page: 2);
    final tagUri = const JapaneseAsmrBrowseQuery(
      tagSlug: 'man-middle-age',
      sort: JapaneseAsmrSortMode.titleDescending,
    ).toUri();

    expect(categoryUri.path, '/category/rating/r-15/page/2/');
    expect(categoryUri.queryParameters, {
      'orderby': 'post_views',
      'order': 'desc',
      'date': 'month',
    });
    expect(tagUri.path, '/tag/man-middle-age/');
    expect(tagUri.queryParameters, {'orderby': 'title', 'order': 'desc'});
  });

  test('archive pagination carries sort when the next link omits it', () {
    final current = Uri.parse(
      'https://japaneseasmr.com/category/rating/r-15/'
      '?orderby=post_views&order=desc&date=month',
    );
    final next = japaneseAsmrNextArchivePage(
      current,
      Uri.parse('https://japaneseasmr.com/category/rating/r-15/page/2/'),
    );

    expect(next?.path, '/category/rating/r-15/page/2/');
    expect(next?.queryParameters, {
      'orderby': 'post_views',
      'order': 'desc',
      'date': 'month',
    });
  });

  test('hidden category keeps its category archive on later pages', () {
    const query = JapaneseAsmrBrowseQuery(
      category: JapaneseAsmrCategoryFilter.hidden,
    );

    expect(query.toUri().path, '/category/hidden/');
    expect(query.toUri(page: 2).path, '/category/hidden/page/2/');
  });

  test('tag slugs survive pagination and temporary keyword searches', () {
    const query = JapaneseAsmrBrowseQuery(tagSlug: 'man-middle-age');

    expect(query.toUri().path, '/tag/man-middle-age/');
    expect(query.toUri(page: 2).path, '/tag/man-middle-age/page/2/');
    expect(query.withKeyword('test').toUri().queryParameters, {'s': 'test'});
    expect(query.withKeyword('').toUri().path, '/tag/man-middle-age/');
  });

  test('combined tag slugs use the site plus-separated archive path', () {
    const query = JapaneseAsmrBrowseQuery(tagSlug: 'whispering+healing');

    expect(
      query.toUri(),
      Uri.parse('https://japaneseasmr.com/tag/whispering+healing/'),
    );
  });

  test('tag archive slugs reject path-like input', () {
    expect(
      () =>
          const JapaneseAsmrBrowseQuery(tagSlug: '../category/hidden').toUri(),
      throwsArgumentError,
    );
  });

  test('default latest sort keeps the canonical home URI without a query', () {
    expect(
      const JapaneseAsmrBrowseQuery().toUri(),
      Uri.parse('https://japaneseasmr.com/'),
    );
  });

  test('comments support the two week window linked from the site menu', () {
    expect(
      const JapaneseAsmrBrowseQuery(sort: JapaneseAsmrSortMode.commentsTwoWeeks)
          .toUri(),
      Uri.parse(
        'https://japaneseasmr.com/?orderby=comment_count&order=desc&date=2_weeks',
      ),
    );
  });
}
