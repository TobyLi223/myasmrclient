import 'dart:convert';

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

/// Keeps only track metadata that is consumed after the remote response is
/// parsed. Raw provider payloads can contain large, duplicated objects.
String? compactTrackExtraJson(Map<String, dynamic> raw) {
  const keys = {
    'mimeType',
    'mime_type',
    'mimetype',
    'contentType',
    'content_type',
    'fileType',
    'file_type',
    'streamLowQualityUrl',
    'stream_low_quality_url',
    'lowQualityStreamUrl',
    'low_quality_stream_url',
    'lowQualityUrl',
    'low_quality_url',
    'lowQualityMediaStreamUrl',
    'mediaStreamUrlLowQuality',
    'media_stream_url_low_quality',
    'streamUrlLowQuality',
    'stream_url_low_quality',
    'lyrics',
    'lyric',
    'lrc',
    'transcript',
  };
  final compact = <String, dynamic>{
    for (final key in keys)
      if (raw[key] != null) key: raw[key],
  };
  return compact.isEmpty ? null : jsonEncode(compact);
}
