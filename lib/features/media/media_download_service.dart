import 'dart:convert';

import 'package:flutter/services.dart';

import '../../app/developer_log.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/media_kind.dart';
import '../../domain/source_display_name.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../../domain/work.dart';
import '../player/audio_playback_service.dart';
import '../player/hls_range_download_service.dart';

const _mediaDownloadChannel = MethodChannel(
  'com.asmrclient.asmr_client/media_downloads',
);

enum MediaDownloadState { pending, running, paused, complete, failed }

class MediaDownloadRequest {
  const MediaDownloadRequest({
    required this.sourceKey,
    required this.sourceName,
    required this.sourceId,
    required this.rj,
    required this.trackKey,
    required this.title,
    required this.url,
    required this.relativePath,
    required this.workSnapshot,
    this.headers = const {},
    this.hlsDownloadId,
    this.hlsCacheNamespace,
    this.hlsStartMs,
    this.hlsEndMs,
  });

  final String sourceKey;
  final String sourceName;
  final String sourceId;
  final String rj;
  final String trackKey;
  final String title;
  final String url;
  final String relativePath;
  final String workSnapshot;
  final Map<String, String> headers;
  final String? hlsDownloadId;
  final String? hlsCacheNamespace;
  final int? hlsStartMs;
  final int? hlsEndMs;

  String get taskKey => '$sourceKey|$sourceId|$trackKey';

  bool get usesHlsCache => hlsDownloadId != null;

  Map<String, Object?> toChannelArguments() => {
    'taskKey': taskKey,
    'sourceKey': sourceKey,
    'sourceName': sourceName,
    'sourceId': sourceId,
    'rj': rj,
    'trackKey': trackKey,
    'title': title,
    'url': url,
    'relativePath': relativePath,
    'workSnapshot': workSnapshot,
    'headers': headers,
    if (usesHlsCache) ...{
      'hlsDownloadId': hlsDownloadId,
      'hlsCacheNamespace': hlsCacheNamespace,
      'hlsStartMs': hlsStartMs,
      'hlsEndMs': hlsEndMs,
    },
  };
}

/// Uses the playback track identity and default headers for shared HLS caching.
MediaDownloadRequest mediaDownloadRequestForTrack({
  required SourceWork source,
  required TrackNode track,
  required Work work,
  required String relativePath,
  Map<String, String> headers = const {},
}) {
  final rawUrl = track.downloadUrl ?? track.streamUrl;
  if (rawUrl == null || rawUrl.trim().isEmpty) {
    throw const FormatException('没有可下载的文件地址');
  }
  final uri = Uri.parse(rawUrl);
  final requestHeaders = imageRequestHeaders(
    uri,
    sourceKey: source.sourceKey,
    suppliedHeaders: headers,
  );
  final isHls =
      uri.path.toLowerCase().endsWith('.m3u8') ||
      uri.fragment.toLowerCase().endsWith('.m3u8') ||
      uri.fragment.startsWith('eara-chapter=');
  final hlsSpec = isHls
      ? HlsRangeDownloadSpec.fromQueueItem(
          AudioQueueItem(
            uri: uri,
            headers: requestHeaders,
            id: '${source.sourceKey}:${source.sourceId}:${track.trackKey}',
            title: track.title,
            album: work.title,
            artworkUrl: source.coverUrl,
          ),
        )
      : null;
  return MediaDownloadRequest(
    sourceKey: source.sourceKey,
    sourceName: sourceDisplayName(source.sourceKey),
    sourceId: source.sourceId,
    rj: mediaDownloadWorkDirectoryId(source),
    trackKey: track.trackKey,
    title: track.title,
    url: uri.toString(),
    relativePath: relativePath,
    workSnapshot: encodeWorkDownloadSnapshot(work),
    headers: requestHeaders,
    hlsDownloadId: hlsSpec?.downloadId,
    hlsCacheNamespace: hlsSpec?.cacheNamespace,
    hlsStartMs: hlsSpec?.startMs,
    hlsEndMs: hlsSpec?.endMs,
  );
}

/// The legacy download record uses its `rj` field for the snapshot directory.
String mediaDownloadWorkDirectoryId(SourceWork source) =>
    source.sourceKey == japaneseAsmrSourceKey && source.rj.trim().isEmpty
    ? 'post-${source.sourceId}'
    : source.rj;

