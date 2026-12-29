import 'dart:async';
import 'dart:ui' show Color;

import 'package:audio_service/audio_service.dart' as svc;
import 'package:just_audio/just_audio.dart' as ja;

import '../../domain/eara_chapter_reference.dart';
import '../../domain/japanese_asmr_entry.dart';
import 'playback_audio_cache.dart';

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
  final source = _audioUriSource(
    chapter?.streamUri ?? item.uri,
    headers: item.headers,
    tag: tag,
    cacheNamespace: _isHlsUri(chapter?.streamUri ?? item.uri) ? item.id : null,
    allowInteractiveVerification: item.id.startsWith('$japaneseAsmrSourceKey:'),
  );
  if (chapter == null) return source;
  return ja.ClippingAudioSource(
    child: source,
    start: chapter.start,
    end: chapter.end,
    tag: tag,
  );
}

Future<ja.AudioSource> cachedAudioSourceForQueueItem(
  AudioQueueItem item,
  PlaybackAudioCache cache,
) async {
  final chapter = EaraChapterReference.parse(item.uri);
  // Eara chapter ranges are represented by HLS sources inside a native
  // ClippingAudioSource. Keep that path intact; just_audio's caching source
  // cannot currently be used as a clipping child.
  if (chapter != null || _isHlsUri(item.uri)) {
    return audioSourceForQueueItem(item);
  }
  final tag = svc.MediaItem(
    id: item.id,
    title: item.title,
    album: item.album,
    artUri: item.artworkUrl == null ? null : Uri.tryParse(item.artworkUrl!),
  );
  return cache.sourceFor(
    uri: item.uri,
    headers: item.headers,
    tag: tag,
    verifyJapaneseAsmrMedia: item.id.startsWith('$japaneseAsmrSourceKey:'),
  );
}

ja.UriAudioSource _audioUriSource(
  Uri uri, {
  required Map<String, String> headers,
  required dynamic tag,
  String? cacheNamespace,
  bool allowInteractiveVerification = false,
}) {
  if (_isHlsUri(uri)) {
    return ja.HlsAudioSource(
      uri,
      headers: headers,
      tag: tag,
      cacheNamespace: cacheNamespace,
      allowInteractiveVerification: allowInteractiveVerification,
    );
  }
  return ja.ProgressiveAudioSource(
    uri,
    headers: headers,
    tag: tag,
    allowInteractiveVerification: allowInteractiveVerification,
  );
}

bool _isHlsUri(Uri uri) =>
    uri.path.toLowerCase().endsWith('.m3u8') ||
    uri.fragment.toLowerCase().endsWith('.m3u8');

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
  Future<void> setPlaybackMode(PlaybackMode mode);
  Future<void> seekToIndex(int index);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> dispose();
}

abstract interface class AudioFocusConfigurable {
  Future<void> setIgnoreAudioFocus(bool ignore);
}

abstract interface class AudioSettingsConfigurable {
  Future<void> setPlaybackSpeed(double speed);
  Future<void> setVolumeMultiplier(double multiplier);
  Future<void> setChannelModes({
    required bool reverseChannels,
    required bool mergeChannels,
  });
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

enum AudioQueueCompletionAction { stop, advance, repeatCurrent }

enum PlaybackMode { sequence, repeatList, repeatOne }

class AudioQueuePolicy {
  const AudioQueuePolicy({
    required this.automaticNextEnabled,
    this.playbackMode = PlaybackMode.sequence,
  });

  final bool automaticNextEnabled;
  final PlaybackMode playbackMode;

  bool get advancesAutomatically =>
      playbackMode == PlaybackMode.repeatList ||
      (playbackMode == PlaybackMode.sequence && automaticNextEnabled);

  ja.LoopMode get loopMode => switch (playbackMode) {
    PlaybackMode.sequence => ja.LoopMode.off,
    PlaybackMode.repeatList => ja.LoopMode.all,
    PlaybackMode.repeatOne => ja.LoopMode.one,
  };

