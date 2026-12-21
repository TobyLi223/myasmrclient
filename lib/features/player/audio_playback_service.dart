import 'dart:async';

import 'package:audio_service/audio_service.dart' as svc;
import 'package:just_audio/just_audio.dart' as ja;

import '../../domain/eara_chapter_reference.dart';

String readablePlaybackError(String? rawMessage) {
  final message = rawMessage?.trim() ?? '';
  final normalized = message.toLowerCase();
  if (RegExp(r'\b403\b|forbidden').hasMatch(normalized)) {
    return '服务器拒绝访问（HTTP 403），请检查账号权限或资源是否可用';
  }
  if (RegExp(r'\b401\b|unauthorized').hasMatch(normalized)) {
    return '登录状态已失效，请重新登录后重试';
  }
  if (RegExp(r'time.?out|timed out|sockettimeout').hasMatch(normalized)) {
    return '音频请求超时，请检查网络后重试';
  }
  if (RegExp(r'\b404\b|\b410\b|unknownhost|malformedurl|invalid url')
      .hasMatch(normalized)) {
    return '媒体地址无效或已失效，请刷新作品信息后重试';
  }
  final withoutUrls = message.replaceAll(
    RegExp(r'[a-z][a-z0-9+.-]*://[^\s"<>]+', caseSensitive: false),
    '[媒体地址已隐藏]',
  );
  final safeHeaders = withoutUrls.replaceAll(
    RegExp(
      r'\b(authorization|cookie|set-cookie)\b\s*[:=]\s*[^\r\n]+',
      caseSensitive: false,
    ),
    '[凭据已隐藏]',
  );
  final redacted = safeHeaders.replaceAll(
    RegExp(
      r'\b(authorization|cookie|set-cookie|token|signature|sig)\b\s*[:=]\s*[^\s,;]+',
      caseSensitive: false,
    ),
    '[凭据已隐藏]',
  );
  return redacted.isEmpty ? '音频播放失败，请重试' : redacted;
}

ja.AudioSource audioSourceForQueueItem(AudioQueueItem item) {
  final chapter = EaraChapterReference.parse(item.uri);
  final tag = svc.MediaItem(
    id: item.id,
    title: item.title,
    album: item.album,
    artUri: item.artworkUrl == null ? null : Uri.tryParse(item.artworkUrl!),
  );
  final source = ja.AudioSource.uri(
    chapter?.streamUri ?? item.uri,
    headers: item.headers,
    tag: tag,
  );
  if (chapter == null) return source;
  return ja.ClippingAudioSource(
    child: source,
    start: chapter.start,
    end: chapter.end,
    tag: tag,
  );
}

abstract interface class AudioPlaybackService {
  Stream<Duration?> get durationStream;
  Stream<Duration> get positionStream;
  Stream<Duration> get bufferedPositionStream;
  Stream<void> get completionStream;
  Stream<bool> get playingStream;
  Stream<bool> get loadingStream;
  Stream<String> get errorStream;
  Stream<int?> get currentIndexStream;
  Future<void> loadQueue(
    List<AudioQueueItem> items, {
    required int initialIndex,
  });
  Future<void> setAutomaticNextEnabled(bool enabled);
  Future<void> seekToIndex(int index);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> dispose();
}

class AudioQueueItem {
  const AudioQueueItem({
    required this.uri,
    required this.headers,
    required this.id,
    required this.title,
    required this.album,
    this.artworkUrl,
  });

  final Uri uri;
  final Map<String, String> headers;
  final String id;
  final String title;
  final String album;
  final String? artworkUrl;
}

enum AudioQueueCompletionAction { stop, advance }

class AudioQueuePolicy {
  const AudioQueuePolicy({required this.automaticNextEnabled});

  final bool automaticNextEnabled;

  List<AudioQueueItem> nativeItems(
    List<AudioQueueItem> logicalItems, {
    required int currentIndex,
  }) {
    if (automaticNextEnabled) return List.unmodifiable(logicalItems);
    if (logicalItems.isEmpty) return const [];
    return [logicalItems[currentIndex]];
  }

  int? automaticNextIndex(int currentIndex, int length) {
    if (currentIndex < 0 || currentIndex + 1 >= length) return null;
    return currentIndex + 1;
  }

  AudioQueueCompletionAction completionAction(int currentIndex, int length) {
    return automaticNextEnabled &&
            automaticNextIndex(currentIndex, length) != null
        ? AudioQueueCompletionAction.advance
        : AudioQueueCompletionAction.stop;
  }
}

