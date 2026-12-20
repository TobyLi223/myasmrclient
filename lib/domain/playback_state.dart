class PlaybackState {
  const PlaybackState({
    required this.rj,
    required this.sourceKey,
    required this.sourceId,
    required this.trackKey,
    required this.position,
    required this.updatedAt,
  });

  final String rj;
  final String sourceKey;
  final String sourceId;
  final String trackKey;
  final Duration position;
  final DateTime updatedAt;
}
