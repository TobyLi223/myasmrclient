import 'japanese_asmr_entry.dart';

final _unsafeTagSlug = RegExp(r'[/\\%?#\s\x00-\x1f\x7f]');

/// The sort and time-window combinations exposed by Japanese ASMR's archive
/// navigation. The values intentionally mirror the site's query contract.
enum JapaneseAsmrSortMode {
  recent(null, null, null, '最新'),
  oldest('date', 'asc', null, '最早'),
  titleAscending('title', 'asc', null, '标题升序'),
  titleDescending('title', 'desc', null, '标题降序'),
  popularRecent('post_views', 'desc', 'recent', '热门 · 最近'),
  popularWeek('post_views', 'desc', 'week', '热门 · 本周'),
  popularMonth('post_views', 'desc', 'month', '热门 · 本月'),
  popularSixMonths('post_views', 'desc', '6_months', '热门 · 近六个月'),
  popularYear('post_views', 'desc', 'year', '热门 · 本年'),
  popularAllTime('post_views', 'desc', null, '热门 · 全部时间'),
  commentsWeek('comment_count', 'desc', 'week', '评论 · 本周'),
  commentsTwoWeeks('comment_count', 'desc', '2_weeks', '评论 · 近两周'),
  commentsMonth('comment_count', 'desc', 'month', '评论 · 本月'),
  commentsSixMonths('comment_count', 'desc', '6_months', '评论 · 近六个月'),
  commentsYear('comment_count', 'desc', 'year', '评论 · 本年'),
  commentsAllTime('comment_count', 'desc', null, '评论 · 全部时间');

  const JapaneseAsmrSortMode(
    this.orderBy,
    this.order,
    this.dateWindow,
    this.label,
  );

  final String? orderBy;
  final String? order;
  final String? dateWindow;
  final String label;

  bool get isPopular => orderBy == 'post_views';

  Map<String, String> get queryParameters => {
    'orderby': ?orderBy,
    'order': ?order,
    'date': ?dateWindow,
  };
}

enum JapaneseAsmrCategoryFilter {
  all('', '全部分级', []),
  sfw('sfw', 'SFW / 全年龄', ['category', 'rating', 'sfw']),
  r15('r-15', 'R-15', ['category', 'rating', 'r-15']),
  maniax('maniax', 'NSFW / R18', ['category', 'rating', 'maniax']),
  yuri('yuri-girls-love', 'Yuri / Girls love / 百合', ['tag', 'yuri-girls-love']),
  otokoNoKo('otokonoko', 'Otoko no ko / 男の娘', ['category', 'otokonoko']),
  futanari('futanari', 'Futanari / フタナリ', ['category', 'futanari']),
  extreme('extreme', 'R-18G / グロ', ['category', 'rating', 'extreme']),
  hidden('hidden', '(/ω＼)', ['category', 'hidden']);

  const JapaneseAsmrCategoryFilter(this.slug, this.label, this.pathSegments);

  final String slug;
  final String label;
  final List<String> pathSegments;
}

/// A browse preset that can be temporarily replaced by a keyword search.
/// The site menu exposes search, categories, ratings, and sorted archives.
class JapaneseAsmrBrowseQuery {
  const JapaneseAsmrBrowseQuery({
    this.keyword = '',
    this.category = JapaneseAsmrCategoryFilter.all,
    this.sort = JapaneseAsmrSortMode.recent,
    this.tagSlug,
  });

  final String keyword;
  final JapaneseAsmrCategoryFilter category;
  final JapaneseAsmrSortMode sort;
  final String? tagSlug;

  JapaneseAsmrBrowseQuery withKeyword(String value) => JapaneseAsmrBrowseQuery(
    keyword: value.trim(),
    category: category,
    sort: sort,
    tagSlug: tagSlug,
  );

  Uri toUri({int page = 1}) {
    final search = keyword.trim();
    final hasCategory =
        search.isEmpty && category != JapaneseAsmrCategoryFilter.all;
    final slug = tagSlug?.trim();
    final tagArchive = search.isEmpty && slug != null && slug.isNotEmpty;
    if (tagArchive) {
      if (slug == '.' || slug == '..' || _unsafeTagSlug.hasMatch(slug)) {
        throw ArgumentError.value(tagSlug, 'tagSlug');
      }
    }
    final path = <String>[
      if (hasCategory) ...category.pathSegments,
      if (tagArchive) ...['tag', slug],
      if (page > 1) ...['page', '$page'],
    ];
    final queryParameters = search.isNotEmpty
        ? {'s': search}
        : sort.queryParameters;
    return japaneseAsmrHomeUri.replace(
      pathSegments: path.isEmpty ? null : [...path, ''],
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is JapaneseAsmrBrowseQuery &&
      other.keyword == keyword &&
      other.category == category &&
      other.sort == sort &&
      other.tagSlug == tagSlug;

  @override
  int get hashCode => Object.hash(keyword, category, sort, tagSlug);
}
