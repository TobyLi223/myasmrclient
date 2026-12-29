import 'dart:typed_data';

import 'track_node.dart';

class SourceWork {
  const SourceWork({
    required this.sourceKey,
    required this.sourceId,
    required this.rj,
    required this.title,
    this.coverUrl,
    this.thumbnailCoverUrl,
    this.thumbnailBytes,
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
  final String? thumbnailCoverUrl;
  final Uint8List? thumbnailBytes;
  final String? pageUrl;
  final String? metadataJson;
  final List<String> tags;
  final Duration? duration;
  final List<TrackNode> tracks;

  String? get cardCoverUrl => thumbnailCoverUrl ?? coverUrl;

  SourceWork copyWith({
    String? title,
    String? coverUrl,
    String? thumbnailCoverUrl,
    Uint8List? thumbnailBytes,
    String? pageUrl,
    String? metadataJson,
    List<TrackNode>? tracks,
    List<String>? tags,
    Duration? duration,
  }) => SourceWork(
    sourceKey: sourceKey,
    sourceId: sourceId,
    rj: rj,
    title: title ?? this.title,
    coverUrl: coverUrl ?? this.coverUrl,
    thumbnailCoverUrl: thumbnailCoverUrl ?? this.thumbnailCoverUrl,
    thumbnailBytes: thumbnailBytes ?? this.thumbnailBytes,
    pageUrl: pageUrl ?? this.pageUrl,
    metadataJson: metadataJson ?? this.metadataJson,
    tags: tags ?? this.tags,
    duration: duration ?? this.duration,
    tracks: tracks ?? this.tracks,
  );
}