  int nativeIndex(int currentIndex) =>
      playbackMode == PlaybackMode.repeatOne ||
          (playbackMode == PlaybackMode.sequence && !automaticNextEnabled)
      ? 0
      : currentIndex;

  List<AudioQueueItem> nativeItems(
    List<AudioQueueItem> logicalItems, {
    required int currentIndex,
  }) {
    if (logicalItems.isEmpty) return const [];
    if (advancesAutomatically && playbackMode != PlaybackMode.repeatOne) {
      return List.unmodifiable(logicalItems);
    }
    return [logicalItems[currentIndex]];
  }

  int? automaticNextIndex(int currentIndex, int length) {
    if (length <= 0 || currentIndex < 0 || currentIndex >= length) return null;
    if (currentIndex + 1 < length) return currentIndex + 1;
    return playbackMode == PlaybackMode.repeatList ? 0 : null;
  }

  AudioQueueCompletionAction completionAction(int currentIndex, int length) {
    if (playbackMode == PlaybackMode.repeatOne) {
      return AudioQueueCompletionAction.repeatCurrent;
    }
    if (playbackMode == PlaybackMode.repeatList) {
      return length > 0
          ? AudioQueueCompletionAction.advance
          : AudioQueueCompletionAction.stop;
    }
    return automaticNextEnabled &&
            currentIndex + 1 < length &&
            currentIndex >= 0
        ? AudioQueueCompletionAction.advance
        : AudioQueueCompletionAction.stop;
  }
}

/// Explicit audio_service bridge. The app queue remains logical while the
/// native queue is reduced to one source when automatic-next is disabled.
class JustAudioPlaybackService extends svc.BaseAudioHandler
    with svc.QueueHandler, svc.SeekHandler
    implements
        AudioPlaybackService,
        AudioFocusConfigurable,
        AudioSettingsConfigurable {
  JustAudioPlaybackService([ja.AudioPlayer? player]) : this._(player, null);

  JustAudioPlaybackService.withCache({
    ja.AudioPlayer? player,
    required PlaybackAudioCache audioCache,
  }) : this._(player, audioCache);

  JustAudioPlaybackService._(ja.AudioPlayer? player, this._audioCache)
    : _player =
          player ??
          ja.AudioPlayer(
            // Native HLS requests reuse these headers for nested playlists and segments.
            useProxyForRequestHeaders: false,
          ) {
    _subscriptions.add(_player.currentIndexStream.listen(_onNativeIndex));
    _subscriptions.add(_player.playerStateStream.listen(_publishPlaybackState));
    _subscriptions.add(
      _player.durationStream.listen((_) => _publishCurrentItem()),
    );
  }

  final ja.AudioPlayer _player;
  final PlaybackAudioCache? _audioCache;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final StreamController<int?> _currentIndexController =
      StreamController<int?>.broadcast(sync: true);
  List<AudioQueueItem> _logicalItems = const [];
  List<ja.AudioSource> _nativeSources = const [];
  int _currentIndex = 0;
  int _nativeQueueGeneration = 0;
  int? _nativeQueueTransitionGeneration;
  bool _automaticNextEnabled = true;
  PlaybackMode _playbackMode = PlaybackMode.sequence;
  double _playbackSpeed = 1.0;
  double _volumeMultiplier = 1.0;
  bool _reverseChannels = false;
  bool _mergeChannels = false;
  bool _isDisposed = false;
  AudioQueuePolicy get _policy => AudioQueuePolicy(
    automaticNextEnabled: _automaticNextEnabled,
    playbackMode: _playbackMode,
  );
  static JustAudioPlaybackService? _production;

  static Future<void> initializeProduction() async {
    final service = JustAudioPlaybackService.withCache(
      audioCache: PlaybackAudioCache.instance,
    );
    await svc.AudioService.init<JustAudioPlaybackService>(
      builder: () => service,
      config: const svc.AudioServiceConfig(
        androidNotificationChannelId: 'com.asmrclient.asmr_client.playback',
        androidNotificationChannelName: 'ASMR 播放',
        androidNotificationIcon: 'drawable/ic_stat_playback',
        notificationColor: Color(0xFF526B62),
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
      ),
    );
    _production = service;
  }

  static AudioPlaybackService production() =>
      _production ??
      JustAudioPlaybackService.withCache(
        audioCache: PlaybackAudioCache.instance,
      );

  @override
  Stream<Duration?> get durationStream => _player.durationStream;
  @override
  Stream<Duration> get positionStream => _player.positionStream;
  @override
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  @override
  Stream<void> get completionStream => _player.playerStateStream
      .distinct()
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
    final generation = ++_nativeQueueGeneration;
    _nativeQueueTransitionGeneration = generation;
    _logicalItems = List.unmodifiable(items);
    _currentIndex = initialIndex;
    try {
      await _player.setLoopMode(_policy.loopMode);
      if (generation != _nativeQueueGeneration) return;
      if (!await _loadNativeQueue(generation)) return;
      if (generation != _nativeQueueGeneration) return;
      _publishLogicalQueue();
      _updateAudioCache();
      _currentIndexController.add(_currentIndex);
    } finally {
      if (_nativeQueueTransitionGeneration == generation) {
        _nativeQueueTransitionGeneration = null;
      }
    }
  }

