import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../app/screen_awake_coordinator.dart';
import '../../data/local/work_repository.dart';
import '../../domain/media_auth_policy.dart';
import '../../domain/playback_state.dart';
import '../../domain/media_kind.dart';
import 'audio_playback_service.dart';

class AudioTrack {
  const AudioTrack({
    required this.rj,
    required this.sourceKey,
    required this.sourceId,
    required this.trackKey,
    required this.title,
    this.album = 'ASMR Client',
    this.workTitle,
    this.artworkUrl,
    this.lyrics,
    this.lyricsUrl,
    this.subtitleAttachments = const [],
    required this.uri,
  });
  final String rj, sourceKey, sourceId, trackKey, title, album;
  final String? workTitle;
  final String? artworkUrl;
  final String? lyrics;
  final String? lyricsUrl;
  final List<SubtitleAttachment> subtitleAttachments;
  final String uri;
}

class SubtitleAttachment {
  const SubtitleAttachment({required this.title, required this.url});

  final String title;
  final String url;
}

typedef PlaybackMediaHeadersLoader = Future<Map<String, String>> Function(
  String sourceKey,
  Uri uri,
);

Map<String, String> streamHeadersFor(Uri uri, {String? sourceKey}) =>
    mediaRequestHeaders(uri, sourceKey: sourceKey);

enum QueueLoadResult { loaded, empty, failed }