class MediaDownloadRecord {
  const MediaDownloadRecord({
    required this.id,
    required this.taskKey,
    required this.sourceKey,
    required this.sourceName,
    required this.sourceId,
    required this.rj,
    required this.trackKey,
    required this.title,
    required this.relativePath,
    required this.state,
    required this.bytesDownloaded,
    required this.totalBytes,
    required this.createdAt,
    this.kind = 'file',
    this.reason,
    this.localUri,
  });

  final String id;
  final String taskKey;
  final String sourceKey;
  final String sourceName;
  final String sourceId;
  final String rj;
  final String trackKey;
  final String title;
  final String relativePath;
  final MediaDownloadState state;
  final int bytesDownloaded;
  final int totalBytes;
  final int createdAt;
  final String kind;
  final int? reason;
  final String? localUri;

  bool get isHlsCache => kind == 'hls-cache';
  bool get canExport => !isHlsCache && state == MediaDownloadState.complete;

  double? get progress => totalBytes > 0 ? bytesDownloaded / totalBytes : null;

  factory MediaDownloadRecord.fromMap(Map<Object?, Object?> map) {
    final stateName = map['state']?.toString() ?? 'failed';
    return MediaDownloadRecord(
      id: _string(map['id']),
      taskKey: _string(map['taskKey']),
      sourceKey: _string(map['sourceKey']),
      sourceName: _string(map['sourceName']),
      sourceId: _string(map['sourceId']),
      rj: _string(map['rj']),
      trackKey: _string(map['trackKey']),
      title: _string(map['title']),
      relativePath: _string(map['relativePath']),
      state: MediaDownloadState.values.firstWhere(
        (state) => state.name == stateName,
        orElse: () => MediaDownloadState.failed,
      ),
      bytesDownloaded: _intOr(map['bytesDownloaded']) ?? 0,
      totalBytes: _intOr(map['totalBytes']) ?? -1,
      createdAt: _intOr(map['createdAt']) ?? 0,
      kind: map['kind'] == null ? 'file' : _string(map['kind']),
      reason: _intOr(map['reason']),
      localUri: map['localUri'] == null ? null : _string(map['localUri']),
    );
  }

  static String _string(Object? value) => value?.toString() ?? '';
  static int? _intOr(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
}

class MediaDownloadService {
  const MediaDownloadService({
    this.channel = _mediaDownloadChannel,
    this.developerLogs,
  });

  final MethodChannel channel;
  final DeveloperLogService? developerLogs;
  static DeveloperLogService? globalDeveloperLogs;
  static final Map<MethodChannel, Map<String, MediaDownloadState>>
  _lastStatesByChannel = {};
  DeveloperLogService? get _logs => developerLogs ?? globalDeveloperLogs;
  Map<String, MediaDownloadState> get _lastStates => _lastStatesByChannel
      .putIfAbsent(channel, () => <String, MediaDownloadState>{});