  @override
  Future<void> setAutomaticNextEnabled(bool enabled) async {
    if (_automaticNextEnabled == enabled) return;
    _automaticNextEnabled = enabled;
    await _reconfigureQueueForPlaybackMode();
  }

  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {
    if (_playbackMode == mode) return;
    _playbackMode = mode;
    await _reconfigureQueueForPlaybackMode();
  }

  Future<void> _reconfigureQueueForPlaybackMode() async {
    if (_logicalItems.isEmpty) return;
    final generation = ++_nativeQueueGeneration;
    _nativeQueueTransitionGeneration = generation;
    final wasPlaying = _player.playing;
    final previousPosition = _player.position;
    try {
      await _player.setLoopMode(_policy.loopMode);
      await _player.setShuffleModeEnabled(false);
      if (generation != _nativeQueueGeneration) return;
      if (!await _loadNativeQueue(generation)) return;
      if (generation != _nativeQueueGeneration) return;
      if (previousPosition > Duration.zero) {
        await _player.seek(
          previousPosition,
          index: _policy.nativeIndex(_currentIndex),
        );
      }
      if (generation != _nativeQueueGeneration) return;
      if (wasPlaying) await _player.play();
      if (generation != _nativeQueueGeneration) return;
      _publishCurrentItem();
      _updateAudioCache();
      _currentIndexController.add(_currentIndex);
    } finally {
      if (_nativeQueueTransitionGeneration == generation) {
        _nativeQueueTransitionGeneration = null;
      }
    }
  }

  Future<bool> _loadNativeQueue(int generation) async {
    if (generation != _nativeQueueGeneration) return false;
    final logicalItems = _logicalItems;
    final logicalIndex = _currentIndex;
    final nativeItems = _policy.nativeItems(
      logicalItems,
      currentIndex: logicalIndex,
    );
    final cache = _audioCache;
    final sources = await Future.wait(
      nativeItems.map(
        (item) => cache == null
            ? Future.value(audioSourceForQueueItem(item))
            : cachedAudioSourceForQueueItem(item, cache),
      ),
    );
    final nativeIndex = _policy.nativeIndex(logicalIndex);
    await _player.setAudioSources(
      sources,
      initialIndex: nativeIndex,
      preload: true,
    );
    if (generation != _nativeQueueGeneration) return false;
    if (_player.sequence.length != sources.length ||
        _player.currentIndex != nativeIndex) {
      throw StateError(
        '原生播放队列未能定位到目标音轨 index=$nativeIndex '
        'count=${sources.length}',
      );
    }
    _nativeSources = sources;
    _currentIndex = logicalIndex;
    await _applyAudioSettings();
    return true;
  }

