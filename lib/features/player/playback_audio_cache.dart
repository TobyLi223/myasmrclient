// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart' as ja;
import 'package:path_provider/path_provider.dart';

import '../../app/developer_log.dart';
import '../../data/remote/app_http_client.dart';

const _nativeHlsCacheChannel = MethodChannel(
  'com.asmrclient.asmr_client/hls_downloads',
);

typedef PlaybackHlsNamespaceClearer = Future<void> Function({
  required String cacheNamespace,
  required Map<String, String> headers,
});
typedef PlaybackHlsNamespaceActiveSetter = Future<void> Function({
  required String cacheNamespace,
  required Map<String, String> headers,
  required bool active,
});

Future<void> _clearNativeHlsNamespace({
  required String cacheNamespace,
  required Map<String, String> headers,
}) => _nativeHlsCacheChannel.invokeMethod<void>('clearPlaybackNamespace', {
  'cacheNamespace': cacheNamespace,
  'headers': headers,
});

Future<void> _setNativeHlsNamespaceActive({
  required String cacheNamespace,
  required Map<String, String> headers,
  required bool active,
}) => _nativeHlsCacheChannel.invokeMethod<void>('setPlaybackNamespaceActive', {
  'cacheNamespace': cacheNamespace,
  'headers': headers,
  'active': active,
});

/// Keeps complete progressive audio files available for local seeks.
///
/// Active tracks are pinned. Once playback stops, their cache is removed after
/// [idleTimeout]. If a source is still downloading when its timer expires,
/// cleanup is retried after the download has had time to finish.
typedef PlaybackAudioCacheSourceFactory = ja.LockCachingAudioSource Function({
  required Uri uri,
  required Map<String, String> headers,
  required File cacheFile,
  dynamic tag,
});
typedef PlaybackAudioCacheHttpRequest = ja.LockCachingAudioSourceHttpRequest;
typedef PlaybackAudioCachePolicyHttpRequest =
    Future<ja.LockCachingAudioSourceHttpResponse> Function(
      Uri uri, {
      required Map<String, String> headers,
      required bool verifyJapaneseAsmrMedia,
    });

class PlaybackAudioCache {
  PlaybackAudioCache({
    Future<Directory> Function()? directoryProvider,
    this.idleTimeout = const Duration(minutes: 20),
    this.cleanupRetryDelay = const Duration(minutes: 1),
    this._sourceFactory,
    this._httpRequest,
    this._policyHttpRequest,
    PlaybackHlsNamespaceClearer? hlsNamespaceClearer,
    PlaybackHlsNamespaceActiveSetter? hlsNamespaceActiveSetter,
    this.developerLogs,
  }) : _directoryProvider = directoryProvider ?? getTemporaryDirectory,
       _hlsNamespaceClearer = hlsNamespaceClearer ?? _clearNativeHlsNamespace,
       _hlsNamespaceActiveSetter =
           hlsNamespaceActiveSetter ?? _setNativeHlsNamespaceActive;

  static final PlaybackAudioCache instance = PlaybackAudioCache(
    policyHttpRequest: _requestWithAppHttpClient,
  );

  final Future<Directory> Function() _directoryProvider;
  Duration idleTimeout;
  final Duration cleanupRetryDelay;
  final PlaybackAudioCacheSourceFactory? _sourceFactory;
  final PlaybackAudioCacheHttpRequest? _httpRequest;
  final PlaybackAudioCachePolicyHttpRequest? _policyHttpRequest;
  final PlaybackHlsNamespaceClearer _hlsNamespaceClearer;
  final PlaybackHlsNamespaceActiveSetter _hlsNamespaceActiveSetter;
  DeveloperLogService? developerLogs;
  final Map<String, _CachedAudio> _entries = {};
  final Map<String, _CachedHlsNamespace> _hlsEntries = {};
  final Map<String, Future<ja.AudioSource>> _sourceCreations = {};
  Future<Directory>? _directory;
  String? _activeKey;
  String? _activeHlsKey;
  bool _disposed = false;
  static http.Client? _sharedHttpClient;