/// Explicit audio_service bridge. The app queue remains logical while the
/// native queue is reduced to one source when automatic-next is disabled.
class JustAudioPlaybackService extends svc.BaseAudioHandler
    with svc.QueueHandler, svc.SeekHandler
    implements AudioPlaybackService {
  JustAudioPlaybackService([ja.AudioPlayer? player])
    : _player =
          player ??
          ja.AudioPlayer(
            // Native HLS requests reuse these headers for nested playlists and segments.
            useProxyForRequestHeaders: false,
          ) {
    _subscriptions.add(_player.currentIndexStream.listen(_onNativeIndex));
  }

  final ja.AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final StreamController<int?> _currentIndexController =
      StreamController<int?>.broadcast(sync: true);
  List<AudioQueueItem> _logicalItems = const [];
  int _currentIndex = 0;
  bool _automaticNextEnabled = true;
  bool _isDisposed = false;
  AudioQueuePolicy get _policy =>
      AudioQueuePolicy(automaticNextEnabled: _automaticNextEnabled);
  static JustAudioPlaybackService? _production;

  static Future<void> initializeProduction() async {
    final service = JustAudioPlaybackService();
    await svc.AudioService.init<JustAudioPlaybackService>(
      builder: () => service,
      config: const svc.AudioServiceConfig(
        androidNotificationChannelId: 'com.asmrclient.asmr_client.playback',
        androidNotificationChannelName: 'ASMR 播放',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
      ),
    );
    _production = service;
  }

  static AudioPlaybackService production() =>
      _production ?? JustAudioPlaybackService();

  @override
  Stream<Duration?> get durationStream => _player.durationStream;
  @override
  Stream<Duration> get positionStream => _player.positionStream;
  @override
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  @override
  Stream<void> get completionStream => _player.playerStateStream
      .where((state) => state.processingState == ja.ProcessingState.completed)
      .map((_) {});
  @override
  Stream<bool> get playingStream => _player.playingStream;
  @override
  Stream<bool> get loadingStream => _player.processingStateStream
      .map(
        (state) =>
            state == ja.ProcessingState.loading ||
            state == ja.ProcessingState.buffering,
      )
      .distinct();
  @override
  Stream<String> get errorStream =>
      _player.errorStream.map((error) => readablePlaybackError(error.message));
  @override
  Stream<int?> get currentIndexStream => _currentIndexController.stream;

  @override
  Future<void> loadQueue(
    List<AudioQueueItem> items, {
    required int initialIndex,
  }) async {
    if (items.isEmpty) return;
    if (initialIndex < 0 || initialIndex >= items.length) {
      throw RangeError.index(initialIndex, items);
    }
    _logicalItems = List.unmodifiable(items);
    _currentIndex = initialIndex;
    // LoopMode.off makes the one-source disabled queue stop at completion.
    // The logical queue remains available through BaseAudioHandler controls.
    await _player.setLoopMode(ja.LoopMode.off);
    await _loadNativeQueue();
    _publishLogicalQueue();
    _currentIndexController.add(_currentIndex);
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {
    _automaticNextEnabled = enabled;
    await _player.setLoopMode(ja.LoopMode.off);
  }

  Future<void> _loadNativeQueue() async {
    final nativeItems = _policy.nativeItems(
      _logicalItems,
      currentIndex: _currentIndex,
    );
    final sources = nativeItems
        .map(audioSourceForQueueItem)
        .toList(growable: false);
    await _player.setAudioSources(
      sources,
      initialIndex: _automaticNextEnabled ? _currentIndex : 0,
      preload: false,
    );
  }

  @override
  Future<void> seekToIndex(int index) async {
    if (index < 0 || index >= _logicalItems.length) {
      throw RangeError.index(index, _logicalItems);
    }
    _currentIndex = index;
    if (_automaticNextEnabled) {
      await _player.seek(Duration.zero, index: index);
    } else {
      await _loadNativeQueue();
    }
    _publishCurrentItem();
    _currentIndexController.add(index);
  }

  Future<void> _selectFromMediaControl(int index) async {
    final wasPlaying = _player.playing;
    await seekToIndex(index);
    if (wasPlaying) await play();
  }

  void _onNativeIndex(int? index) {
    if (_isDisposed || index == null || _logicalItems.isEmpty) return;
    if (_automaticNextEnabled) {
      if (index < 0 ||
          index >= _logicalItems.length ||
          index == _currentIndex) {
        return;
      }
      _currentIndex = index;
      _publishCurrentItem();
      _currentIndexController.add(index);
    }
  }

  void _publishLogicalQueue() {
    queue.add(
      _logicalItems
          .map(
            (item) => svc.MediaItem(
              id: item.id,
              title: item.title,
              album: item.album,
              artUri: item.artworkUrl == null
                  ? null
                  : Uri.tryParse(item.artworkUrl!),
            ),
          )
          .toList(growable: false),
    );
    _publishCurrentItem();
  }

  void _publishCurrentItem() {
    if (_currentIndex < 0 || _currentIndex >= _logicalItems.length) return;
    final item = _logicalItems[_currentIndex];
    mediaItem.add(
      svc.MediaItem(
        id: item.id,
        title: item.title,
        album: item.album,
        artUri: item.artworkUrl == null ? null : Uri.tryParse(item.artworkUrl!),
      ),
    );
  }

  @override
  Future<void> skipToNext() async {
    final index = _policy.automaticNextIndex(
      _currentIndex,
      _logicalItems.length,
    );
    if (index != null) await _selectFromMediaControl(index);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_currentIndex > 0) {
      await _selectFromMediaControl(_currentIndex - 1);
    }
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> dispose() async {
    _isDisposed = true;
    await Future.wait(
      _subscriptions.map((subscription) => subscription.cancel()),
    );
    await _currentIndexController.close();
    await _player.dispose();
  }
}