  @override
  Future<void> seekToIndex(int index) async {
    if (index < 0 || index >= _logicalItems.length) {
      throw RangeError.index(index, _logicalItems);
    }
    final generation = ++_nativeQueueGeneration;
    _nativeQueueTransitionGeneration = generation;
    final previousIndex = _currentIndex;
    _currentIndex = index;
    try {
      final expectedNativeLength = _policy
          .nativeItems(_logicalItems, currentIndex: index)
          .length;
      final canSeekWithinNativeQueue =
          expectedNativeLength == _logicalItems.length &&
          _player.sequence.length == expectedNativeLength;
      if (canSeekWithinNativeQueue &&
          _player.processingState != ja.ProcessingState.idle &&
          _player.processingState != ja.ProcessingState.loading &&
          _player.processingState != ja.ProcessingState.buffering) {
        await _player.seek(Duration.zero, index: _policy.nativeIndex(index));
        if (generation != _nativeQueueGeneration) return;
        if (_player.currentIndex != _policy.nativeIndex(index) &&
            !await _loadNativeQueue(generation)) {
          if (generation == _nativeQueueGeneration) {
            _currentIndex = previousIndex;
          }
          return;
        }
      } else {
        if (!await _loadNativeQueue(generation)) {
          if (generation == _nativeQueueGeneration) {
            _currentIndex = previousIndex;
          }
          return;
        }
      }
      if (generation != _nativeQueueGeneration) return;
      _currentIndex = index;
      _publishCurrentItem();
      _updateAudioCache();
      _currentIndexController.add(index);
    } finally {
      if (_nativeQueueTransitionGeneration == generation) {
        _nativeQueueTransitionGeneration = null;
      }
    }
  }

  Future<void> _selectFromMediaControl(int index) async {
    final wasPlaying = _player.playing;
    await seekToIndex(index);
    if (wasPlaying) await play();
  }

