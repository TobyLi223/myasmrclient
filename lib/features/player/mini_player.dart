import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../domain/media_kind.dart';
import '../../domain/source_display_name.dart';
import '../settings/app_settings_scope.dart';
import 'full_player_screen.dart';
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
    final compact =
        AppSettingsScope.maybeOf(context)?.settings.playerStyle == 'compact';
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

    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          width: double.infinity,
          key: ValueKey(compact ? 'mini-player-compact' : 'mini-player-new'),
          padding: EdgeInsets.fromLTRB(
            compact ? 6 : 10,
            compact ? 0 : 1,
            compact ? 6 : 10,
            0,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceContainer.withValues(alpha: 0.38),
            border: Border(
              top: BorderSide(color: colors.outline.withValues(alpha: 0.34)),
            ),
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
                      child: _artwork(context, c.artworkUrl, colors),
                    ),
                  ),
                  SizedBox(width: compact ? 5 : 8),
                  Expanded(
                    child: InkWell(
                      onTap: track == null
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => FullPlayerScreen(
                                  controller: c,
                                  onFavorite: onFavorite,
                                  isFavorite: isFavorite,
                                ),
                              ),
                            ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: compact ? 1 : 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 160),
                              child: Text(
                                track?.title ?? '当前未播放',
                                key: ValueKey(track?.trackKey ?? 'empty-title'),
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
                      width: compact ? 34 : 38,
                      height: compact ? 34 : 38,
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
                            _openFullPlayer(context, c);
                          },
                    visualDensity: VisualDensity.compact,
                    constraints: BoxConstraints.tightFor(
                      width: compact ? 34 : 38,
                      height: compact ? 34 : 38,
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
                      width: compact ? 34 : 38,
                      height: compact ? 34 : 38,
                    ),
                  ),
                ],
              ),
              if (canSeek)
                LayoutBuilder(
                  builder: (context, constraints) => GestureDetector(
                    key: const ValueKey('mini-player-seek'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      final width = constraints.maxWidth;
                      if (width <= 0) return;
                      final fraction = (details.localPosition.dx / width).clamp(
                        0.0,
                        1.0,
                      );
                      c.seek(
                        Duration(milliseconds: (durationMs * fraction).round()),
                      );
                    },
                    child: SizedBox(
                      height: compact ? 5 : 8,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 2,
                            color: colors.surfaceContainerHighest,
                          ),
                          FractionallySizedBox(
                            widthFactor: buffered,
                            child: Container(
                              height: 2,
                              color: colors.secondary,
                            ),
                          ),
                          FractionallySizedBox(
                            widthFactor: played,
                            child: Container(height: 3, color: colors.primary),
                          ),
                        ],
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
    );
  }

  void _openFullPlayer(BuildContext context, PlaybackController c) {
    final callback = onOpenPlayer;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FullPlayerScreen(
          controller: c,
          onFavorite: onFavorite,
          isFavorite: isFavorite,
        ),
      ),
    );
  }

  Widget _artwork(BuildContext context, String? url, ColorScheme colors) {
    final compact =
        AppSettingsScope.maybeOf(context)?.settings.playerStyle == 'compact';
    final size = compact ? 30.0 : 36.0;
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
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        headers: _artworkHeaders(url),
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  Map<String, String> _artworkHeaders(String url) {
    final uri = Uri.tryParse(url);
    return uri == null ? const {} : mediaRequestHeaders(uri);
  }
}
