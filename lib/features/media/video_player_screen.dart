import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../domain/media_kind.dart';
import '../../domain/track_node.dart';
import '../player/audio_playback_service.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.track,
    this.sourceKey,
    this.headers = const {},
    this.playback,
  });

  final TrackNode track;
  final String? sourceKey;
  final Map<String, String> headers;
  final PlaybackController? playback;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _controller;
  late Future<void> _initialization;
  Timer? _hideControlsTimer;
  bool _controlsVisible = true;

  @override
  void initState() {
    super.initState();
    _initialization = _initialize();
  }

  Future<void> _initialize() async {
    await widget.playback?.pause();
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    final uri = Uri.tryParse(rawUrl ?? '');
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw const FormatException('视频地址无效');
    }
    final controller = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: {
        ...mediaRequestHeaders(uri, sourceKey: widget.sourceKey),
        ...widget.headers,
      },
    );
    _controller = controller;
    await controller.initialize();
    if (!mounted || !identical(_controller, controller)) {
      await controller.dispose();
      return;
    }
    await controller.play();
    _scheduleControlsHide();
  }

  @override
  void didUpdateWidget(covariant VideoPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.headers != widget.headers) {
      final oldController = _controller;
      _controller = null;
      if (oldController != null) unawaited(oldController.dispose());
      _hideControlsTimer?.cancel();
      _controlsVisible = true;
      _initialization = _initialize();
    }
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.track.title)),
    body: Padding(
      padding: EdgeInsets.only(
        bottom:
            miniPlayerInset(widget.playback) +
            MediaQuery.paddingOf(context).bottom,
      ),
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: FutureBuilder<void>(
            future: _initialization,
            builder: (context, snapshot) {
              if (snapshot.hasError) return _errorState(snapshot.error);
              final controller = _controller;
              if (snapshot.connectionState != ConnectionState.done ||
                  controller == null) {
                return const CircularProgressIndicator();
              }
              final aspectRatio = controller.value.aspectRatio;
              return AspectRatio(
                aspectRatio: aspectRatio.isFinite && aspectRatio > 0
                    ? aspectRatio
                    : 16 / 9,
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    if (value.hasError) {
                      return _errorState(value.errorDescription);
                    }
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleControls,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          VideoPlayer(controller),
                          if (_controlsVisible) ...[
                            const ColoredBox(color: Color(0x33000000)),
                            Positioned.fill(
                              child: Center(
                                child: IconButton.filledTonal(
                                  key: const ValueKey('video-play-pause'),
                                  tooltip: value.isPlaying ? '暂停' : '播放',
                                  iconSize: 38,
                                  onPressed: _togglePlayback,
                                  icon: Icon(
                                    value.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 12,
                              right: 12,
                              bottom: 8,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // video_player still builds this widget from
                                  // Flutter's legacy Material library.
                                  // ignore: deprecated_member_use
                                  MaterialUiCompatibilityBridge(
                                    child: VideoProgressIndicator(
                                      controller,
                                      allowScrubbing: true,
                                      colors: VideoProgressColors(
                                        playedColor: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        bufferedColor: Colors.white54,
                                        backgroundColor: Colors.white24,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Text(
                                        '${_time(value.position)} / ${_time(value.duration)}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        key: const ValueKey('video-replay-10'),
                                        tooltip: '后退 10 秒',
                                        color: Colors.white,
                                        onPressed: () => controller.seekTo(
                                          value.position -
                                              const Duration(seconds: 10),
                                        ),
                                        icon: const Icon(Icons.replay_10),
                                      ),
                                      IconButton(
                                        key: const ValueKey('video-forward-10'),
                                        tooltip: '前进 10 秒',
                                        color: Colors.white,
                                        onPressed: () => controller.seekTo(
                                          value.position +
                                              const Duration(seconds: 10),
                                        ),
                                        icon: const Icon(Icons.forward_10),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (value.isBuffering)
                            const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _errorState(Object? error) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, color: Colors.white70, size: 40),
        const SizedBox(height: 8),
        Text(
          error is FormatException
              ? error.message
              : readablePlaybackError(error?.toString()),
          style: const TextStyle(color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          onPressed: _retry,
          icon: const Icon(Icons.refresh),
          label: const Text('重新加载'),
        ),
      ],
    ),
  );

  void _retry() {
    final oldController = _controller;
    _controller = null;
    if (oldController != null) unawaited(oldController.dispose());
    setState(() {
      _initialization = _initialize();
    });
  }

  void _togglePlayback() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      controller.pause();
      _hideControlsTimer?.cancel();
      setState(() => _controlsVisible = true);
    } else {
      controller.play();
      _scheduleControlsHide();
    }
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible && (_controller?.value.isPlaying ?? false)) {
      _scheduleControlsHide();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _scheduleControlsHide() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  String _time(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    final hours = totalSeconds ~/ 3600;
    return hours > 0
        ? '$hours:${minutes.padLeft(2, '0')}:$seconds'
        : '$minutes:$seconds';
  }
}