  void _onNativeIndex(int? index) {
    if (_isDisposed ||
        _nativeQueueTransitionGeneration != null ||
        index == null ||
        _logicalItems.isEmpty) {
      return;
    }
    if (_policy.advancesAutomatically) {
      if (index < 0 ||
          index >= _logicalItems.length ||
          index == _currentIndex) {
        return;
      }
      _currentIndex = index;
      _publishCurrentItem();
      _updateAudioCache();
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
        duration: _player.duration,
        artUri: item.artworkUrl == null ? null : Uri.tryParse(item.artworkUrl!),
      ),
    );
  }

  void _publishPlaybackState(ja.PlayerState state) {
    _updateAudioCache();
    final processingState = switch (state.processingState) {
      ja.ProcessingState.idle => svc.AudioProcessingState.idle,
      ja.ProcessingState.loading => svc.AudioProcessingState.loading,
      ja.ProcessingState.buffering => svc.AudioProcessingState.buffering,
      ja.ProcessingState.ready => svc.AudioProcessingState.ready,
      ja.ProcessingState.completed => svc.AudioProcessingState.completed,
    };
    final controls = <svc.MediaControl>[
      if (state.playing) svc.MediaControl.pause else svc.MediaControl.play,
      if (_currentIndex > 0 ||
          (_playbackMode == PlaybackMode.repeatList &&
              _logicalItems.length > 1))
        svc.MediaControl.skipToPrevious,
      if (_policy.automaticNextIndex(_currentIndex, _logicalItems.length) !=
          null)
        svc.MediaControl.skipToNext,
    ];
    playbackState.add(
      svc.PlaybackState(
        controls: controls,
        systemActions: const {svc.MediaAction.seek},
        androidCompactActionIndices: const [0],
        processingState: processingState,
        playing: state.playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex,
      ),
    );
  }

  void _updateAudioCache() {
    final cache = _audioCache;
    if (cache == null) return;
    if (_currentIndex < 0 || _currentIndex >= _logicalItems.length) {
      cache.updatePlayback(isPlaying: false);
      return;
    }
    final item = _logicalItems[_currentIndex];
    final chapter = EaraChapterReference.parse(item.uri);
    cache.updatePlayback(
      uri: chapter?.streamUri ?? item.uri,
      headers: item.headers,
      cacheNamespace: item.id,
      verifyJapaneseAsmrMedia: item.id.startsWith('$japaneseAsmrSourceKey:'),
      isPlaying: _player.playing,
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
    } else if (_playbackMode == PlaybackMode.repeatList &&
        _logicalItems.length > 1) {
      await _selectFromMediaControl(_logicalItems.length - 1);
    }
  }

  @override
  Future<void> play() async {
    await _refreshExpiredCurrentSource();
    await _player.play();
  }

  Future<void> _refreshExpiredCurrentSource() async {
    final cache = _audioCache;
    if (cache == null ||
        _currentIndex < 0 ||
        _currentIndex >= _logicalItems.length) {
      return;
    }
    final item = _logicalItems[_currentIndex];
    if (EaraChapterReference.parse(item.uri) != null || _isHlsUri(item.uri)) {
      return;
    }
    final nativeIndex = _policy.nativeIndex(_currentIndex);
    if (nativeIndex < 0 || nativeIndex >= _nativeSources.length) return;
    final cachedSource = await cachedAudioSourceForQueueItem(item, cache);
    if (identical(cachedSource, _nativeSources[nativeIndex])) return;

    final generation = ++_nativeQueueGeneration;
    _nativeQueueTransitionGeneration = generation;
    try {
      if (!await _loadNativeQueue(generation)) return;
      if (generation != _nativeQueueGeneration) return;
      _publishCurrentItem();
      _updateAudioCache();
      _currentIndexController.add(_currentIndex);
    } finally {
      if (_nativeQueueTransitionGeneration == generation) {
        _nativeQueueTransitionGeneration = null;
      }
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
    _publishPlaybackState(_player.playerState);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    _playbackSpeed = speed.isFinite ? speed.clamp(0.5, 3.0).toDouble() : 1.0;
    await _player.setSpeed(_playbackSpeed);
    _publishPlaybackState(_player.playerState);
  }

  @override
  Future<void> setVolumeMultiplier(double multiplier) async {
    _volumeMultiplier = multiplier.isFinite
        ? multiplier.clamp(1.0, 8.0).toDouble()
        : 1.0;
    await _player.setVolumeMultiplier(_volumeMultiplier);
  }

  @override
  Future<void> setChannelModes({
    required bool reverseChannels,
    required bool mergeChannels,
  }) async {
    _reverseChannels = reverseChannels;
    _mergeChannels = mergeChannels;
    await _player.setChannelModes(
      reverseChannels: _reverseChannels,
      mergeChannels: _mergeChannels,
    );
  }

  Future<void> _applyAudioSettings() async {
    await _player.setSpeed(_playbackSpeed);
    await _player.setVolumeMultiplier(_volumeMultiplier);
    await _player.setChannelModes(
      reverseChannels: _reverseChannels,
      mergeChannels: _mergeChannels,
    );
  }

  @override
  Future<void> setIgnoreAudioFocus(bool ignore) =>
      _player.setHandleAudioSessionActivation(!ignore);

  @override
  Future<void> dispose() async {
    _isDisposed = true;
    await Future.wait(
      _subscriptions.map((subscription) => subscription.cancel()),
    );
    _audioCache?.updatePlayback(isPlaying: false);
    await _currentIndexController.close();
    await _player.dispose();
  }
}
