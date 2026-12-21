import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/media_kind.dart';
import '../remote/api_http_client.dart';

class DiskImageCache {
  DiskImageCache({
    this.directory,
    http.Client? client,
    this.maxBytes = defaultMaxBytes,
    this.maxFileBytes = defaultMaxFileBytes,
  }) : _client = ApiTimeoutClient(client ?? http.Client());

  static const defaultMaxBytes = 64 * 1024 * 1024;
  static const defaultMaxFileBytes = 16 * 1024 * 1024;
  static final DiskImageCache instance = DiskImageCache();

  final Directory? directory;
  final http.Client _client;
  final int maxBytes;
  final int maxFileBytes;
  final Map<String, Future<File>> _inFlight = {};

  Future<File> getFile(
    Uri uri, {
    String? sourceKey,
    Map<String, String> headers = const {},
  }) async {
    if (!_isHttpUri(uri)) throw const FormatException('图片地址无效');
    final requestHeaders = imageRequestHeaders(
      uri,
      sourceKey: sourceKey,
      suppliedHeaders: headers,
    );
    final cacheKey = _cacheKey(uri, requestHeaders);
    final directory = await _resolveDirectory();
    await directory.create(recursive: true);
    final destination = File(
      '${directory.path}${Platform.pathSeparator}$cacheKey.img',
    );
    if (await destination.exists()) {
      final length = await destination.length();
      if (length > 0 && length <= maxFileBytes) {
        await destination.setLastModified(DateTime.now());
        return destination;
      }
      await destination.delete();
    }

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;
    final pending = _download(
      uri,
      destination,
      sourceKey: sourceKey,
      headers: headers,
    );
    _inFlight[cacheKey] = pending;
    try {
      return await pending;
    } finally {
      if (identical(_inFlight[cacheKey], pending)) _inFlight.remove(cacheKey);
    }
  }

  Future<int> totalSizeBytes() async {
    final directory = await _resolveDirectory();
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.img')) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<File> _download(
    Uri originalUri,
    File destination, {
    required String? sourceKey,
    required Map<String, String> headers,
  }) async {
    var uri = originalUri;
    final temporary = File('${destination.path}.part');
    try {
      for (var redirectCount = 0; redirectCount <= 5; redirectCount++) {
        final sameOrigin = _sameOrigin(originalUri, uri);
        final request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers.addAll(
            imageRequestHeaders(
              uri,
              sourceKey: sameOrigin ? sourceKey : null,
              suppliedHeaders: sameOrigin ? headers : const {},
            ),
          );
        final response = await _client.send(request);
        if (_isRedirect(response.statusCode)) {
          final location = response.headers['location'];
          await response.stream.drain<void>();
          if (location == null || redirectCount == 5) {
            throw const HttpException('图片重定向无效或次数过多');
          }
          uri = uri.resolve(location);
          if (!_isHttpUri(uri)) {
            throw const HttpException('图片重定向目标无效');
          }
          continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.stream.drain<void>();
          throw HttpException('图片请求失败（HTTP ${response.statusCode}）');
        }

        var received = 0;
        final sink = temporary.openWrite();
        try {
          await for (final chunk in response.stream) {
            received += chunk.length;
            if (received > maxFileBytes) {
              throw const FormatException('图片文件超过缓存限制');
            }
            sink.add(chunk);
          }
          await sink.flush();
          await sink.close();
        } catch (_) {
          await sink.close();
          rethrow;
        }
        if (await destination.exists()) await destination.delete();
        await temporary.rename(destination.path);
        await _trimToLimit();
        return destination;
      }
      throw const HttpException('图片重定向次数过多');
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  Future<void> _trimToLimit() async {
    final directory = await _resolveDirectory();
    if (!await directory.exists()) return;
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.img')) files.add(entity);
    }
    final entries = <({File file, DateTime modified, int size})>[];
    var total = 0;
    for (final file in files) {
      final stat = await file.stat();
      entries.add((file: file, modified: stat.modified, size: stat.size));
      total += stat.size;
    }
    entries.sort((a, b) => a.modified.compareTo(b.modified));
    for (final entry in entries) {
      if (total <= maxBytes) break;
      await entry.file.delete();
      total -= entry.size;
    }
  }

  Future<Directory> _resolveDirectory() async {
    final provided = directory;
    if (provided != null) return provided;
    final cacheDirectory = await getTemporaryDirectory();
    return Directory(
      '${cacheDirectory.path}${Platform.pathSeparator}asmr-client-image-cache',
    );
  }

  String _cacheKey(Uri uri, Map<String, String> headers) {
    final normalizedHeaders = headers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'uri': uri.toString(),
              'headers': {
                for (final entry in normalizedHeaders) entry.key: entry.value,
              },
            }),
          ),
        )
        .toString();
  }

  bool _isHttpUri(Uri uri) =>
      uri.hasAuthority &&
      (uri.scheme.toLowerCase() == 'https' ||
          uri.scheme.toLowerCase() == 'http');

  bool _sameOrigin(Uri first, Uri second) =>
      first.scheme.toLowerCase() == second.scheme.toLowerCase() &&
      first.host.toLowerCase() == second.host.toLowerCase() &&
      first.port == second.port;

  bool _isRedirect(int statusCode) =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;
}