  Future<ja.AudioSource> sourceFor({
    required Uri uri,
    required Map<String, String> headers,
    dynamic tag,
    bool verifyJapaneseAsmrMedia = false,
  }) async {
    if (!_canCache(uri)) {
      return ja.AudioSource.uri(uri, headers: headers, tag: tag);
    }
    // Each cached source keeps the request policy it was created with.
    final key = _keyFor(
      uri,
      headers,
      verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
    );
    var existing = _entries[key];
    while (true) {
      final cleanup = existing?.cleanupInFlight;
      if (cleanup == null) break;
      await cleanup;
      existing = _entries[key];
    }
    if (existing != null) {
      existing.cleanupTimer?.cancel();
      existing.cleanupTimer = null;
      await _touchCache(existing.file);
      return existing.source;
    }

    final pendingCreation = _sourceCreations[key];
    if (pendingCreation != null) return pendingCreation;
    final creation = _createSource(
      key: key,
      uri: uri,
      headers: headers,
      tag: tag,
      verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
    );
    _sourceCreations[key] = creation;
    try {
      return await creation;
    } finally {
      if (identical(_sourceCreations[key], creation)) {
        _sourceCreations.remove(key);
      }
    }
  }

  Future<ja.AudioSource> _createSource({
    required String key,
    required Uri uri,
    required Map<String, String> headers,
    dynamic tag,
    required bool verifyJapaneseAsmrMedia,
  }) async {
    final existing = _entries[key];
    if (existing != null) {
      existing.cleanupTimer?.cancel();
      existing.cleanupTimer = null;
      await _touchCache(existing.file);
      return existing.source;
    }
    final directory = await _getDirectory();
    final fileName = '$key${_extensionFor(uri)}';
    final cacheFile = File(
      '${directory.path}${Platform.pathSeparator}$fileName',
    );
    final sourceFactory = _sourceFactory;
    final source = sourceFactory != null
        ? sourceFactory(
            uri: uri,
            headers: headers,
            cacheFile: cacheFile,
            tag: tag,
          )
        : _defaultSourceFactory(
            uri: uri,
            headers: headers,
            cacheFile: cacheFile,
            tag: tag,
            httpRequest: _sourceHttpRequest(verifyJapaneseAsmrMedia),
          );
    _entries[key] = _CachedAudio(source: source, file: cacheFile);
    return source;
  }

  PlaybackAudioCacheHttpRequest? _sourceHttpRequest(
    bool verifyJapaneseAsmrMedia,
  ) {
    final injectedRequest = _httpRequest;
    if (injectedRequest != null) return injectedRequest;
    final policyRequest = _policyHttpRequest;
    if (policyRequest == null) return null;
    return (uri, {required headers}) => policyRequest(
      uri,
      headers: headers,
      verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
    );
  }

  /// Pins the currently playing progressive track and schedules the previous
  /// track for cleanup after it stops being active.
  void updatePlayback({
    Uri? uri,
    Map<String, String> headers = const {},
    String? cacheNamespace,
    bool verifyJapaneseAsmrMedia = false,
    required bool isPlaying,
  }) {
    if (_disposed) return;
    final currentProgressiveKey = uri != null && _canCache(uri)
        ? _keyFor(
            uri,
            headers,
            verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
          )
        : null;
    final nextActiveKey = isPlaying ? currentProgressiveKey : null;
    final previousActiveKey = _activeKey;
    if (previousActiveKey != nextActiveKey) {
      _activeKey = nextActiveKey;
      if (previousActiveKey != null) _scheduleCleanup(previousActiveKey);
    }

    final currentHlsKey = uri != null && cacheNamespace != null && _isHls(uri)
        ? _hlsKeyFor(uri, headers, cacheNamespace)
        : null;
    final nextActiveHlsKey = isPlaying ? currentHlsKey : null;
    final previousActiveHlsKey = _activeHlsKey;
    if (previousActiveHlsKey != nextActiveHlsKey) {
      _activeHlsKey = nextActiveHlsKey;
      if (previousActiveHlsKey != null) {
        final previous = _hlsEntries[previousActiveHlsKey];
        if (previous != null) {
          unawaited(_setHlsNamespaceActive(previous, active: false));
          _scheduleHlsCleanup(previousActiveHlsKey, previous);
        }
      }
    }
    if (currentHlsKey != null) {
      final entry = _hlsEntries.putIfAbsent(
        currentHlsKey,
        () => _CachedHlsNamespace(
          cacheNamespace: cacheNamespace!,
          headers: Map.unmodifiable(headers),
        ),
      );
      if (isPlaying) {
        _cancelHlsCleanup(entry);
        if (previousActiveHlsKey != nextActiveHlsKey) {
          unawaited(_setHlsNamespaceActive(entry, active: true));
        }
      } else {
        _scheduleHlsCleanup(currentHlsKey, entry);
      }
    }

    if (nextActiveKey != null) {
      _cancelCleanup(nextActiveKey);
    } else if (currentProgressiveKey != null) {
      _scheduleCleanup(currentProgressiveKey);
    }
  }

