import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'api_http_client.dart';
import '../../domain/eara_chapter_reference.dart';
import '../../domain/media_kind.dart' show mediaRequestHeaders;
import '../../domain/rj_number.dart';
import '../../domain/source_host_policy.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../../domain/work.dart';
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
  static const _appHeaderValue = 'asmr-client';
  late final String _clientSessionId = _newClientSessionId();
  late final String _deviceFingerprint = _buildDeviceFingerprint();
  late final String _userAgent =
      'asmr-client (Flutter; ${Platform.operatingSystem})';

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

  Future<SearchPage> recommendations({
    required String seedRj,
    String circle = '',
    List<String> voiceActors = const [],
    List<String> tags = const [],
    int limit = 12,
  }) async {
    final normalizedRj = normalizeRj(seedRj);
    final cvs = _uniqueNames(voiceActors);
    final uniqueTags = _uniqueNames(tags);
    final seedFeatures =
        circle.trim().isEmpty && cvs.isEmpty && uniqueTags.isEmpty
        ? const <Map<String, Object>>[]
        : [
            {
              'rj': normalizedRj,
              'circle': circle.trim(),
              'cvs': cvs,
              'tags': uniqueTags,
            },
          ];
    final request =
        http.Request('POST', _endpoint('/api/asmr-one/recommendations'))
          ..followRedirects = false
          ..headers.addAll(
            _backendHeaders(
              extra: const {
                'accept': 'application/json',
                'content-type': 'application/json',
              },
            ),
          )
          ..body = jsonEncode({
            'seedRjs': [normalizedRj],
            'seedFeatures': seedFeatures,
            'excludeRjs': [normalizedRj],
            'limit': limit.clamp(1, 12),
          });
    final response = await http.Response.fromStream(await client.send(request))
        .timeout(defaultApiConnectSendTimeout + defaultApiReceiveTimeout);
    _ensureSuccess(response, 'recommendations');
    final parsed = _parser.parseRecommendations(
      response.body,
      relativeBaseUri: backendBaseUri,
      fallbackLimit: limit.clamp(1, 12).toInt(),
    );
    return SearchPage(
      items: parsed.items,
      limit: parsed.limit,
      offset: parsed.offset,
      total: parsed.total,
    );
  }

  Future<SearchPage> recommendationsForWork(Work work) {
    final sources = work.sourceWorks;
    final circle = <String>[];
    final voiceActors = <String>[];
    final tags = <String>[];
    for (final source in sources) {
      tags.addAll(source.tags);
      final raw = source.metadataJson;
      if (raw == null || raw.trim().isEmpty) continue;
      dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        continue;
      }
      if (decoded is! Map<String, dynamic>) continue;
      for (final key in const ['circle', 'circleName', 'circle_name']) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) {
          circle.add(value.trim());
          break;
        }
      }
      for (final key in const ['cvs', 'cv', 'voiceActors', 'voice_actors']) {
        final value = decoded[key];
        if (value is String) {
          voiceActors.addAll(
            value.split(RegExp(r'[,，、;；]')).map((item) => item.trim()),
          );
        } else if (value is List) {
          voiceActors.addAll(
            value.whereType<String>().map((item) => item.trim()),
          );
        }
      }
    }
    return recommendations(
      seedRj: work.rj,
      circle: circle.firstOrNull ?? '',
      voiceActors: _uniqueNames(voiceActors),
      tags: _uniqueNames(tags),
    );
  }

  Future<List<TrackNode>> getTracks(String rj) async {
    final uri = _endpoint('/api/jp-asmr/tracks')
        .replace(queryParameters: {'rj': rj.trim().toUpperCase()});
    final response = await _get(uri);
    _ensureSuccess(response, 'tracks');
    return _resolveOpenEndedHlsChapters(_parser.parseTracks(response.body));
  }

  List<String> _uniqueNames(Iterable<String> values) {
    final seen = <String>{};
    return [
      for (final value in values)
        if (value.trim().isNotEmpty && seen.add(value.trim().toLowerCase()))
          value.trim(),
    ];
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
        headers: mediaRequestHeaders(uri, sourceKey: 'eara'),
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
      ..headers.addAll(_backendHeaders(extra: headers));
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

  Map<String, String> _backendHeaders({Map<String, String> extra = const {}}) =>
      {
        'user-agent': _userAgent,
        'x-listen-together-app': _appHeaderValue,
        'x-listen-together-client-session-id': _clientSessionId,
        'x-listen-together-device-fingerprint': _deviceFingerprint,
        ...extra,
      };

  String _newClientSessionId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  }

  String _buildDeviceFingerprint() {
    final material = [
      'asmr-client',
      Platform.operatingSystem,
      Platform.operatingSystemVersion,
    ].join('|');
    return sha256.convert(utf8.encode(material)).toString();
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
