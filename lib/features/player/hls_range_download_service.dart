import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../app/developer_log.dart';
import '../../domain/eara_chapter_reference.dart';
import '../../domain/japanese_asmr_entry.dart';
import 'audio_playback_service.dart';

const _hlsDownloadChannel = MethodChannel(
  'com.asmrclient.asmr_client/hls_downloads',
);
const _hlsDownloadEvents = EventChannel(
  'com.asmrclient.asmr_client/hls_download_events',
);

/// Builds and controls native HLS time-range downloads.
///
/// The native downloader stores HLS segments in the same Media3 cache used by
/// playback. For Eara tracks, the chapter fragment supplies the requested
/// interval while playback keeps its existing native clipping source.
class HlsRangeDownloadService {
  const HlsRangeDownloadService({
    this.methodChannel = _hlsDownloadChannel,
    this.eventChannel = _hlsDownloadEvents,
    this.developerLogs,
  });

  final MethodChannel methodChannel;
  final EventChannel eventChannel;
  final DeveloperLogService? developerLogs;

  Stream<HlsRangeDownloadEvent> get events =>
      eventChannel.receiveBroadcastStream().map((event) {
        final parsed = HlsRangeDownloadEvent.fromMap(
          Map<Object?, Object?>.from(event as Map),
        );
        unawaited(
          recordDeveloperLog(
            developerLogs,
            'HLS 下载事件 id=${parsed.downloadId} state=${parsed.state.name}',
            level: parsed.state == HlsRangeDownloadState.failed
                ? DeveloperLogLevel.warning
                : DeveloperLogLevel.info,
            error: parsed.error,
          ),
        );
        return parsed;
      });

  Future<String> download(AudioQueueItem item) async {
    final spec = HlsRangeDownloadSpec.fromQueueItem(item);
    try {
      await methodChannel.invokeMethod<void>(
        'startRangeDownload',
        spec.toChannelArguments(),
      );
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间下载已开始 id=${spec.downloadId} startMs=${spec.startMs} '
        'endMs=${spec.endMs ?? 'end'}',
      );
      return spec.downloadId;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间下载启动失败 id=${spec.downloadId}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<bool> cancel(AudioQueueItem item) async {
    final spec = HlsRangeDownloadSpec.fromQueueItem(item);
    try {
      final result =
          await methodChannel.invokeMethod<bool>('cancelRangeDownload', {
            'downloadId': spec.downloadId,
          }) ??
          false;
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间下载已取消 id=${spec.downloadId} accepted=$result',
      );
      return result;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间下载取消失败 id=${spec.downloadId}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> remove(AudioQueueItem item) async {
    final spec = HlsRangeDownloadSpec.fromQueueItem(item);
    try {
      await methodChannel.invokeMethod<void>(
        'removeRangeDownload',
        spec.toChannelArguments(),
      );
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间缓存已清理 id=${spec.downloadId}',
      );
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        developerLogs,
        'HLS 区间缓存清理失败 id=${spec.downloadId}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<int> cacheSpace() async {
    try {
      final bytes = await methodChannel.invokeMethod<int>('cacheSpace') ?? 0;
      await recordDeveloperLog(developerLogs, 'HLS 缓存空间读取完成 bytes=$bytes');
      return bytes;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        developerLogs,
        'HLS 缓存空间读取失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}

class HlsRangeDownloadSpec {
  const HlsRangeDownloadSpec({
    required this.downloadId,
    required this.cacheNamespace,
    required this.uri,
    required this.headers,
    required this.startMs,
    required this.endMs,
    this.isJapaneseAsmrMedia = false,
    this.allowInteractiveVerification = false,
  });

  final String downloadId;
  final String cacheNamespace;
  final Uri uri;
  final Map<String, String> headers;
  final int startMs;
  final int? endMs;
  final bool isJapaneseAsmrMedia;
  final bool allowInteractiveVerification;

  factory HlsRangeDownloadSpec.fromQueueItem(AudioQueueItem item) {
    final chapter = EaraChapterReference.parse(item.uri);
    final uri = chapter?.streamUri ?? item.uri;
    if (!_isHlsUri(uri)) {
      throw ArgumentError.value(item.uri, 'item.uri', '作品音轨不是 HLS');
    }

    final startMs = chapter?.start.inMilliseconds ?? 0;
    final endMs = chapter?.end?.inMilliseconds;
    final normalizedHeaders = item.headers.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    final stableId = sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'item': item.id,
              'uri': uri.toString(),
              'headers': {
                for (final header in normalizedHeaders)
                  header.key.toLowerCase(): header.value,
              },
              'startMs': startMs,
              'endMs': endMs,
            }),
          ),
        )
        .toString();

    return HlsRangeDownloadSpec(
      downloadId: stableId,
      cacheNamespace: item.id,
      uri: uri,
      headers: item.headers,
      startMs: startMs,
      endMs: endMs,
      isJapaneseAsmrMedia: item.id.startsWith('$japaneseAsmrSourceKey:'),
      allowInteractiveVerification: item.id.startsWith(
        '$japaneseAsmrSourceKey:',
      ),
    );
  }

  Map<String, Object?> toChannelArguments() => {
    'downloadId': downloadId,
    'cacheNamespace': cacheNamespace,
    'uri': uri.toString(),
    'headers': headers,
    'startMs': startMs,
    'endMs': endMs,
    if (isJapaneseAsmrMedia) 'isJapaneseAsmrMedia': true,
    if (allowInteractiveVerification) 'allowInteractiveVerification': true,
  };
}

class HlsRangeDownloadEvent {
  const HlsRangeDownloadEvent({
    required this.downloadId,
    required this.state,
    this.bytesDownloaded,
    this.contentLength,
    this.percentDownloaded,
    this.error,
  });

  final String downloadId;
  final HlsRangeDownloadState state;
  final int? bytesDownloaded;
  final int? contentLength;
  final double? percentDownloaded;
  final String? error;

  factory HlsRangeDownloadEvent.fromMap(Map<Object?, Object?> map) {
    final stateValue = map['state']?.toString() ?? 'failed';
    return HlsRangeDownloadEvent(
      downloadId: map['id']?.toString() ?? '',
      state: HlsRangeDownloadState.values.firstWhere(
        (state) => state.name == stateValue,
        orElse: () => HlsRangeDownloadState.failed,
      ),
      bytesDownloaded: _intOr(map['bytesDownloaded']),
      contentLength: _intOr(map['contentLength']),
      percentDownloaded: _doubleOr(map['percentDownloaded']),
      error: map['error']?.toString(),
    );
  }

  static int? _intOr(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');

  static double? _doubleOr(Object? value) => value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '');
}

enum HlsRangeDownloadState {
  queued,
  downloading,
  completed,
  cancelled,
  removed,
  failed,
}

bool _isHlsUri(Uri uri) =>
    uri.path.toLowerCase().endsWith('.m3u8') ||
    uri.fragment.toLowerCase().endsWith('.m3u8');
