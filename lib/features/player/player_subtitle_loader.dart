import 'dart:io';

import 'package:http/http.dart' as http;

import '../../data/remote/app_http_client.dart';
import '../../data/remote/api_http_client.dart';
import '../../domain/media_kind.dart';
import '../../domain/player_lyrics.dart';
import '../../domain/subtitle_content.dart';
import '../../domain/text_content.dart';
import 'playback_controller.dart';

Future<String> loadPlayerSubtitle(
  String rawUrl, {
  required String sourceKey,
  required PlaybackMediaHeadersLoader headersForMedia,
  String? fileName,
  http.Client? client,
}) async => (await loadPlayerSubtitleDocument(
  rawUrl,
  sourceKey: sourceKey,
  headersForMedia: headersForMedia,
  fileName: fileName,
  client: client,
)).text;

class PlayerSubtitleDocument {
  const PlayerSubtitleDocument({required this.text, required this.cues});

  final String text;
  final List<SubtitleCue> cues;
}

Future<PlayerSubtitleDocument> loadPlayerSubtitleDocument(
  String rawUrl, {
  required String sourceKey,
  required PlaybackMediaHeadersLoader headersForMedia,
  String? fileName,
  http.Client? client,
}) async {
  const maxBytes = 8 * 1024 * 1024;
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || !uri.hasScheme) {
    throw const FormatException('字幕地址无效');
  }

  late final List<int> bytes;
  String? contentType;
  if (uri.scheme.toLowerCase() == 'file') {
    bytes = await _readBounded(
      File.fromUri(uri).openRead(0, maxBytes + 1),
      maxBytes,
    );
  } else {
    if (!uri.hasAuthority ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      throw const FormatException('字幕地址无效');
    }

    final ownsClient = client == null;
    final timeoutClient = ApiTimeoutClient(client ?? createAppHttpClient());
    try {
      var currentUri = uri;
      var headers = {
        ...mediaRequestHeaders(currentUri, sourceKey: sourceKey),
        ...await headersForMedia(sourceKey, currentUri),
      };
      late http.StreamedResponse response;
      for (var redirectCount = 0; redirectCount <= 5; redirectCount++) {
        final request = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers.addAll(headers);
        response = await timeoutClient.send(request);
        if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          break;
        }
        final location = response.headers['location'];
        await response.stream.drain<void>();
        if (location == null || redirectCount == 5) {
          throw const HttpException('字幕重定向无效或次数过多');
        }
        final redirectedUri = currentUri.resolve(location);
        if (!redirectedUri.hasAuthority ||
            (redirectedUri.scheme.toLowerCase() != 'http' &&
                redirectedUri.scheme.toLowerCase() != 'https')) {
          throw const HttpException('字幕重定向目标无效');
        }
        if (!_sameOrigin(currentUri, redirectedUri)) {
          headers = {
            for (final entry in headers.entries)
              if (!_isSensitiveRedirectHeader(entry.key))
                entry.key: entry.value,
          };
        }
        currentUri = redirectedUri;
        headers.addAll(mediaRequestHeaders(currentUri, sourceKey: sourceKey));
        headers.addAll(await headersForMedia(sourceKey, currentUri));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('字幕请求失败（HTTP ${response.statusCode}）');
      }
      if ((response.contentLength ?? 0) > maxBytes) {
        throw const FormatException('字幕文件超过 8 MB');
      }
      bytes = await _readBounded(response.stream, maxBytes);
      contentType = response.headers['content-type'];
    } finally {
      if (ownsClient) timeoutClient.close();
    }
  }
  if (bytes.length > maxBytes) {
    throw const FormatException('字幕文件超过 8 MB');
  }

  final resolvedFileName =
      fileName ?? (uri.pathSegments.isEmpty ? null : uri.pathSegments.last);
  final text = decodeTextBytes(
    bytes,
    contentType: contentType,
    fileName: resolvedFileName,
  );
  final document =
      isHtmlText(
        contentType: contentType,
        fileName: resolvedFileName ?? uri.path,
      )
      ? sanitizeHtmlToText(text)
      : text;
  final readableText = readableSubtitleText(
    document,
    contentType: contentType,
    fileName: resolvedFileName,
  );
  return PlayerSubtitleDocument(
    text: readableText,
    cues: parseTimedSubtitleCues(
      document,
      contentType: contentType,
      fileName: resolvedFileName,
    ),
  );
}

Future<List<int>> _readBounded(Stream<List<int>> stream, int maxBytes) async {
  final content = <int>[];
  await for (final chunk in stream) {
    content.addAll(chunk);
    if (content.length > maxBytes) {
      throw const FormatException('字幕文件超过 8 MB');
    }
  }
  return content;
}

bool _sameOrigin(Uri first, Uri second) =>
    first.scheme.toLowerCase() == second.scheme.toLowerCase() &&
    first.host.toLowerCase() == second.host.toLowerCase() &&
    first.port == second.port;

bool _isSensitiveRedirectHeader(String name) => const {
  'authorization',
  'cookie',
  'cookie2',
  'set-cookie',
  'proxy-authorization',
  'referer',
}.contains(name.toLowerCase());
