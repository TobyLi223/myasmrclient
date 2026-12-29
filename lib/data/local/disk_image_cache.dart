import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/media_kind.dart';
import '../../app/developer_log.dart';
import '../remote/app_http_client.dart';
import '../remote/api_http_client.dart';

class DiskImageCache {
  DiskImageCache({
    this.directory,
    http.Client? client,
    this.maxBytes = defaultMaxBytes,
    this.maxFileBytes = defaultMaxFileBytes,
  }) : _client = ApiTimeoutClient(client ?? createAppHttpClient());

  static const defaultMaxBytes = 64 * 1024 * 1024;
  static const defaultMaxFileBytes = 16 * 1024 * 1024;
  static const _cacheHitLogInterval = 32;
  static final DiskImageCache instance = DiskImageCache();

  final Directory? directory;
  final http.Client _client;
  int maxBytes;
  final int maxFileBytes;
  DeveloperLogService? developerLogs;
  final Map<String, Future<File>> _inFlight = {};
  final Map<String, ({File file, DateTime modified, int size})> _entries = {};
  Future<void>? _indexLoading;
  Future<void> _maintenance = Future<void>.value();
  var _knownTotalBytes = 0;
  final Map<String, int> _cacheHitCounts = {};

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
    await _ensureIndexLoaded(directory);
    final destination = File(
      '${directory.path}${Platform.pathSeparator}$cacheKey.img',
    );
    if (await destination.exists()) {
      final length = await destination.length();
      if (length > 0 && length <= maxFileBytes) {
        final modified = DateTime.now();
        await destination.setLastModified(modified);
        _recordEntry(cacheKey, destination, modified, length);
        _logCacheHit(
          sourceKey: sourceKey,
          host: uri.host,
          cacheKey: cacheKey,
          bytes: length,
        );
        return destination;
      }
      await destination.delete();
      _removeEntry(cacheKey);
    }

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;
    final pending = _download(
      uri,
      destination,
      cacheKey: cacheKey,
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

  Future<void> setMaxBytes(int value) async {
    if (value <= 0) throw ArgumentError.value(value, 'value');
    maxBytes = value;
    if (_indexLoading case final loading?) {
      await loading;
      await _trimToLimit();
      return;
    }
    unawaited(
      _loadIndexAndTrim().catchError((error, stackTrace) {
        _log(
          '图片缓存限额修剪失败',
          level: DeveloperLogLevel.warning,
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  Future<void> _loadIndexAndTrim() async {
    final directory = await _resolveDirectory();
    await _ensureIndexLoaded(directory);
    await _trimToLimit();
  }

  Future<int> clear() async {
    final directory = await _resolveDirectory();
    if (!await directory.exists()) return 0;
    var removed = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.img')) continue;
      try {
        await entity.delete();
        removed++;
        _removeEntry(
          entity.uri.pathSegments.last.replaceFirst(RegExp(r'\.img$'), ''),
        );
      } on FileSystemException {
        // An in-use or concurrently removed cache file can be retried later.
      }
    }
    return removed;
  }

  Future<File> _download(
    Uri originalUri,
    File destination, {
    required String cacheKey,
    required String? sourceKey,
    required Map<String, String> headers,
  }) async {
    final stopwatch = Stopwatch()..start();
    final phaseStopwatch = Stopwatch();
    var responseWaitMs = 0;
    var responseStreamMs = 0;
    var flushCloseMs = 0;
    var finalizeMs = 0;
    var trimMs = 0;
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
        phaseStopwatch
          ..reset()
          ..start();
        final response = await _client.send(request);
        phaseStopwatch.stop();
        responseWaitMs += phaseStopwatch.elapsedMilliseconds;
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
          phaseStopwatch
            ..reset()
            ..start();
          await for (final chunk in response.stream) {
            received += chunk.length;
            if (received > maxFileBytes) {
              throw const FormatException('图片文件超过缓存限制');
            }
            sink.add(chunk);
          }
          phaseStopwatch.stop();
          responseStreamMs += phaseStopwatch.elapsedMilliseconds;
          phaseStopwatch
            ..reset()
            ..start();
          await sink.flush();
          await sink.close();
          phaseStopwatch.stop();
          flushCloseMs += phaseStopwatch.elapsedMilliseconds;
        } catch (_) {
          await sink.close();
          rethrow;
        }
        phaseStopwatch
          ..reset()
          ..start();
        if (await destination.exists()) await destination.delete();
        await temporary.rename(destination.path);
        final stat = await destination.stat();
        _recordEntry(
          destination.uri.pathSegments.last.replaceFirst(RegExp(r'\.img$'), ''),
          destination,
          stat.modified,
          stat.size,
        );
        phaseStopwatch.stop();
        finalizeMs += phaseStopwatch.elapsedMilliseconds;
        phaseStopwatch
          ..reset()
          ..start();
        await _trimToLimit();
        phaseStopwatch.stop();
        trimMs += phaseStopwatch.elapsedMilliseconds;
        _log(
          '封面缓存写入 source=${sourceKey ?? 'unknown'} '
          'host=${uri.host} cacheId=${cacheKey.substring(0, 12)} '
          'bytes=${stat.size} totalBytes=$_knownTotalBytes '
          'totalElapsedMs=${stopwatch.elapsedMilliseconds} '
          'responseWaitMs=$responseWaitMs responseStreamMs=$responseStreamMs '
          'flushCloseMs=$flushCloseMs finalizeMs=$finalizeMs trimMs=$trimMs',
        );
        return destination;
      }
      throw const HttpException('图片重定向次数过多');
    } catch (error, stackTrace) {
      if (await temporary.exists()) await temporary.delete();
      _log(
        '封面缓存下载失败 source=${sourceKey ?? 'unknown'} '
        'host=${uri.host} errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> _trimToLimit() async {
    final maintenance = _maintenance.then((_) async {
      if (_knownTotalBytes <= maxBytes) return;
      final targetBytes = (maxBytes * 0.9).floor();
      final entries = _entries.entries.toList()
        ..sort((a, b) => a.value.modified.compareTo(b.value.modified));
      for (final indexed in entries) {
        if (_knownTotalBytes <= targetBytes) break;
        try {
          await indexed.value.file.delete();
        } on FileSystemException {
          // A concurrently removed cache entry needs no further cleanup.
        }
        _removeEntry(indexed.key);
      }
    });
    _maintenance = maintenance.catchError((_) {});
    await maintenance;
  }

  Future<void> _ensureIndexLoaded(Directory directory) {
    if (_indexLoading case final loading?) return loading;
    final loading = () async {
      if (!await directory.exists()) return;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        final stat = await entity.stat();
        final key = entity.uri.pathSegments.last.replaceFirst(
          RegExp(r'\.img$'),
          '',
        );
        _recordEntry(key, entity, stat.modified, stat.size);
      }
    }();
    _indexLoading = loading;
    return loading;
  }

  void _recordEntry(String key, File file, DateTime modified, int size) {
    final previous = _entries[key];
    if (previous != null) _knownTotalBytes -= previous.size;
    _entries[key] = (file: file, modified: modified, size: size);
    _knownTotalBytes += size;
  }

  void _removeEntry(String key) {
    final removed = _entries.remove(key);
    if (removed != null) _knownTotalBytes -= removed.size;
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

  void _logCacheHit({
    required String? sourceKey,
    required String host,
    required String cacheKey,
    required int bytes,
  }) {
    final counterKey = '${sourceKey ?? 'unknown'}|$host';
    final hitCount = (_cacheHitCounts[counterKey] ?? 0) + 1;
    _cacheHitCounts[counterKey] = hitCount;
    if (hitCount != 1 && hitCount % _cacheHitLogInterval != 0) return;
    _log(
      '封面缓存命中抽样 source=${sourceKey ?? 'unknown'} host=$host '
      'cacheId=${cacheKey.substring(0, 12)} bytes=$bytes hitCount=$hitCount',
    );
  }

  void _log(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(message, level: level, error: error, stackTrace: stackTrace)
          .catchError((_) {}),
    );
  }
}
