import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_http_client.dart';
import '../../domain/eara_chapter_reference.dart';
import '../../domain/media_kind.dart' show mediaRequestHeaders;
import '../../domain/source_host_policy.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import 'eara_parser.dart';

class EaraRepository {
  EaraRepository({
    required this.backendBaseUri,
    required http.Client client,
    Duration connectSendTimeout = defaultApiConnectSendTimeout,
    Duration receiveTimeout = defaultApiReceiveTimeout,
  }) : client = ApiTimeoutClient(
         client,
         connectSendTimeout: connectSendTimeout,
         receiveTimeout: receiveTimeout,
       ) {
    _validateBackendBaseUri(backendBaseUri);
  }

  static final Uri defaultBackendBaseUri = Uri.parse('https://earaasmr.com');
  final Uri backendBaseUri;
  final http.Client client;
  final EaraParser _parser = const EaraParser();

  static Uri backendBaseUriFromEnvironmentValue(String value) {
    final configured = value.trim();
    final uri = configured.isEmpty
        ? defaultBackendBaseUri
        : Uri.parse(configured);
    _validateBackendBaseUri(uri);
    return uri;
  }

  Future<SearchPage> search(
    String query, {
    int limit = 20,
    int offset = 0,
  }) async {
    final uri = _endpoint('/api/jp-asmr/search').replace(
      queryParameters: {
        'q': query.trim(),
        'limit': '${limit.clamp(1, 100)}',
        'offset': '${offset < 0 ? 0 : offset}',
        'sort': 'release',
      },
    );
    final response = await _get(uri);
    _ensureSuccess(response, 'search');
    final parsed = _parser.parseSearch(
      response.body,
      relativeBaseUri: backendBaseUri,
      fallbackLimit: limit.clamp(1, 100).toInt(),
      fallbackOffset: offset < 0 ? 0 : offset,
    );
    return SearchPage(
      items: parsed.items,
      limit: parsed.limit,
      offset: parsed.offset,
      total: parsed.total,
    );
  }

  Future<List<TrackNode>> getTracks(String rj) async {
    final uri = _endpoint('/api/jp-asmr/tracks')
        .replace(queryParameters: {'rj': rj.trim().toUpperCase()});
    final response = await _get(uri);
    _ensureSuccess(response, 'tracks');
    return _resolveOpenEndedHlsChapters(_parser.parseTracks(response.body));
  }

  Future<List<TrackNode>> _resolveOpenEndedHlsChapters(
    List<TrackNode> tracks,
  ) async {
    final playlistDurations = <String, Future<int?>>{};
    final resolved = <TrackNode>[];

    for (final track in tracks) {
      final rawUrl = track.streamUrl;
      final uri = rawUrl == null ? null : Uri.tryParse(rawUrl);
      final chapter = uri == null ? null : EaraChapterReference.parse(uri);
      if (chapter == null ||
          chapter.end != null ||
          !chapter.streamUri.path.toLowerCase().endsWith('.m3u8')) {
        resolved.add(track);
        continue;
      }

      final key = chapter.streamUri.toString();
      final endMs = await (playlistDurations[key] ??= _hlsVodDurationMs(
        chapter.streamUri,
      ));
      final startMs = chapter.start.inMilliseconds;
      if (endMs == null || endMs <= startMs) {
        resolved.add(track);
        continue;
      }

      final fragmentFields = Uri.splitQueryString(uri!.fragment);
      fragmentFields['eara-chapter'] = '$startMs,$endMs';
      final updatedUri = uri.replace(
        fragment: Uri(queryParameters: fragmentFields).query,
      );
      resolved.add(
        TrackNode(
          trackKey: track.trackKey,
          parentKey: track.parentKey,
          title: track.title,
          type: track.type,
          duration: track.duration ?? Duration(milliseconds: endMs - startMs),
          streamUrl: updatedUri.toString(),
          downloadUrl: track.downloadUrl,
          mimeType: track.mimeType,
          fileSizeBytes: track.fileSizeBytes,
          sortOrder: track.sortOrder,
          extraJson: track.extraJson,
        ),
      );
    }

    return resolved;
  }

  Future<int?> _hlsVodDurationMs(Uri uri) async {
    try {
      final response = await _get(
        uri,
        headers: mediaRequestHeaders(uri),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 ||
          response.bodyBytes.length > 2 * 1024 * 1024) {
        return null;
      }

      final body = response.body;
      if (!body.startsWith('#EXTM3U') || !body.contains('#EXT-X-ENDLIST')) {
        return null;
      }
      var totalSeconds = 0.0;
      var segmentCount = 0;
      for (final line in body.split(RegExp(r'\r?\n'))) {
        if (!line.startsWith('#EXTINF:')) continue;
        final value = line.substring('#EXTINF:'.length).split(',').first;
        final seconds = double.tryParse(value);
        if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
        totalSeconds += seconds;
        segmentCount++;
      }
      if (segmentCount == 0) return null;
      return (totalSeconds * 1000).round();
    } catch (_) {
      return null;
    }
  }

  Uri _endpoint(String path) {
    final base = backendBaseUri.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  Future<http.Response> _get(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await client.send(request);
    return http.Response.fromStream(response)
        .timeout(defaultApiConnectSendTimeout + defaultApiReceiveTimeout);
  }

  static void _validateBackendBaseUri(Uri uri) {
    if (!uri.hasScheme || uri.host.isEmpty) {
      throw ArgumentError.value(
        uri,
        'backendBaseUri',
        'Must be an absolute URI',
      );
    }
    if (isJapaneseAsmrHost(uri)) {
      throw ArgumentError.value(
        uri,
        'backendBaseUri',
        'JapaneseASMR is not an Eara API host',
      );
    }
  }

  void _ensureSuccess(http.Response response, String operation) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Eara $operation request failed with HTTP ${response.statusCode}',
      );
    }
  }
}

class SearchPage {
  const SearchPage({
    required this.items,
    required this.limit,
    required this.offset,
    this.total,
  });

  final List<SourceWork> items;
  final int limit;
  final int offset;
  final int? total;
}
