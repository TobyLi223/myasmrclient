import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/screen_awake_coordinator.dart';
import '../../data/local/work_repository.dart';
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
    this.artworkUrl,
    this.lyrics,
    this.lyricsUrl,
    required this.uri,
  });
  final String rj, sourceKey, sourceId, trackKey, title, album;
  final String? artworkUrl;
  final String? lyrics;
  final String? lyricsUrl;
  final String uri;
}

Map<String, String> streamHeadersFor(Uri uri) => mediaRequestHeaders(uri);

enum QueueLoadResult { loaded, empty, failed }

class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required WorkRepository works,
    required AudioPlaybackService audio,
    this.headersForTrack,
    this.autoNext,
  }) : _works = works,
       _audio = audio {
    _subscriptions.add(
      _audio.durationStream.listen((value) {
        duration = value;
        notifyListeners();
      }),
    );
    _subscriptions.add(_audio.positionStream.listen(_onPosition));
    _subscriptions.add(
      _audio.bufferedPositionStream.listen((value) {
        bufferedPosition = value;
        notifyListeners();
      }),
    );
    _subscriptions.add(
      _audio.completionStream.listen((_) {
        final action = AudioQueuePolicy(
          automaticNextEnabled: _automaticNextEnabled,
        ).completionAction(currentIndex, queue.length);
        if (action == AudioQueueCompletionAction.advance) {
          next();
        } else {
          pause();
        }
      }),
    );
    _subscriptions.add(
      _audio.playingStream.listen((value) {
        isPlaying = value;
        unawaited(ScreenAwakeCoordinator.instance.setPlaybackActive(value));
        notifyListeners();
      }),
    );
    _subscriptions.add(
      _audio.loadingStream.listen((value) {
        isLoading = value;
        notifyListeners();
      }),
    );
    _subscriptions.add(_audio.errorStream.listen(_setError));
    _subscriptions.add(_audio.currentIndexStream.listen(_onCurrentIndex));
  }
  final WorkRepository _works;
  final AudioPlaybackService _audio;
  final Future<Map<String, String>> Function(AudioTrack track)? headersForTrack;
  final bool Function()? autoNext;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  List<AudioTrack> queue = const [];
  int currentIndex = 0;
  Duration? duration;
  Duration position = Duration.zero;
  Duration bufferedPosition = Duration.zero;
  bool isPlaying = false;
  bool isLoading = false;
  String? errorMessage;
  DateTime? _sleepDeadline;
  Timer? _sleepTimer;
  Timer? _sleepCountdown;
  bool _isDisposed = false;
  Duration? get sleepTimerRemaining {
    final deadline = _sleepDeadline;
    if (deadline == null) return null;
    final remaining = deadline.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  AudioTrack? get currentTrack => queue.isEmpty ? null : queue[currentIndex];
  String? get artworkUrl => currentTrack?.artworkUrl;
  bool get _automaticNextEnabled => autoNext?.call() ?? true;
  bool get canPrevious =>
      currentIndex > 0 || position > const Duration(seconds: 3);
  bool get canNext => currentIndex + 1 < queue.length;

  final Map<String, bool> _favoriteCache = {};

  Future<bool> favoriteStatusFor(String rj) async {
    final cached = _favoriteCache[rj];
    if (cached != null) return cached;
    final work = await _works.getWork(rj);
    final favorite = work?.isFavorite ?? false;
    _favoriteCache[rj] = favorite;
    return favorite;
  }

  Future<bool> toggleFavorite(String rj) async {
    final next = !(await favoriteStatusFor(rj));
    await _works.setFavorite(rj, next);
    _favoriteCache[rj] = next;
    notifyListeners();
    return next;
  }

  Future<QueueLoadResult> loadQueue(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool restoreSavedState = true,
  }) async {
    if (tracks.isEmpty) {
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
    if (initialIndex < 0 || initialIndex >= tracks.length) {
      throw RangeError.index(initialIndex, tracks);
    }
    queue = List.unmodifiable(tracks);
    currentIndex = initialIndex;
    duration = null;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    isLoading = true;
    errorMessage = null;
    notifyListeners();
    try {
      if (restoreSavedState) {
        final first = queue[currentIndex];
        final saved = await _works.getPlaybackState(first.rj);
        if (saved != null &&
            saved.sourceKey == first.sourceKey &&
            saved.sourceId == first.sourceId) {
          final resumeIndex = queue.indexWhere(
            (item) =>
                item.trackKey == saved.trackKey &&
                item.sourceKey == saved.sourceKey &&
                item.sourceId == saved.sourceId,
          );
          if (resumeIndex >= 0) {
            currentIndex = resumeIndex;
            position = saved.position;
          }
        }
      }
      await _audio.setAutomaticNextEnabled(_automaticNextEnabled);
      await _loadQueue();
      if (position > Duration.zero) await _audio.seek(position);
      return errorMessage == null
          ? QueueLoadResult.loaded
          : QueueLoadResult.failed;
    } catch (error) {
      _setError(_readableError(error));
      return QueueLoadResult.failed;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadQueue() async {
    final items = <AudioQueueItem>[];
    for (final track in queue) {
      final uri = Uri.parse(track.uri);
      final headers = <String, String>{...streamHeadersFor(uri)};
      if (headersForTrack != null) {
        headers.addAll(await headersForTrack!(track));
      }
      items.add(
        AudioQueueItem(
          uri: uri,
          headers: headers,
          id: '${track.sourceKey}:${track.sourceId}:${track.trackKey}',
          title: track.title,
          album: track.album,
          artworkUrl: track.artworkUrl,
        ),
      );
    }
    await _audio.loadQueue(items, initialIndex: currentIndex);
  }

  Future<void> _onCurrentIndex(int? index) async {
    if (_isDisposed ||
        index == null ||
        index < 0 ||
        index >= queue.length ||
        index == currentIndex) {
      return;
    }
    currentIndex = index;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    duration = null;
    try {
      await _persist(Duration.zero);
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

  Future<void> play() => _runAudioAction(_audio.play);
  Future<void> playQueue(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
  }) async {
    final result = await loadQueue(
      tracks,
      initialIndex: initialIndex,
      restoreSavedState: false,
    );
    if (result != QueueLoadResult.loaded || errorMessage != null) return;
    await _runAudioAction(_audio.play, clearError: false);
  }

  Future<void> pause() => _runAudioAction(_audio.pause);

  Future<void> retry() => _runAudioAction(() async {
    await _audio.setAutomaticNextEnabled(_automaticNextEnabled);
    await _loadQueue();
    if (position > Duration.zero) await _audio.seek(position);
    await _audio.play();
  });

  Future<void> seek(Duration value) async {
    final total = duration;
    if (total != null) {
      value = Duration(
        milliseconds: value.inMilliseconds.clamp(0, total.inMilliseconds),
      );
    } else if (value.isNegative) {
      value = Duration.zero;
    }
    position = value;
    await _runAudioAction(() async {
      await _audio.seek(value);
      await _persist(value);
    }, notifyLoading: false);
    notifyListeners();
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
    if (!canNext) {
      await pause();
      return;
    }
    await _selectTrack(currentIndex + 1);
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

  Future<void> _selectTrack(int index) => _runAudioAction(() async {
    currentIndex = index;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    duration = null;
    notifyListeners();
    await _audio.seekToIndex(index);
    await _persist(Duration.zero);
    await _audio.play();
  });

  Future<void> _runAudioAction(
    Future<void> Function() action, {
    bool notifyLoading = true,
    bool clearError = true,
  }) async {
    if (clearError) errorMessage = null;
    if (notifyLoading) isLoading = true;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      _setError(_readableError(error));
    } finally {
      if (notifyLoading) isLoading = false;
      notifyListeners();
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
    notifyListeners();
  }

  Future<void> _onPosition(Duration value) async {
    position = value;
    try {
      await _persist(value);
    } catch (error) {
      errorMessage = _readableError(error);
    }
    notifyListeners();
  }

  Future<void> _persist(Duration value) async {
    final track = currentTrack;
    if (track == null) return;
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
    _isDisposed = true;
    unawaited(ScreenAwakeCoordinator.instance.setPlaybackActive(false));
    _sleepTimer?.cancel();
    _sleepCountdown?.cancel();
    await Future.wait(_subscriptions.map((sub) => sub.cancel()));
    await _audio.dispose();
    super.dispose();
  }
}
