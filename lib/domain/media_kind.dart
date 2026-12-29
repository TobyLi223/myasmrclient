import 'dart:convert';

import 'japanese_asmr_entry.dart';
import 'media_auth_policy.dart';
import 'source_host_policy.dart';
import 'track_node.dart';

enum MediaKind { audio, video, image, folder, unknown }

Map<String, String> mediaRequestHeaders(Uri uri, {String? sourceKey}) {
  final useJapaneseAsmrReferer =
      sourceKey == japaneseAsmrSourceKey && isJapaneseAsmrRefererHost(uri);
  final useEaraSharedMediaReferer =
      sourceKey == 'eara' &&
      isJapaneseAsmrSharedMediaHost(uri) &&
      (_hasAudioMediaExtension(uri.path) || _hasImageMediaExtension(uri.path));
  return useJapaneseAsmrReferer || useEaraSharedMediaReferer
      ? const {'Referer': 'https://japaneseasmr.com/'}
      : const {};
}

bool _hasAudioMediaExtension(String path) {
  final normalized = path.toLowerCase();
  return const {
    '.m3u8',
    '.mp3',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.flac',
    '.wma',
  }.any(normalized.endsWith);
}

bool _hasImageMediaExtension(String path) {
  final normalized = path.toLowerCase();
  return const {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.bmp',
    '.avif',
  }.any(normalized.endsWith);
}

Map<String, String> imageRequestHeaders(
  Uri uri, {
  String? sourceKey,
  Map<String, String> suppliedHeaders = const {},
}) {
  final headers = <String, String>{
    ...mediaRequestHeaders(uri, sourceKey: sourceKey),
  };
  for (final entry in suppliedHeaders.entries) {
    final name = entry.key.toLowerCase().trim();
    if (name == 'authorization') {
      if (sourceKey != null &&
          maySendAsmrOneToken(sourceKey: sourceKey, uri: uri)) {
        headers[name] = entry.value;
      }
      continue;
    }
    if (const {
      'cookie',
      'cookie2',
      'set-cookie',
      'proxy-authorization',
    }.contains(name)) {
      continue;
    }
    if (const {'accept', 'accept-language', 'user-agent'}.contains(name)) {
      headers[name] = entry.value;
    }
  }
  return headers;
}

MediaKind classifyMedia(TrackNode track) {
  final type = track.type.trim().toLowerCase();
  if (const {'folder', 'directory', 'dir'}.contains(type)) {
    return MediaKind.folder;
  }
  if (type.startsWith('audio/')) {
    return MediaKind.audio;
  }
  if (type.startsWith('video/')) {
    return MediaKind.video;
  }
  if (type.startsWith('image/')) {
    return MediaKind.image;
  }
  final raw = _extra(track.extraJson);
  final mime =
      (track.mimeType ??
              _first(raw, const [
                'mimeType',
                'mime_type',
                'contentType',
                'content_type',
                'fileType',
              ]) ??
              '')
          .toLowerCase()
          .split(';')
          .first
          .trim();
  if (mime.startsWith('audio/')) {
    return MediaKind.audio;
  }
  if (mime.startsWith('video/')) {
    return MediaKind.video;
  }
  if (mime.startsWith('image/')) {
    return MediaKind.image;
  }
  if (const {'audio', 'sound', 'music'}.contains(type)) {
    return MediaKind.audio;
  }
  if (const {'video', 'movie'}.contains(type)) {
    return MediaKind.video;
  }
  if (const {'image', 'picture', 'photo'}.contains(type)) {
    return MediaKind.image;
  }
  final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
  final path = uri?.path.toLowerCase() ?? '';
  if (_isAudioHlsTrack(track, uri, mime)) return MediaKind.audio;
  if (const {
    '.mp3',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.flac',
    '.wma',
  }.any(path.endsWith)) {
    return MediaKind.audio;
  }
  if (const {
    '.mp4',
    '.m4v',
    '.mov',
    '.webm',
    '.mkv',
    '.3gp',
  }.any(path.endsWith)) {
    return MediaKind.video;
  }
  if (const {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.bmp',
    '.avif',
  }.any(path.endsWith)) {
    return MediaKind.image;
  }
  return MediaKind.unknown;
}

bool _isAudioHlsTrack(TrackNode track, Uri? uri, String mime) {
  final isHls =
      uri?.path.toLowerCase().endsWith('.m3u8') == true ||
      const {
        'application/x-mpegurl',
        'application/vnd.apple.mpegurl',
      }.contains(mime);
  if (!isHls) return false;
  if (_hasAudioExtension(track.title)) return true;

  final fragment = uri?.fragment;
  if (fragment == null || !fragment.startsWith('eara-chapter=')) return false;
  try {
    return _hasAudioExtension(Uri.splitQueryString(fragment)['file'] ?? '');
  } on FormatException {
    return false;
  }
}

bool _hasAudioExtension(String value) {
  final normalized = value
      .trim()
      .toLowerCase()
      .split('?')
      .first
      .split('#')
      .first;
  return const {
    '.mp3',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.flac',
    '.wma',
  }.any(normalized.endsWith);
}

Map<String, dynamic> _extra(String? json) {
  if (json == null) return const {};
  try {
    final value = jsonDecode(json);
    return value is Map<String, dynamic> ? value : const {};
  } catch (_) {
    return const {};
  }
}

String? _first(Map<String, dynamic> raw, List<String> keys) {
  for (final key in keys) {
    final value = raw[key];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return null;
}
