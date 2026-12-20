import 'track_node.dart';

class SourceWork {
  const SourceWork({
    required this.sourceKey,
    required this.sourceId,
    required this.rj,
    required this.title,
    this.coverUrl,
    this.pageUrl,
    this.metadataJson,
    this.tags = const [],
    this.duration,
    this.tracks = const [],
  });

  final String sourceKey;
  final String sourceId;
  final String rj;
  final String title;
  final String? coverUrl;
  final String? pageUrl;
  final String? metadataJson;
  final List<String> tags;
  final Duration? duration;
  final List<TrackNode> tracks;

  SourceWork copyWith({
    List<TrackNode>? tracks,
    List<String>? tags,
    Duration? duration,
  }) => SourceWork(
    sourceKey: sourceKey,
    sourceId: sourceId,
    rj: rj,
    title: title,
    coverUrl: coverUrl,
    pageUrl: pageUrl,
    metadataJson: metadataJson,
    tags: tags ?? this.tags,
    duration: duration ?? this.duration,
    tracks: tracks ?? this.tracks,
  );
}
