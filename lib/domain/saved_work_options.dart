enum ListeningState {
  marked('marked', '想听'),
  listening('listening', '正在收听'),
  listened('listened', '已听完'),
  replay('replay', '重听'),
  postponed('postponed', '稍后收听');

  const ListeningState(this.key, this.label);

  final String key;
  final String label;

  static ListeningState fromKey(String? key) => values.firstWhere(
    (value) => value.key == key,
    orElse: () => ListeningState.marked,
  );
}

enum SavedSortOption {
  updatedAt('updated_at', '最近更新'),
  userRating('userRating', '我的评价'),
  release('release', '发布时间'),
  reviewCount('review_count', '评论数量'),
  downloadCount('dl_count', '销售数量'),
  nsfw('nsfw', '年龄分级');

  const SavedSortOption(this.key, this.label);

  final String key;
  final String label;
}

enum SavedSortDirection {
  ascending('asc', '升序'),
  descending('desc', '降序');

  const SavedSortDirection(this.key, this.label);

  final String key;
  final String label;
}