class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required this._works,
    required this._audio,
    this.headersForTrack,
    this.headersForMedia,
    this.autoNext,
    this.developerLogs,
  }) {
    _subscriptions.add(
      _audio.durationStream.listen((value) {
        if (value == null) return;
        duration = value;
        notifyListeners();
      }),
    );
    _subscriptions.add(_audio.positionStream.listen(_onPosition));
    _subscriptions.add(
      _audio.bufferedPositionStream.listen((value) => bufferedPosition = value),
    );
    _subscriptions.add(
      _audio.completionStream.listen((_) {
        final action = AudioQueuePolicy(
          automaticNextEnabled: _automaticNextEnabled,
          playbackMode: playbackMode,
        ).completionAction(currentIndex, queue.length);
        if (action == AudioQueueCompletionAction.advance) {
          unawaited(next());
        } else if (action == AudioQueueCompletionAction.repeatCurrent) {
          unawaited(_repeatCurrentTrack());
        } else {
          unawaited(pause());
        }
      }),
    );
    _subscriptions.add(
      _audio.playingStream.listen((value) {
        isPlaying = value;
        if (value) isLoading = false;
        unawaited(ScreenAwakeCoordinator.instance.setPlaybackActive(value));
        notifyListeners();
      }),
    );
    _subscriptions.add(
      _audio.loadingStream.listen((value) {
        isLoading = value && !isPlaying;
        notifyListeners();
      }),
    );
    _subscriptions.add(_audio.errorStream.listen(_setError));
    _subscriptions.add(_audio.currentIndexStream.listen(_onCurrentIndex));
  }
  final WorkRepository _works;
  final AudioPlaybackService _audio;
  final Future<Map<String, String>> Function(AudioTrack track)? headersForTrack;
  final PlaybackMediaHeadersLoader? headersForMedia;
  final bool Function()? autoNext;
  final DeveloperLogService? developerLogs;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  List<AudioTrack> queue = const [];
  int currentIndex = 0;
  Duration? duration;
  final ValueNotifier<Duration> positionListenable = ValueNotifier(
    Duration.zero,
  );
  final ValueNotifier<Duration> bufferedPositionListenable = ValueNotifier(
    Duration.zero,
  );
  late final Listenable timelineListenable = Listenable.merge([
    positionListenable,
    bufferedPositionListenable,
  ]);
  Duration _position = Duration.zero;
  Duration get position => _position;
  set position(Duration value) {
    final canPreviousBeforeUpdate = canPrevious;
    _position = value;
    positionListenable.value = value;
    if (canPreviousBeforeUpdate != canPrevious) notifyListeners();
  }

  Duration get bufferedPosition => bufferedPositionListenable.value;
  set bufferedPosition(Duration value) {
    bufferedPositionListenable.value = value;
  }

  bool isPlaying = false;
  bool isLoading = false;
  String? errorMessage;
  PlaybackMode playbackMode = PlaybackMode.sequence;
  Duration? segmentLoopStart;
  Duration? segmentLoopEnd;
  DateTime? _sleepDeadline;
  Timer? _sleepTimer;
  Timer? _sleepCountdown;
  Timer? _positionPersistTimer;
  static const _positionPersistInterval = Duration(seconds: 2);
  AudioTrack? _pendingPositionTrack;
  Duration? _pendingPosition;
  DateTime? _lastPositionPersistedAt;
  Future<void>? _positionPersistInFlight;
  bool _segmentLoopSeekInFlight = false;
  bool _isDisposed = false;
  int _requestGeneration = 0;
  int? _transitionGeneration;
  bool get _isTransitioning => _transitionGeneration != null;

  bool _isCurrentRequest(int requestId) =>
      !_isDisposed && requestId == _requestGeneration;

  Duration? get sleepTimerRemaining {
    final deadline = _sleepDeadline;
    if (deadline == null) return null;
    final remaining = deadline.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  AudioTrack? get currentTrack => queue.isEmpty ? null : queue[currentIndex];
  String? get artworkUrl => currentTrack?.artworkUrl;
  Future<Map<String, String>> loadMediaHeaders(String sourceKey, Uri uri) =>
      headersForMedia?.call(sourceKey, uri) ?? Future.value(const {});
  bool get _automaticNextEnabled => autoNext?.call() ?? true;
  bool get canPrevious =>
      currentIndex > 0 || position > const Duration(seconds: 3);
  bool get canNext => currentIndex + 1 < queue.length;

  final Map<String, bool> _favoriteCache = {};

  Future<bool> favoriteStatusFor(String rj) async {
    if (rj.trim().isEmpty) return false;
    final cached = _favoriteCache[rj];
    if (cached != null) return cached;
    final work = await _works.getWork(rj);
    final favorite = work?.isFavorite ?? false;
    _favoriteCache[rj] = favorite;
    return favorite;
  }

  Future<bool> toggleFavorite(String rj) async {
    if (rj.trim().isEmpty) return false;
    final next = !(await favoriteStatusFor(rj));
    await _works.setFavorite(rj, next);
    _favoriteCache[rj] = next;
    notifyListeners();
    return next;
  }

  Future<QueueLoadResult> loadQueue(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool restoreSavedPosition = true,
  }) {
    final requestId = ++_requestGeneration;
    return _loadQueueRequest(
      tracks,
      initialIndex: initialIndex,
      restoreSavedPosition: restoreSavedPosition,
      requestId: requestId,
    );
  }

  Future<QueueLoadResult> _loadQueueRequest(
    List<AudioTrack> tracks, {
    required int initialIndex,
    required bool restoreSavedPosition,
    required int requestId,
    Duration? initialPosition,
  }) async {
    final targetTracks = List<AudioTrack>.unmodifiable(tracks);
    final requestedIndex = initialIndex;
    if (tracks.isEmpty) {
      if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      _transitionGeneration = null;
      _resetSegmentLoop();
      _log('播放队列加载为空');
      queue = const [];
      currentIndex = 0;
      duration = null;
      position = Duration.zero;
      bufferedPosition = Duration.zero;
      isLoading = false;
      errorMessage = null;
      notifyListeners();
      return QueueLoadResult.empty;
    }
    if (requestedIndex < 0 || requestedIndex >= targetTracks.length) {
      throw RangeError.index(requestedIndex, targetTracks);
    }
    _transitionGeneration = requestId;
    await _flushPositionPersistence(
      force: true,
      track: currentTrack,
      value: position,
    );
    if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
    queue = targetTracks;
    currentIndex = requestedIndex;
    _resetSegmentLoop();
    _log(
      '播放队列加载开始 count=${targetTracks.length} index=$requestedIndex '
      'source=${targetTracks[requestedIndex].sourceKey} '
      'sourceId=${targetTracks[requestedIndex].sourceId} '
      'track=${targetTracks[requestedIndex].trackKey} '
      'restoreSavedPosition=$restoreSavedPosition '
      'autoNext=$_automaticNextEnabled',
    );
    duration = null;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    isLoading = true;
    errorMessage = null;
    notifyListeners();
    try {
      var targetIndex = requestedIndex;
      if (restoreSavedPosition && targetTracks[requestedIndex].rj.isNotEmpty) {
        if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
        final first = targetTracks[requestedIndex];
        final saved = await _works.getPlaybackState(first.rj);
        if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
        if (saved != null &&
            saved.sourceKey == first.sourceKey &&
            saved.sourceId == first.sourceId) {
          final resumeIndex = targetTracks.indexWhere(
            (item) =>
                item.trackKey == saved.trackKey &&
                item.sourceKey == saved.sourceKey &&
                item.sourceId == saved.sourceId,
          );
          if (resumeIndex >= 0) {
            targetIndex = resumeIndex;
            currentIndex = targetIndex;
            position = saved.position;
          }
        }
      }
      if (initialPosition != null) {
        position = initialPosition.isNegative ? Duration.zero : initialPosition;
      }
      if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      await _audio.setAutomaticNextEnabled(_automaticNextEnabled);
      if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      await _audio.setPlaybackMode(playbackMode);
      if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      if (!await _loadQueue(targetTracks, targetIndex, requestId)) {
        return QueueLoadResult.failed;
      }
      if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      final restorePosition = position;
      if (restorePosition > Duration.zero) {
        if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
        await _audio.seek(restorePosition);
        if (!_isCurrentRequest(requestId)) return QueueLoadResult.failed;
      }
      _log(
        '播放队列加载${errorMessage == null ? '完成' : '失败'} '
        'index=$currentIndex track=${currentTrack?.trackKey ?? 'none'} '
        'error=${errorMessage ?? 'none'}',
        level: errorMessage == null
            ? DeveloperLogLevel.info
            : DeveloperLogLevel.warning,
      );
      return errorMessage == null
          ? QueueLoadResult.loaded
          : QueueLoadResult.failed;
    } catch (error) {
      if (_isCurrentRequest(requestId)) _setError(_readableError(error));
      return QueueLoadResult.failed;
    } finally {
      if (_transitionGeneration == requestId) _transitionGeneration = null;
      if (_isCurrentRequest(requestId)) {
        isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> _loadQueue(
    List<AudioTrack> tracks,
    int targetIndex,
    int requestId,
  ) async {
    final queueSetup = Stopwatch()..start();
    final headerRequests = <String, Future<Map<String, String>>>{};
    final prepared = await Future.wait(
      tracks.map((track) async {
        if (!_isCurrentRequest(requestId)) return null;
        final headersTimer = Stopwatch()..start();
        final uri = Uri.parse(track.uri);
        final headers = <String, String>{
          ...streamHeadersFor(uri, sourceKey: track.sourceKey),
        };
        if (headersForTrack != null || headersForMedia != null) {
          if (!_isCurrentRequest(requestId)) return null;
          final headerKey =
              maySendAsmrOneToken(sourceKey: track.sourceKey, uri: uri)
              ? [
                  track.sourceKey,
                  track.sourceId,
                  uri.scheme.toLowerCase(),
                  uri.host.toLowerCase(),
                  uri.port,
                  uri.userInfo,
                ].join('|')
              : null;
          final headerRequest = headerKey == null
              ? _headersFor(track, uri)
              : headerRequests.putIfAbsent(
                  headerKey,
                  () => _headersFor(track, uri),
                );
          final trackHeaders = await headerRequest;
          if (!_isCurrentRequest(requestId)) return null;
          headers.addAll(trackHeaders);
        }
        _log(
          '播放请求准备 source=${track.sourceKey} sourceId=${track.sourceId} '
          'track=${track.trackKey} auth=${headers.containsKey('authorization')} '
          'headerElapsedMs=${headersTimer.elapsedMilliseconds}',
        );
        return AudioQueueItem(
          uri: uri,
          headers: headers,
          id: '${track.sourceKey}:${track.sourceId}:${track.trackKey}',
          title: track.title,
          album: track.album,
          artworkUrl: track.artworkUrl,
        );
      }),
    );
    if (!_isCurrentRequest(requestId) || prepared.any((item) => item == null)) {
      return false;
    }
    final items = prepared.cast<AudioQueueItem>();
    await _audio.loadQueue(items, initialIndex: targetIndex);
    if (!_isCurrentRequest(requestId)) return false;
    _log(
      '原生播放队列已设置 count=${items.length} index=$targetIndex '
      'elapsedMs=${queueSetup.elapsedMilliseconds}',
    );
    return true;
  }

  Future<Map<String, String>> _headersFor(AudioTrack track, Uri uri) {
    final loader = headersForMedia;
    if (loader != null) return loader(track.sourceKey, uri);
    return headersForTrack!(track);
  }

  Future<void> _onCurrentIndex(int? index) async {
    if (_isDisposed ||
        _isTransitioning ||
        index == null ||
        index < 0 ||
        index >= queue.length ||
        index == currentIndex) {
      return;
    }
    final requestId = _requestGeneration;
    final previousTrack = currentTrack;
    final previousIndex = currentIndex;
    final previousPosition = position;
    clearSegmentLoop();
    currentIndex = index;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    duration = null;
    await _flushPositionPersistence(
      force: true,
      track: previousTrack,
      value: previousPosition,
    );
    if (!_isCurrentRequest(requestId) || _isTransitioning) return;
    _log(
      '原生播放索引更新 from=$previousIndex to=$index '
      'track=${queue[index].trackKey}',
    );
    try {
      final track = currentTrack;
      if (track != null) {
        await _flushPositionPersistence(
          force: true,
          track: track,
          value: Duration.zero,
        );
      }
    } catch (error) {
      errorMessage = _readableError(error);
    }
    if (_isDisposed) return;
    notifyListeners();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepCountdown?.cancel();
    _sleepDeadline = null;
    if (duration == null) {
      notifyListeners();
      return;
    }
    if (duration <= Duration.zero) {
      unawaited(pause());
      notifyListeners();
      return;
    }
    _sleepDeadline = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () {
      _sleepDeadline = null;
      _sleepCountdown?.cancel();
      _sleepCountdown = null;
      notifyListeners();
      unawaited(pause());
    });
    _sleepCountdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_sleepDeadline != null) notifyListeners();
    });
    notifyListeners();
  }

  Future<void> play() => _runAudioAction(_audio.play, notifyLoading: false);
  Future<void> playQueue(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool restoreSavedPosition = false,
    Duration? initialPosition,
  }) async {
    final requestId = ++_requestGeneration;
    _log('点播请求 count=${tracks.length} initialIndex=$initialIndex');
    final result = await _loadQueueRequest(
      tracks,
      initialIndex: initialIndex,
      restoreSavedPosition: restoreSavedPosition,
      requestId: requestId,
      initialPosition: initialPosition,
    );
    if (!_isCurrentRequest(requestId) ||
        result != QueueLoadResult.loaded ||
        errorMessage != null) {
      return;
    }
    _log('点播开始 index=$currentIndex track=${currentTrack?.trackKey ?? 'none'}');
    await _runAudioAction(_audio.play, clearError: false, requestId: requestId);
  }

  /// Loads a queue and starts playback without waiting for the long-lived
  /// native play future to finish.
  Future<QueueLoadResult> playQueueWhenReady(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool restoreSavedPosition = false,
    Duration? initialPosition,
  }) async {
    final requestId = ++_requestGeneration;
    _log('点播请求 count=${tracks.length} initialIndex=$initialIndex');
    final result = await _loadQueueRequest(
      tracks,
      initialIndex: initialIndex,
      restoreSavedPosition: restoreSavedPosition,
      requestId: requestId,
      initialPosition: initialPosition,
    );
    if (!_isCurrentRequest(requestId) ||
        result != QueueLoadResult.loaded ||
        errorMessage != null) {
      return QueueLoadResult.failed;
    }
    _log('点播开始 index=$currentIndex track=${currentTrack?.trackKey ?? 'none'}');
    unawaited(
      _runAudioAction(_audio.play, clearError: false, requestId: requestId),
    );
    return QueueLoadResult.loaded;
  }

  Future<void> pause() async {
    _requestGeneration++;
    await _runAudioAction(_audio.pause, notifyLoading: false);
    await _flushPositionPersistence(
      force: true,
      track: currentTrack,
      value: position,
    );
  }

  Future<void> retry() async {
    final requestId = ++_requestGeneration;
    final targetTracks = List<AudioTrack>.unmodifiable(queue);
    final targetIndex = currentIndex;
    final targetPosition = position;
    _transitionGeneration = requestId;
    try {
      await _runAudioAction(() async {
        if (!_isCurrentRequest(requestId)) return;
        await _audio.setAutomaticNextEnabled(_automaticNextEnabled);
        if (!_isCurrentRequest(requestId)) return;
        await _audio.setPlaybackMode(playbackMode);
        if (!_isCurrentRequest(requestId)) return;
        if (!await _loadQueue(targetTracks, targetIndex, requestId)) return;
        if (!_isCurrentRequest(requestId)) return;
        if (targetPosition > Duration.zero) {
          await _audio.seek(targetPosition);
          if (!_isCurrentRequest(requestId)) return;
        }
        await _audio.play();
      }, requestId: requestId);
    } finally {
      if (_transitionGeneration == requestId) _transitionGeneration = null;
    }
  }

  Future<void> seek(Duration value) async {
    final requestId = ++_requestGeneration;
    final total = duration;
    if (total != null) {
      value = Duration(
        milliseconds: value.inMilliseconds.clamp(0, total.inMilliseconds),
      );
    } else if (value.isNegative) {
      value = Duration.zero;
    }
    position = value;
    await _runAudioAction(
      () async {
        if (!_isCurrentRequest(requestId)) return;
        await _audio.seek(value);
        if (!_isCurrentRequest(requestId)) return;
        final track = currentTrack;
        if (track != null) {
          await _flushPositionPersistence(
            force: true,
            track: track,
            value: value,
          );
        }
      },
      notifyLoading: false,
      requestId: requestId,
    );
    if (_isCurrentRequest(requestId)) notifyListeners();
  }

  Future<void> seekBy(Duration offset) => seek(position + offset);

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (position > const Duration(seconds: 3) || currentIndex == 0) {
      await seek(Duration.zero);
      return;
    }
    await _selectTrack(currentIndex - 1);
  }

  Future<void> next() async {
    if (canNext) {
      await _selectTrack(currentIndex + 1);
      return;
    }
    if (playbackMode == PlaybackMode.repeatList && queue.length > 1) {
      await _selectTrack(0);
      return;
    }
    await pause();
  }

  Future<void> setPlaybackMode(PlaybackMode mode) async {
    if (playbackMode == mode) return;
    playbackMode = mode;
    notifyListeners();
    await _runAudioAction(
      () => _audio.setPlaybackMode(mode),
      notifyLoading: false,
    );
  }

  void markSegmentLoopStart() {
    segmentLoopStart = position;
    segmentLoopEnd = null;
    notifyListeners();
  }

  void markSegmentLoopEnd() {
    final start = segmentLoopStart;
    if (start == null) return;
    if (position <= start) {
      segmentLoopStart = position;
      segmentLoopEnd = start;
    } else {
      segmentLoopEnd = position;
    }
    notifyListeners();
  }

  void clearSegmentLoop() {
    if (segmentLoopStart == null && segmentLoopEnd == null) return;
    _resetSegmentLoop();
    notifyListeners();
  }

  void _resetSegmentLoop() {
    segmentLoopStart = null;
    segmentLoopEnd = null;
  }

  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= queue.length) {
      throw RangeError.index(index, queue);
    }
    if (index == currentIndex) {
      await play();
      return;
    }
    await _selectTrack(index);
  }

  Future<void> _selectTrack(int index) async {
    final requestId = ++_requestGeneration;
    _transitionGeneration = requestId;
    try {
      await _runAudioAction(() async {
        if (!_isCurrentRequest(requestId)) return;
        await _flushPositionPersistence(
          force: true,
          track: currentTrack,
          value: position,
        );
        if (!_isCurrentRequest(requestId)) return;
        currentIndex = index;
        clearSegmentLoop();
        position = Duration.zero;
        bufferedPosition = Duration.zero;
        duration = null;
        notifyListeners();
        await _audio.seekToIndex(index);
        if (!_isCurrentRequest(requestId)) return;
        final track = currentTrack;
        if (track != null) {
          await _flushPositionPersistence(
            force: true,
            track: track,
            value: Duration.zero,
          );
        }
        if (!_isCurrentRequest(requestId)) return;
        await _audio.play();
      }, requestId: requestId);
    } finally {
      if (_transitionGeneration == requestId) {
        _transitionGeneration = null;
        if (!_isDisposed) notifyListeners();
      }
    }
  }

  Future<void> _runAudioAction(
    Future<void> Function() action, {
    bool notifyLoading = true,
    bool clearError = true,
    int? requestId,
  }) async {
    if (_isDisposed || (requestId != null && !_isCurrentRequest(requestId))) {
      return;
    }
    var changed = false;
    if (clearError && errorMessage != null) {
      errorMessage = null;
      changed = true;
    }
    if (notifyLoading && !isLoading) {
      isLoading = true;
      changed = true;
    }
    if (changed) notifyListeners();
    try {
      await action();
      if (_isDisposed || (requestId != null && !_isCurrentRequest(requestId))) {
        return;
      }
    } catch (error) {
      if (!_isDisposed && (requestId == null || _isCurrentRequest(requestId))) {
        _setError(_readableError(error));
      }
    } finally {
      if (!_isDisposed && (requestId == null || _isCurrentRequest(requestId))) {
        if (notifyLoading && isLoading) {
          isLoading = false;
          notifyListeners();
        }
      }
    }
  }

  String _readableError(Object error) {
    final message = error.toString().replaceFirst(
      RegExp(r'^Bad state:\s*'),
      '',
    );
    return readablePlaybackError(message);
  }

  void _setError(String value) {
    errorMessage = value;
    isLoading = false;
    _log('播放错误 $value', level: DeveloperLogLevel.error);
    notifyListeners();
  }

  void _log(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
  }) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(logs.record(message, level: level).catchError((_) {}));
  }

  Future<void> _onPosition(Duration value) async {
    if (_isDisposed || _isTransitioning) return;
    position = value;
    final loopStart = segmentLoopStart;
    final loopEnd = segmentLoopEnd;
    if (loopStart != null &&
        loopEnd != null &&
        value >= loopEnd &&
        !_segmentLoopSeekInFlight) {
      _segmentLoopSeekInFlight = true;
      notifyListeners();
      try {
        await seek(loopStart);
      } finally {
        _segmentLoopSeekInFlight = false;
      }
      return;
    }
    _queuePositionPersistence(currentTrack, value);
  }

  Future<void> _repeatCurrentTrack() async {
    await seek(Duration.zero);
    if (!_isDisposed) await play();
  }

  void _queuePositionPersistence(AudioTrack? track, Duration value) {
    if (track == null || track.rj.isEmpty) return;
    _pendingPositionTrack = track;
    _pendingPosition = value;
    unawaited(
      _flushPositionPersistence().catchError(_handlePositionPersistError),
    );
  }

  Future<void> _flushPositionPersistence({
    bool force = false,
    AudioTrack? track,
    Duration? value,
  }) async {
    if (track != null && track.rj.isNotEmpty && value != null) {
      _pendingPositionTrack = track;
      _pendingPosition = value;
    }
    _positionPersistTimer?.cancel();
    _positionPersistTimer = null;

    final inFlight = _positionPersistInFlight;
    if (inFlight != null) {
      await inFlight;
      if (_pendingPosition != null) {
        await _flushPositionPersistence(force: force);
      }
      return;
    }

    final pendingTrack = _pendingPositionTrack;
    final pendingValue = _pendingPosition;
    if (pendingTrack == null || pendingValue == null) return;
    final lastPersisted = _lastPositionPersistedAt;
    final remaining = lastPersisted == null
        ? Duration.zero
        : _positionPersistInterval - DateTime.now().difference(lastPersisted);
    if (!force && remaining > Duration.zero) {
      _positionPersistTimer = Timer(remaining, () {
        _positionPersistTimer = null;
        unawaited(
          _flushPositionPersistence().catchError(_handlePositionPersistError),
        );
      });
      return;
    }

    _pendingPositionTrack = null;
    _pendingPosition = null;
    final write = _persist(pendingTrack, pendingValue);
    _positionPersistInFlight = write;
    try {
      await write;
      _lastPositionPersistedAt = DateTime.now();
    } catch (error) {
      _handlePositionPersistError(error);
    } finally {
      _positionPersistInFlight = null;
      if (_pendingPosition != null) {
        unawaited(
          _flushPositionPersistence().catchError(_handlePositionPersistError),
        );
      }
    }
  }

  void _handlePositionPersistError(Object error) {
    if (_isDisposed) return;
    errorMessage = _readableError(error);
    notifyListeners();
  }

  Future<void> _persist(AudioTrack track, Duration value) async {
    await _works.savePlaybackState(
      PlaybackState(
        rj: track.rj,
        sourceKey: track.sourceKey,
        sourceId: track.sourceId,
        trackKey: track.trackKey,
        position: value,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await _flushPositionPersistence(
      force: true,
      track: currentTrack,
      value: position,
    );
    _isDisposed = true;
    unawaited(ScreenAwakeCoordinator.instance.setPlaybackActive(false));
    _sleepTimer?.cancel();
    _sleepCountdown?.cancel();
    _positionPersistTimer?.cancel();
    await Future.wait(_subscriptions.map((sub) => sub.cancel()));
    await _audio.dispose();
    positionListenable.dispose();
    bufferedPositionListenable.dispose();
    super.dispose();
  }
}
