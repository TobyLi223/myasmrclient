import 'dart:convert';

import '../../domain/rj_number.dart';
import '../../domain/source_host_policy.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';

class EaraParser {
  const EaraParser();

  SearchResults parseSearch(
    String body, {
    Uri? relativeBaseUri,
    int fallbackLimit = 20,
    int fallbackOffset = 0,
  }) {
    final decoded = _decode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Eara search response must be an object');
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      throw const FormatException('Eara search response is missing items');
    }
    final items = <SourceWork>[];
    for (final raw in rawItems) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Eara search item must be an object');
      }
      final id =
          raw['id'] ?? raw['workId'] ?? raw['source_id'] ?? raw['sourceId'];
      final title = raw['title'];
      final rj = raw['rj'];
      if (id == null || title is! String || rj is! String) {
        throw const FormatException(
          'Eara search item is missing id, RJ, or title',
        );
      }
      final pageUrl = _optionalString(raw['page_url'] ?? raw['pageUrl']);
      items.add(
        SourceWork(
          sourceKey: 'eara',
          sourceId: id.toString(),
          rj: normalizeRj(rj),
          title: title,
          pageUrl: pageUrl,
          coverUrl: _coverUrl(raw, relativeBaseUri: relativeBaseUri),
          metadataJson: jsonEncode(raw),
          tags: _workTags(raw),
          duration: _durationFromRaw(raw),
        ),
      );
    }
    return SearchResults(
      items: items,
      limit: _integer(decoded['limit']) ?? fallbackLimit,
      offset: _integer(decoded['offset']) ?? fallbackOffset,
      total: _integer(decoded['total']),
    );
  }

  List<TrackNode> parseTracks(String body) {
    final decoded = _decode(body);
    final rawNodes = decoded is List
        ? decoded
        : decoded is Map<String, dynamic>
        ? decoded['trackTree'] ?? decoded['items']
        : null;
    if (rawNodes is! List) {
      throw const FormatException(
        'Eara tracks response must be a list or contain items',
      );
    }
    final tracks = <TrackNode>[];
    void visit(List nodes, String? parentKey) {
      for (var index = 0; index < nodes.length; index++) {
        final raw = nodes[index];
        if (raw is! Map<String, dynamic>) {
          throw const FormatException('Eara track node must be an object');
        }
        final id = raw['id'] ?? raw['key'] ?? raw['track_id'];
        final key = id?.toString() ?? '${parentKey ?? 'root'}:$index';
        final rawTitle = raw['title'];
        final type =
            (raw['type'] ?? raw['fileType'] ?? raw['mimeType'] ?? 'unknown')
                .toString();
        final mimeType = _optionalString(
          raw['mimeType'] ??
              raw['mime_type'] ??
              raw['mimetype'] ??
              raw['contentType'] ??
              raw['content_type'],
        );
        tracks.add(
          TrackNode(
            trackKey: key,
            parentKey: parentKey,
            title: rawTitle is String ? rawTitle : '',
            type: type,
            duration: _durationFromRaw(raw),
            fileSizeBytes: _fileSizeBytes(raw),
            streamUrl: _firstOptionalString(raw, const [
              'streamUrl',
              'mediaStreamUrl',
              'stream_url',
              'media_stream_url',
            ]),
            downloadUrl: _firstOptionalString(raw, const [
              'mediaDownloadUrl',
              'media_download_url',
              'mediaUrl',
              'media_url',
              'downloadUrl',
              'download_url',
              'url',
            ]),
            mimeType: mimeType,
            sortOrder: tracks.length,
            extraJson: jsonEncode(raw),
          ),
        );
        final children =
            raw['children'] ?? raw['child'] ?? raw['items'] ?? raw['tracks'];
        if (children != null) {
          if (children is! List) {
            throw const FormatException('Eara track children must be a list');
          }
          visit(children, key);
        }
      }
    }

    visit(rawNodes, null);
    return tracks;
  }

  dynamic _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      rethrow;
    } catch (error) {
      throw FormatException('Invalid Eara JSON: $error');
    }
  }

  String? _optionalString(dynamic value) =>
      value is String && value.isNotEmpty ? value : null;

  String? _firstOptionalString(Map<String, dynamic> raw, List<String> keys) {
    for (final key in keys) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  String? _coverUrl(Map<String, dynamic> raw, {Uri? relativeBaseUri}) {
    for (final key in [
      'mainCoverUrl',
      'main_cover_url',
      'main_cover_url_small',
      'main_cover_url_large',
      'cover_url',
      'coverUrl',
      'coverImageUrl',
      'cover_image_url',
      'cover',
      'coverImage',
      'cover_image',
      'smallCoverUrl',
      'small_cover_url',
      'largeCoverUrl',
      'large_cover_url',
      'thumbnailUrl',
      'thumbnail_url',
      'thumbnail',
      'image',
      'jacketUrl',
      'jacket_url',
      'imageUrl',
      'image_url',
    ]) {
      final value = _optionalString(_urlValue(raw[key]));
      if (value == null) continue;
      final uri = Uri.tryParse(value);
      if (uri == null) continue;
      if (uri.hasScheme) {
        if (isJapaneseAsmrHost(uri)) continue;
        return uri.toString();
      }
      if (value.startsWith('//')) {
        final absolute = Uri.parse('https:$value');
        if (isJapaneseAsmrHost(absolute)) continue;
        return absolute.toString();
      }
      final configuredBase =
          relativeBaseUri ?? Uri.parse('https://earaasmr.com/');
      final origin = Uri(
        scheme: configuredBase.scheme,
        host: configuredBase.host,
        port: configuredBase.hasPort ? configuredBase.port : null,
      );
      return origin.resolveUri(uri).toString();
    }
    return null;
  }

  dynamic _urlValue(dynamic value) {
    if (value is Map) {
      return value['url'] ?? value['src'] ?? value['path'] ?? value['original'];
    }
    if (value is List) return value.isEmpty ? null : _urlValue(value.first);
    return value;
  }

  List<String> _tags(dynamic value) {
    if (value is String) return _splitTags(value);
    if (value is! List) return const [];
    return value.expand((item) {
      if (item is String) return _splitTags(item);
      if (item is Map) {
        final label =
            item['name'] ??
            item['tag'] ??
            item['label'] ??
            item['title'] ??
            item['value'];
        if (label is String) return _splitTags(label);
        if (label is Map) {
          final nested =
              label['name'] ??
              label['label'] ??
              label['title'] ??
              label['value'];
          if (nested is String) return _splitTags(nested);
        }
      }
      return const <String>[];
    }).toList();
  }

  List<String> _workTags(Map<String, dynamic> raw) {
    final values = _tags(
      raw['tags'] ?? raw['tagDetails'] ?? raw['tag_details'],
    );
    final seen = <String>{};
    return [
      for (final value in values)
        if (value.isNotEmpty && seen.add(value)) value,
    ];
  }

  List<String> _splitTags(String value) => value
      .split(RegExp(r'[,;|，、]'))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toList();

  int? _integer(dynamic value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');

  Duration? _durationFromRaw(Map<String, dynamic> raw) {
    for (final key in [
      'durationMs',
      'durationMillis',
      'duration_millis',
      'duration_ms',
      'durationMilliseconds',
      'duration_milliseconds',
      'durationInMilliseconds',
      'duration_in_milliseconds',
      'durationInMs',
      'duration_in_ms',
    ]) {
      if (raw[key] != null) {
        final duration = _duration(raw[key], milliseconds: true);
        if (duration != null) return duration;
      }
    }
    for (final key in [
      'durationSeconds',
      'duration_seconds',
      'durationInSeconds',
      'duration_in_seconds',
    ]) {
      if (raw[key] != null) {
        final duration = _duration(raw[key]);
        if (duration != null) return duration;
      }
    }
    final duration = _duration(raw['duration']);
    if (duration != null) return duration;
    final memo = raw['memo'];
    if (memo is Map) {
      return _duration(memo['totalDuration'] ?? memo['total_duration']);
    }
    return null;
  }

  Duration? _duration(dynamic value, {bool milliseconds = false}) {
    if (value is Map) {
      final unit = '${value['unit'] ?? ''}'.toLowerCase();
      final amount =
          value['value'] ??
          value['duration'] ??
          value['seconds'] ??
          value['milliseconds'] ??
          value['ms'];
      if (amount is num && !milliseconds) {
        if (unit.startsWith('hour') || unit == 'h') {
          return amount <= 0
              ? null
              : Duration(milliseconds: (amount * 3600000).round());
        }
        if (unit.startsWith('minute') || unit == 'min' || unit == 'm') {
          return amount <= 0
              ? null
              : Duration(milliseconds: (amount * 60000).round());
        }
      }
      final usesMilliseconds =
          milliseconds ||
          unit.startsWith('ms') ||
          unit.startsWith('millisecond') ||
          value.containsKey('milliseconds') ||
          value.containsKey('ms');
      return _duration(amount, milliseconds: usesMilliseconds);
    }
    if (value is num) {
      if (value <= 0) return null;
      return milliseconds
          ? Duration(milliseconds: value.round())
          : Duration(milliseconds: (value * 1000).round());
    }
    if (value is! String) return null;
    final text = value.trim();
    final clockParts = text.split(':');
    if (clockParts.length >= 2 &&
        clockParts.length <= 3 &&
        clockParts.every((part) => num.tryParse(part) != null)) {
      final seconds = num.parse(clockParts.last);
      final minutes = num.parse(clockParts[clockParts.length - 2]);
      final hours = clockParts.length == 3 ? num.parse(clockParts.first) : 0;
      if (hours <= 0 && minutes <= 0 && seconds <= 0) return null;
      return Duration(
        milliseconds: ((hours * 3600 + minutes * 60 + seconds) * 1000).round(),
      );
    }
    final match = RegExp(
      r'^([+-]?\d+(?:\.\d+)?)\s*(ms|msec|milliseconds?|s|sec|seconds?)?$',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return null;
    final amount = num.tryParse(match.group(1)!);
    if (amount == null || amount <= 0) return null;
    final suffix = match.group(2)?.toLowerCase();
    final usesMilliseconds =
        milliseconds ||
        suffix == 'ms' ||
        suffix == 'msec' ||
        suffix?.startsWith('millisecond') == true;
    return usesMilliseconds
        ? Duration(milliseconds: amount.round())
        : Duration(milliseconds: (amount * 1000).round());
  }

  int? _fileSizeBytes(Map<String, dynamic> raw) {
    for (final key in [
      'fileSizeBytes',
      'file_size_bytes',
      'fileSizeInBytes',
      'file_size_in_bytes',
      'filesizeBytes',
      'sizeBytes',
      'size_bytes',
      'byteSize',
      'byte_size',
      'filesize',
      'fileSize',
      'file_size',
      'size',
      'bytes',
    ]) {
      final value = raw[key];
      if (value == null) continue;
      if (value is num) return value.round();
      final text = value.toString().trim().replaceAll(',', '');
      final match = RegExp(
        r'^(\d+(?:\.\d+)?)\s*(bytes?|b|kb|kib|mb|mib|gb|gib)?$',
        caseSensitive: false,
      ).firstMatch(text);
      if (match == null) continue;
      final amount = double.tryParse(match.group(1)!);
      if (amount == null) continue;
      final unit = match.group(2)?.toLowerCase();
      final multiplier = switch (unit) {
        'kb' || 'kib' => 1024,
        'mb' || 'mib' => 1024 * 1024,
        'gb' || 'gib' => 1024 * 1024 * 1024,
        _ => 1,
      };
      return (amount * multiplier).round();
    }
    return null;
  }
}

class SearchResults {
  const SearchResults({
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
