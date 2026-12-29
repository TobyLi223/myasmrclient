import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../widgets/cached_cover_image.dart';
import 'playback_controller.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    this.controller,
    this.onFavorite,
    this.isFavorite,
    this.onOpenPlayer,
  });

  final PlaybackController? controller;
  final Future<void> Function(String rj)? onFavorite;
  final bool Function(String rj)? isFavorite;
  final Future<void> Function()? onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) => c.currentTrack == null
          ? const SizedBox.shrink()
          : _playerBar(context, c),
    );
  }

  Widget _playerBar(BuildContext context, PlaybackController c) {
    final colors = Theme.of(context).colorScheme;
    final track = c.currentTrack;
    final workTitle = _displayWorkTitle(track);
    final durationMs = c.duration?.inMilliseconds ?? 0;
    final canSeek = track != null && durationMs > 0;
    final buffered = canSeek
        ? c.bufferedPosition.inMilliseconds.clamp(0, durationMs) / durationMs
        : 0.0;

    return _SwipeToOpen(
      onSwipeUp: onOpenPlayer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: ClipRRect(
          key: const ValueKey('mini-player-surface'),
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: Container(
              width: double.infinity,
              key: const ValueKey('mini-player-new'),
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
              decoration: BoxDecoration(
                color: colors.surfaceContainer.withValues(alpha: 0.38),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: SizedBox(
                          key: ValueKey(track?.trackKey ?? 'empty'),
                          child: _artwork(
                            context,
                            c.artworkUrl,
                            track?.sourceKey,
                            colors,
                            c,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: track == null
                              ? null
                              : () {
                                  final opening = onOpenPlayer?.call();
                                  if (opening != null) unawaited(opening);
                                },
                          child: Padding(
                            padding: EdgeInsets.zero,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 160),
                                  child: Text(
                                    track?.title ?? '当前未播放',
                                    key: ValueKey(
                                      track?.trackKey ?? 'empty-title',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                  ),
                                ),
                                Text(
                                  track == null ? '播放控制会显示在这里' : workTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (c.isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: SizedBox(
                            key: ValueKey('player-loading'),
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      IconButton(
                        tooltip: '上一首',
                        onPressed: track == null || !c.canPrevious
                            ? null
                            : c.previous,
                        icon: const Icon(Icons.skip_previous_rounded, size: 21),
                        visualDensity: VisualDensity.compact,
                        constraints: BoxConstraints.tightFor(
                          width: 38,
                          height: 38,
                        ),
                      ),
                      IconButton(
                        tooltip: c.isPlaying ? '暂停' : '播放',
                        onPressed: track == null
                            ? null
                            : () async {
                                if (c.isPlaying) {
                                  await c.pause();
                                  return;
                                }
                                final opening = onOpenPlayer?.call();
                                if (opening != null) unawaited(opening);
                                unawaited(c.play());
                              },
                        visualDensity: VisualDensity.compact,
                        constraints: BoxConstraints.tightFor(
                          width: 38,
                          height: 38,
                        ),
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          child: Icon(
                            c.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey(c.isPlaying),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '下一首',
                        onPressed: track == null || !c.canNext ? null : c.next,
                        icon: const Icon(Icons.skip_next_rounded, size: 21),
                        visualDensity: VisualDensity.compact,
                        constraints: BoxConstraints.tightFor(
                          width: 38,
                          height: 38,
                        ),
                      ),
                    ],
                  ),
                  if (canSeek)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: AnimatedBuilder(
                        animation: c.timelineListenable,
                        builder: (context, _) => _MiniProgress(
                          played:
                              c.position.inMilliseconds.clamp(0, durationMs) /
                              durationMs,
                          buffered: buffered,
                          colors: colors,
                          onSeek: (fraction) => c.seek(
                            Duration(
                              milliseconds: (durationMs * fraction).round(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (c.errorMessage case final error?)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            error,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                        Tooltip(
                          message: '重试',
                          child: TextButton.icon(
                            onPressed: c.retry,
                            icon: const Icon(Icons.refresh),
                            label: const Text('重试'),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _displayWorkTitle(AudioTrack? track) {
    if (track == null) return '播放控制会显示在这里';
    final workTitle = track.workTitle?.trim();
    if (workTitle != null && workTitle.isNotEmpty) return workTitle;
    final album = track.album.trim();
    if (album.isNotEmpty && album != 'ASMR Client') return album;
    return track.title;
  }

  Widget _artwork(
    BuildContext context,
    String? url,
    String? sourceKey,
    ColorScheme colors,
    PlaybackController controller,
  ) {
    const size = 36.0;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(Icons.graphic_eq, color: colors.primary),
    );
    if (url == null || url.trim().isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox.square(
        dimension: size,
        child: CachedCoverImage(
          url: url,
          sourceKey: sourceKey,
          headersLoader: controller.loadMediaHeaders,
          fit: BoxFit.cover,
          decodeWidth: size.round() * 3,
          fallbackAspectRatio: 1,
        ),
      ),
    );
  }
}

class _SwipeToOpen extends StatefulWidget {
  const _SwipeToOpen({required this.child, this.onSwipeUp});

  final Widget child;
  final Future<void> Function()? onSwipeUp;

  @override
  State<_SwipeToOpen> createState() => _SwipeToOpenState();
}

class _SwipeToOpenState extends State<_SwipeToOpen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drag;
  int? _pointer;
  double _startY = 0;
  double _lastY = 0;
  Duration _lastTimestamp = Duration.zero;
  double _velocityY = 0;
  double _distance = 0;

  @override
  void initState() {
    super.initState();
    _drag = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 160),
    );
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _startY = event.position.dy;
    _lastY = event.position.dy;
    _lastTimestamp = event.timeStamp;
    _velocityY = 0;
    _distance = 0;
    _drag.stop();
    _drag.value = 0;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final elapsedMs = (event.timeStamp - _lastTimestamp).inMicroseconds / 1000;
    if (elapsedMs > 0) {
      _velocityY = (event.position.dy - _lastY) * 1000 / elapsedMs;
    }
    _lastY = event.position.dy;
    _lastTimestamp = event.timeStamp;
    _distance = event.position.dy - _startY;
    _drag.value = (-_distance / 84).clamp(0.0, 1.0);
  }

  void _finishPointer(int pointer) {
    if (pointer != _pointer) return;
    final shouldOpen = _distance < -44 || _velocityY < -650;
    _pointer = null;
    if (shouldOpen && widget.onSwipeUp != null) {
      unawaited(_openPlayerAndReset());
    } else {
      unawaited(_drag.animateBack(0, curve: Curves.easeOutCubic));
    }
    _distance = 0;
  }

  Future<void> _openPlayerAndReset() async {
    try {
      final opening = widget.onSwipeUp?.call();
      if (opening == null) return;
      await _drag.animateTo(1, curve: Curves.easeOutCubic);
      await opening;
    } finally {
      if (mounted) {
        await _drag.animateBack(0, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: (event) => _finishPointer(event.pointer),
    onPointerCancel: (event) {
      if (event.pointer != _pointer) return;
      _pointer = null;
      _distance = 0;
      unawaited(_drag.animateBack(0, curve: Curves.easeOutCubic));
    },
    child: AnimatedBuilder(
      animation: _drag,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, -84 * _drag.value),
        child: child,
      ),
    ),
  );
}

class _MiniProgress extends StatefulWidget {
  const _MiniProgress({
    required this.played,
    required this.buffered,
    required this.colors,
    required this.onSeek,
  });

  final double played;
  final double buffered;
  final ColorScheme colors;
  final ValueChanged<double> onSeek;

  @override
  State<_MiniProgress> createState() => _MiniProgressState();
}

class _MiniProgressState extends State<_MiniProgress> {
  double? _dragFraction;

  bool get _dragging => _dragFraction != null;

  double _fractionAt(Offset localPosition, double width) {
    if (width <= 0) return 0;
    return (localPosition.dx / width).clamp(0.0, 1.0);
  }

  void _updateDrag(Offset localPosition, double width) {
    final fraction = _fractionAt(localPosition, width);
    if (_dragFraction == fraction) return;
    setState(() => _dragFraction = fraction);
  }

  void _finishDrag() {
    final fraction = _dragFraction;
    if (fraction == null) return;
    setState(() => _dragFraction = null);
    widget.onSeek(fraction);
  }

  void _cancelDrag() {
    if (_dragFraction == null) return;
    setState(() => _dragFraction = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fraction = _dragFraction ?? widget.played;
        final thumbSize = _dragging ? 12.0 : 10.0;
        final thumbLeft = (constraints.maxWidth * fraction - thumbSize / 2)
            .clamp(0.0, math.max(0.0, constraints.maxWidth - thumbSize))
            .toDouble();
        return GestureDetector(
          key: const ValueKey('mini-player-seek'),
          behavior: HitTestBehavior.opaque,
          onPanStart: (details) =>
              _updateDrag(details.localPosition, constraints.maxWidth),
          onPanUpdate: (details) =>
              _updateDrag(details.localPosition, constraints.maxWidth),
          onPanEnd: (_) => _finishDrag(),
          onPanCancel: _cancelDrag,
          onTapUp: (details) {
            final fraction = _fractionAt(
              details.localPosition,
              constraints.maxWidth,
            );
            widget.onSeek(fraction);
          },
          child: SizedBox(
            height: 8,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 2,
                  color: widget.colors.surfaceContainerHighest,
                ),
                FractionallySizedBox(
                  widthFactor: widget.buffered,
                  child: Container(
                    height: 2,
                    color: widget.colors.outlineVariant,
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: fraction,
                  child: AnimatedContainer(
                    duration: _dragging
                        ? Duration.zero
                        : const Duration(milliseconds: 90),
                    height: _dragging ? 4 : 3,
                    color: widget.colors.primary,
                  ),
                ),
                Positioned(
                  key: const ValueKey('mini-player-progress-thumb'),
                  left: thumbLeft,
                  top: (8 - thumbSize) / 2,
                  width: thumbSize,
                  height: thumbSize,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.colors.primary,
                      border: Border.all(
                        color: widget.colors.surface,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
