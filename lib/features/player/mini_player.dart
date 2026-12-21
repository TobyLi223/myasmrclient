import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../domain/source_display_name.dart';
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
  final VoidCallback? onOpenPlayer;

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
    final durationMs = c.duration?.inMilliseconds ?? 0;
    final canSeek = track != null && durationMs > 0;
    final played = canSeek
        ? c.position.inMilliseconds.clamp(0, durationMs) / durationMs
        : 0.0;
    final buffered = canSeek
        ? c.bufferedPosition.inMilliseconds.clamp(0, durationMs) / durationMs
        : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ClipRRect(
        key: const ValueKey('mini-player-surface'),
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            width: double.infinity,
            key: const ValueKey('mini-player-new'),
            padding: const EdgeInsets.fromLTRB(10, 1, 10, 0),
            decoration: BoxDecoration(
              color: colors.surfaceContainer.withValues(alpha: 0.38),
              border: Border.all(color: colors.outline.withValues(alpha: 0.34)),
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
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: track == null ? null : onOpenPlayer,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: 4,
                          ),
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
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                              Text(
                                track == null
                                    ? '播放控制会显示在这里'
                                    : '${track.rj} · ${sourceDisplayName(track.sourceKey)}',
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
                              await c.play();
                              if (!context.mounted) return;
                              onOpenPlayer?.call();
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
                  _MiniProgress(
                    played: played,
                    buffered: buffered,
                    colors: colors,
                    onSeek: (fraction) => c.seek(
                      Duration(milliseconds: (durationMs * fraction).round()),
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
    );
  }

  Widget _artwork(
    BuildContext context,
    String? url,
    String? sourceKey,
    ColorScheme colors,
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
          fit: BoxFit.cover,
          decodeWidth: size.round() * 3,
          fallbackAspectRatio: 1,
        ),
      ),
    );
  }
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
  bool _dragging = false;

  void _seekAt(Offset localPosition, double width) {
    if (width <= 0) return;
    widget.onSeek((localPosition.dx / width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        key: const ValueKey('mini-player-seek'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (details) {
          setState(() => _dragging = true);
          _seekAt(details.localPosition, constraints.maxWidth);
        },
        onPanUpdate: (details) =>
            _seekAt(details.localPosition, constraints.maxWidth),
        onPanEnd: (_) => setState(() => _dragging = false),
        onTapDown: (details) =>
            _seekAt(details.localPosition, constraints.maxWidth),
        child: SizedBox(
          height: 10,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 2,
                color: widget.colors.surfaceContainerHighest.withValues(
                  alpha: 0.45,
                ),
              ),
              FractionallySizedBox(
                widthFactor: widget.buffered,
                child: Container(
                  height: 2,
                  color: widget.colors.secondary.withValues(alpha: 0.58),
                ),
              ),
              FractionallySizedBox(
                widthFactor: widget.played,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: _dragging ? 4 : 3,
                  color: widget.colors.primary.withValues(alpha: 0.92),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
