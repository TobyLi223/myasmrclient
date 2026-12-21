import 'source_work.dart';
import 'saved_work_options.dart';

class Work {
  const Work({
    required this.rj,
    required this.title,
    required this.sourceWorks,
    required this.isFavorite,
    this.isCloudFavorite = false,
    this.localFavoriteSources = const {},
    this.notes,
    this.personalRating,
    this.personalReview,
    this.favoritedAt,
    this.savedUpdatedAt,
    this.listeningState = ListeningState.marked,
  });

  final String rj;
  final String title;
  final List<SourceWork> sourceWorks;
  final bool isFavorite;
  final bool isCloudFavorite;
  final Set<String> localFavoriteSources;
  final String? notes;
  final double? personalRating;
  final String? personalReview;
  final DateTime? favoritedAt;
  final DateTime? savedUpdatedAt;
  final ListeningState listeningState;

  bool isFavoriteForSource(String? sourceKey) {
    if (sourceKey == 'asmr-one') {
      return isCloudFavorite || localFavoriteSources.contains('local');
    }
    if (sourceKey != null && localFavoriteSources.contains(sourceKey)) {
      return true;
    }
    if (localFavoriteSources.contains('local') &&
        (sourceKey == null ||
            sourceKey == 'local' ||
            localFavoriteSources.length == 1)) {
      return true;
    }
    return localFavoriteSources.isEmpty && isFavorite;
  }

  String favoriteSourceFor(String? sourceKey) {
    if (sourceKey == null || sourceKey == 'local') return 'local';
    if (sourceKey != 'asmr-one' &&
        localFavoriteSources.length == 1 &&
        localFavoriteSources.contains('local')) {
      return 'local';
    }
    return sourceKey;
  }
}
