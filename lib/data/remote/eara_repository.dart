import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/source_host_policy.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import 'eara_parser.dart';

class EaraRepository {
  EaraRepository({required this.backendBaseUri, required this.client}) {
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
    return _parser.parseTracks(response.body);
  }

  Uri _endpoint(String path) {
    final base = backendBaseUri.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  Future<http.Response> _get(Uri uri) async {
    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await client.send(request);
    return http.Response.fromStream(response);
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
