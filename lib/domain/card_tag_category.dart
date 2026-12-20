enum CardTagCategory {
  tags('TAGS', '标签'),
  classification('CLASSIFICATION', '分类'),
  subtitle('SUBTITLE', '字幕'),
  age('AGE', '年龄分级'),
  releaseDate('RELEASE_DATE', '日期'),
  multilingual('MULTILINGUAL', '语种与翻译'),
  duration('DURATION', '时长'),
  circle('CIRCLE', '社团'),
  voiceActors('VAS', '声优'),
  price('PRICE', '售价'),
  downloads('DL_COUNT', '销售数量'),
  averageRating('RATE_AVERAGE_2DP', '总评价'),
  reviewCount('REVIEW_COUNT', '评论数量'),
  userRating('USER_RATING', '我的评价');

  const CardTagCategory(this.key, this.label);

  final String key;
  final String label;

  static const defaults = [
    tags,
    classification,
    subtitle,
    age,
    releaseDate,
    multilingual,
    duration,
    circle,
    voiceActors,
    price,
    downloads,
    averageRating,
    reviewCount,
    userRating,
  ];

  static CardTagCategory? fromKey(String key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return null;
  }
}
