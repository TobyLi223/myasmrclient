class TrackNode {
  const TrackNode({
    required this.trackKey,
    required this.parentKey,
    required this.title,
    required this.type,
    this.duration,
    this.streamUrl,
    this.downloadUrl,
    this.mimeType,
    this.fileSizeBytes,
    required this.sortOrder,
    this.extraJson,
  });

  final String trackKey;
  final String? parentKey;
  final String title;
  final String type;
  final Duration? duration;
  final String? streamUrl;
  final String? downloadUrl;
  final String? mimeType;
  final int? fileSizeBytes;
  final int sortOrder;
  final String? extraJson;
}