  static ja.LockCachingAudioSource _defaultSourceFactory({
    required Uri uri,
    required Map<String, String> headers,
    required File cacheFile,
    dynamic tag,
    ja.LockCachingAudioSourceHttpRequest? httpRequest,
  }) => ja.LockCachingAudioSource(
    uri,
    headers: headers,
    cacheFile: cacheFile,
    httpRequest: httpRequest,
    tag: tag,
  );

  static Future<ja.LockCachingAudioSourceHttpResponse>
  _requestWithAppHttpClient(
    Uri uri, {
    required Map<String, String> headers,
    required bool verifyJapaneseAsmrMedia,
  }) async {
    final request = http.Request('GET', uri)..headers.addAll(headers);
    final client = _sharedHttpClient ??= createAppHttpClient();
    final response = client is OkHttpHttpClient
        ? await client.send(
            request,
            verifyJapaneseAsmrMedia: verifyJapaneseAsmrMedia,
          )
        : await client.send(request);
    return ja.LockCachingAudioSourceHttpResponse(
      statusCode: response.statusCode,
      contentLength: response.contentLength,
      contentType: response.headers['content-type'],
      acceptRanges: response.headers['accept-ranges'],
      stream: response.stream,
    );
  }

  /// Schedules all inactive entries for cleanup, without deleting active audio.
  void clearIdle() {
    for (final key in _entries.keys.toList(growable: false)) {
      if (key != _activeKey) _scheduleCleanup(key, delay: Duration.zero);
    }
    for (final entry in _hlsEntries.entries.toList(growable: false)) {
      if (entry.key != _activeHlsKey) {
        _scheduleHlsCleanup(entry.key, entry.value, delay: Duration.zero);
      }
    }
  }

  Future<void> setIdleTimeout(Duration value) async {
    if (value <= Duration.zero) {
      throw ArgumentError.value(value, 'value');
    }
    idleTimeout = value;
    for (final key in _entries.keys.toList(growable: false)) {
      if (key != _activeKey) _scheduleCleanup(key, delay: value);
    }
    for (final entry in _hlsEntries.entries.toList(growable: false)) {
      if (entry.key != _activeHlsKey) {
        _scheduleHlsCleanup(entry.key, entry.value, delay: value);
      }
    }
  }