  Future<MediaDownloadRecord> enqueue(MediaDownloadRequest request) async {
    await recordDeveloperLog(
      _logs,
      '下载任务开始入队 source=${request.sourceKey} '
      'work=${request.sourceId} track=${request.trackKey} '
      'kind=${request.usesHlsCache ? 'hls-cache' : 'file'}',
    );
    try {
      final raw = await channel.invokeMapMethod<Object?, Object?>(
        'enqueue',
        request.toChannelArguments(),
      );
      if (raw == null) {
        throw PlatformException(
          code: 'empty_download_record',
          message: '下载服务没有返回任务信息',
        );
      }
      final record = MediaDownloadRecord.fromMap(raw);
      await recordDeveloperLog(
        _logs,
        '下载任务已加入队列 id=${record.id} state=${record.state.name}',
      );
      return record;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载任务入队失败 source=${request.sourceKey} work=${request.sourceId} '
        'track=${request.trackKey}',
        level: DeveloperLogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<List<MediaDownloadRecord>> list() async {
    try {
      final raw = await channel.invokeListMethod<Object?>('list');
      final records = (raw ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(MediaDownloadRecord.fromMap)
          .toList(growable: false);
      final currentIds = records.map((record) => record.id).toSet();
      for (final previousId in _lastStates.keys.toList(growable: false)) {
        if (!currentIds.contains(previousId)) {
          await recordDeveloperLog(
            _logs,
            '下载记录消失 id=$previousId，可能已被系统清理',
            level: DeveloperLogLevel.warning,
          );
          _lastStates.remove(previousId);
        }
      }
      for (final record in records) {
        final previous = _lastStates[record.id];
        if (previous != null && previous != record.state) {
          await recordDeveloperLog(
            _logs,
            '下载状态变化 id=${record.id} '
            '${previous.name}->${record.state.name}',
          );
        }
        _lastStates[record.id] = record.state;
      }
      await recordDeveloperLog(_logs, '下载列表读取完成 count=${records.length}');
      return records;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载列表读取失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> cancel(String id) async {
    try {
      await channel.invokeMethod<void>('cancel', {'id': id});
      await recordDeveloperLog(_logs, '下载任务已取消 id=$id');
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载任务取消失败 id=$id',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> remove(String id) async {
    try {
      await channel.invokeMethod<void>('remove', {'id': id});
      await recordDeveloperLog(_logs, '下载任务已删除 id=$id');
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载任务删除失败 id=$id',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> export(String id, {required String directoryUri}) async {
    try {
      final result = await channel.invokeMethod<String>('export', {
        'id': id,
        'directoryUri': directoryUri,
      });
      await recordDeveloperLog(
        _logs,
        '下载任务导出完成 id=$id result=${result == null ? 'empty' : 'ok'}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载任务导出失败 id=$id',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}

const mediaDownloadService = MediaDownloadService();

/// Encodes the detail data needed to keep an exported work usable offline.
///
/// Similar-work recommendations are intentionally omitted because they are
/// transient discovery results rather than part of the work itself.
String encodeWorkDownloadSnapshot(Work work) => jsonEncode({
  'schemaVersion': 1,
  'work': {
    'rj': work.rj,
    'title': work.title,
    'isFavorite': work.isFavorite,
    'isCloudFavorite': work.isCloudFavorite,
    'localFavoriteSources': work.localFavoriteSources.toList()..sort(),
    'notes': work.notes,
    'personalRating': work.personalRating,
    'personalReview': work.personalReview,
    'favoritedAt': work.favoritedAt?.toIso8601String(),
    'savedUpdatedAt': work.savedUpdatedAt?.toIso8601String(),
    'listeningState': work.listeningState.name,
  },
  'sources': [
    for (final source in work.sourceWorks)
      {
        'sourceKey': source.sourceKey,
        'sourceId': source.sourceId,
        'sourceName': sourceDisplayName(source.sourceKey),
        'rj': source.rj,
        'title': source.title,
        'coverUrl': source.coverUrl,
        'thumbnailCoverUrl': source.thumbnailCoverUrl,
        'pageUrl': source.pageUrl,
        'metadataJson': source.metadataJson,
        'tags': source.tags,
        'durationMs': source.duration?.inMilliseconds,
        'tracks': [
          for (final track in source.tracks)
            {
              'trackKey': track.trackKey,
              'parentKey': track.parentKey,
              'title': track.title,
              'type': track.type,
              'durationMs': track.duration?.inMilliseconds,
              'streamUrl': track.streamUrl,
              'downloadUrl': track.downloadUrl,
              'mimeType': track.mimeType,
              'fileSizeBytes': track.fileSizeBytes,
              'sortOrder': track.sortOrder,
              'extraJson': track.extraJson,
            },
        ],
      },
  ],
});

String safeMediaPathSegment(String value, {String fallback = 'media'}) {
  final normalized = value
      .replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  return normalized.isEmpty ? fallback : normalized;
}

String mediaRelativePath({
  required String sourceName,
  required String rj,
  required Iterable<String> parentFolders,
  required String fileName,
}) => [
  safeMediaPathSegment(sourceName, fallback: '来源'),
  safeMediaPathSegment(rj, fallback: 'unknown'),
  ...parentFolders
      .map((folder) => safeMediaPathSegment(folder))
      .where((folder) => folder.isNotEmpty),
  safeMediaPathSegment(fileName),
].join('/');