  Future<int> clearIdleAndWait() async {
    var removed = 0;
    for (final entry in _entries.entries.toList(growable: false)) {
      if (entry.key == _activeKey) continue;
      entry.value.cleanupTimer?.cancel();
      await _clearEntry(entry.key, entry.value);
      if (!_entries.containsKey(entry.key)) removed++;
    }
    for (final entry in _hlsEntries.entries.toList(growable: false)) {
      if (entry.key == _activeHlsKey) continue;
      entry.value.cleanupTimer?.cancel();
      final existed = _hlsEntries.containsKey(entry.key);
      await _clearHlsNamespace(entry.key, entry.value);
      if (existed && !_hlsEntries.containsKey(entry.key)) removed++;
    }

    final directory = await _getDirectory();
    final activeFile = _activeKey == null
        ? null
        : _entries[_activeKey]?.file.absolute.path;
    final retainedFiles = {
      ?activeFile,
      if (activeFile != null) '$activeFile.mime',
      for (final entry in _entries.values) entry.file.absolute.path,
    };
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || retainedFiles.contains(entity.absolute.path)) {
        continue;
      }
      try {
        await entity.delete();
        removed++;
      } on FileSystemException {
        // An in-use or concurrently removed cache file can be retried later.
      }
    }
    if (Platform.isAndroid) {
      try {
        final removedKeys = await _nativeHlsCacheChannel.invokeMethod<int>(
          'clearInactivePlaybackCache',
        );
        removed += removedKeys ?? 0;
      } on MissingPluginException {
        // The native playback cache is unavailable during platform teardown.
      }
    }
    return removed;
  }

  Future<int> storageSizeBytes() async {
    final directory = await _getDirectory();
    var bytes = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File) {
        try {
          bytes += await entity.length();
        } on FileSystemException {
          // Files can disappear while playback cleanup is running.
        }
      }
    }
    return bytes;
  }

  Future<int> hlsStorageSizeBytes() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _nativeHlsCacheChannel.invokeMethod<int>('cacheSpace') ?? 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException catch (error, stackTrace) {
      unawaited(
        recordDeveloperLog(
          developerLogs,
          'HLS 缓存空间读取失败',
          level: DeveloperLogLevel.warning,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return 0;
    }
  }

  void dispose() {
    _disposed = true;
    final activeHlsKey = _activeHlsKey;
    final activeHlsEntry = activeHlsKey == null
        ? null
        : _hlsEntries[activeHlsKey];
    if (activeHlsEntry != null) {
      unawaited(_setHlsNamespaceActive(activeHlsEntry, active: false));
    }
    _activeKey = null;
    _activeHlsKey = null;
    for (final entry in _entries.values) {
      entry.cleanupTimer?.cancel();
    }
    for (final entry in _hlsEntries.values) {
      entry.cleanupTimer?.cancel();
    }
    _entries.clear();
    _hlsEntries.clear();
  }

  Future<Directory> _getDirectory() =>
      _directory ??= _resolveAndPruneDirectory();

  Future<Directory> _resolveAndPruneDirectory() async {
    final root = await _directoryProvider();
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}asmr-client-audio-cache',
    );
    await directory.create(recursive: true);
    await _pruneStaleFiles(directory);
    return directory;
  }

  Future<void> _pruneStaleFiles(Directory directory) async {
    final cutoff = DateTime.now().subtract(idleTimeout);
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.endsWith('.part')) {
        final modified = (await entity.stat()).modified;
        if (modified.isBefore(cutoff)) await entity.delete();
        continue;
      }
      if (name.endsWith('.mime')) {
        final audioPath = entity.path.substring(
          0,
          entity.path.length - '.mime'.length,
        );
        if (!await File(audioPath).exists()) await entity.delete();
        continue;
      }
      final modified = (await entity.stat()).modified;
      if (modified.isBefore(cutoff)) await entity.delete();
    }
  }

  Future<void> _touchCache(File file) async {
    if (!await file.exists()) return;
    await file.setLastModified(DateTime.now());
  }

  void _scheduleCleanup(String key, {Duration? delay}) {
    final entry = _entries[key];
    if (entry == null || key == _activeKey || _disposed) return;
    entry.cleanupTimer?.cancel();
    entry.cleanupTimer = Timer(delay ?? idleTimeout, () {
      entry.cleanupTimer = null;
      if (key == _activeKey || _disposed) return;
      unawaited(_clearEntry(key, entry));
    });
  }

  Future<void> _clearEntry(String key, _CachedAudio entry) async {
    if (key == _activeKey || _disposed) return;
    final cleanup = Completer<void>();
    entry.cleanupInFlight = cleanup.future;
    try {
      await entry.source.clearCache();
      if (identical(_entries[key], entry)) _entries.remove(key);
    } catch (_) {
      // LockCachingAudioSource cannot be cleared during its initial download.
      // Retry later so an interrupted pause never tears down an active stream.
      unawaited(
        recordDeveloperLog(
          developerLogs,
          '音频缓存清理失败 key=$key，将在稍后重试',
          level: DeveloperLogLevel.warning,
        ),
      );
      if (identical(_entries[key], entry) && key != _activeKey && !_disposed) {
        _scheduleCleanup(key, delay: cleanupRetryDelay);
      }
    } finally {
      if (!cleanup.isCompleted) cleanup.complete();
      if (identical(entry.cleanupInFlight, cleanup.future)) {
        entry.cleanupInFlight = null;
      }
    }
  }

  void _cancelCleanup(String key) {
    final entry = _entries[key];
    entry?.cleanupTimer?.cancel();
    if (entry != null) entry.cleanupTimer = null;
  }

  void _scheduleHlsCleanup(
    String key,
    _CachedHlsNamespace entry, {
    Duration? delay,
  }) {
    if (key == _activeHlsKey || _disposed) return;
    entry.cleanupTimer?.cancel();
    entry.cleanupTimer = Timer(delay ?? idleTimeout, () {
      entry.cleanupTimer = null;
      if (key == _activeHlsKey || _disposed) return;
      unawaited(_clearHlsNamespace(key, entry));
    });
  }

  Future<void> _clearHlsNamespace(String key, _CachedHlsNamespace entry) async {
    if (key == _activeHlsKey || _disposed) return;
    final existingCleanup = entry.cleanupInFlight;
    if (existingCleanup != null) {
      await existingCleanup;
      return;
    }
    final cleanup = Completer<void>();
    entry.cleanupInFlight = cleanup.future;
    try {
      if (key == _activeHlsKey || _disposed) return;
      await _hlsNamespaceClearer(
        cacheNamespace: entry.cacheNamespace,
        headers: entry.headers,
      );
      if (identical(_hlsEntries[key], entry)) _hlsEntries.remove(key);
    } catch (_) {
      unawaited(
        recordDeveloperLog(
          developerLogs,
          'HLS 缓存清理失败 namespace=${entry.cacheNamespace}，将在稍后重试',
          level: DeveloperLogLevel.warning,
        ),
      );
      if (identical(_hlsEntries[key], entry) &&
          key != _activeHlsKey &&
          !_disposed) {
        _scheduleHlsCleanup(key, entry, delay: cleanupRetryDelay);
      }
    } finally {
      if (!cleanup.isCompleted) cleanup.complete();
      if (identical(entry.cleanupInFlight, cleanup.future)) {
        entry.cleanupInFlight = null;
      }
    }
  }

  void _cancelHlsCleanup(_CachedHlsNamespace entry) {
    entry.cleanupTimer?.cancel();
    entry.cleanupTimer = null;
  }

  Future<void> _setHlsNamespaceActive(
    _CachedHlsNamespace entry, {
    required bool active,
  }) async {
    try {
      await _hlsNamespaceActiveSetter(
        cacheNamespace: entry.cacheNamespace,
        headers: entry.headers,
        active: active,
      );
    } catch (_) {
      // The native cache is only available on Android; playback still works
      // without namespace pinning on other platforms.
      unawaited(
        recordDeveloperLog(
          developerLogs,
          'HLS 缓存活动状态同步失败 namespace=${entry.cacheNamespace} active=$active',
          level: DeveloperLogLevel.warning,
        ),
      );
    }
  }

  String _keyFor(
    Uri uri,
    Map<String, String> requestHeaders, {
    String? cacheNamespace,
    bool verifyJapaneseAsmrMedia = false,
  }) {
    final normalizedHeaders = <String, String>{};
    for (final entry in requestHeaders.entries) {
      final name = entry.key.trim().toLowerCase();
      if (name.isEmpty) continue;
      final previous = normalizedHeaders[name];
      if (previous != null && previous != entry.value) {
        throw ArgumentError.value(
          requestHeaders,
          'requestHeaders',
          '同一 HTTP 请求头不能以不同大小写重复并使用不同值',
        );
      }
      normalizedHeaders[name] = entry.value;
    }
    final headers = normalizedHeaders.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'uri': uri.toString(),
              'cacheNamespace': cacheNamespace,
              'headers': {for (final entry in headers) entry.key: entry.value},
              if (verifyJapaneseAsmrMedia) 'verifyJapaneseAsmrMedia': true,
            }),
          ),
        )
        .toString();
  }

  String _hlsKeyFor(
    Uri uri,
    Map<String, String> requestHeaders,
    String cacheNamespace,
  ) => _keyFor(uri, requestHeaders, cacheNamespace: cacheNamespace);

  bool _canCache(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    final path = uri.path.toLowerCase();
    return !path.endsWith('.m3u8') && !path.endsWith('.mpd');
  }

  bool _isHls(Uri uri) {
    final path = uri.path.toLowerCase();
    return path.endsWith('.m3u8') ||
        uri.fragment.toLowerCase().endsWith('.m3u8');
  }

  String _extensionFor(Uri uri) {
    final lastSegment = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final extension = lastSegment.contains('.')
        ? '.${lastSegment.split('.').last.toLowerCase()}'
        : '.audio';
    return RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)
        ? extension
        : '.audio';
  }
}

class _CachedAudio {
  _CachedAudio({required this.source, required this.file});

  final ja.LockCachingAudioSource source;
  final File file;
  Timer? cleanupTimer;
  Future<void>? cleanupInFlight;
}

class _CachedHlsNamespace {
  _CachedHlsNamespace({required this.cacheNamespace, required this.headers});

  final String cacheNamespace;
  final Map<String, String> headers;
  Timer? cleanupTimer;
  Future<void>? cleanupInFlight;
}
