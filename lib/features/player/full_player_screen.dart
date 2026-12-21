import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../../data/remote/api_http_client.dart';
import '../../domain/media_kind.dart';
import '../../domain/subtitle_content.dart';
import '../../domain/source_display_name.dart';
import '../../domain/text_content.dart';
import '../../widgets/cached_cover_image.dart';
import '../settings/app_settings_scope.dart';
import 'playback_controller.dart';
import 'player_layout.dart';

class FullPlayerScreen extends StatelessWidget {
  const FullPlayerScreen({
    super.key,
    required this.controller,
    this.onFavorite,
    this.isFavorite,
  });

  final PlaybackController controller;
  final Future<void> Function(String rj)? onFavorite;
  final bool Function(String rj)? isFavorite;

  @override
  Widget build(BuildContext context) {
    final settings = AppSettingsScope.maybeOf(context)?.settings;
    final rewindSeconds = settings?.rewindSkipSeconds ?? 5;
    final forwardSeconds = settings?.forwardSkipSeconds ?? 30;
    final showSubtitles = settings?.showSubtitles ?? true;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final track = controller.currentTrack;
        return Scaffold(
          appBar: AppBar(
            title: const Text('正在播放'),
            actions: [
              IconButton(
                tooltip: '收起播放器',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
              ),
            ],
          ),
          body: track == null
              ? const Center(child: Text('播放列表为空'))
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    20,
                    24,
                    32 + miniPlayerBottomInset,
                  ),
                  children: [
                    if (controller.isLoading)
                      const LinearProgressIndicator(
                        key: ValueKey('player-loading'),
                      ),
                    if (controller.errorMessage case final error?) ...[
                      _errorFeedback(context, error),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 20),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      child: Center(
                        key: ValueKey(track.trackKey),
                        child: _artwork(track.artworkUrl, track.sourceKey, 240),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      track.title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${track.rj} · ${sourceDisplayName(track.sourceKey)}',
                      textAlign: TextAlign.center,
                    ),
                    if (onFavorite != null || track.rj.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.center,
                        child: _FavoriteButton(
                          key: ValueKey(track.rj),
                          controller: controller,
                          rj: track.rj,
                          onFavorite: onFavorite,
                          isFavorite: isFavorite,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    _progress(context),
                    Row(
                      children: [
                        Text(_formatDuration(controller.position)),
                        const Spacer(),
                        Text(
                          controller.duration == null
                              ? '--:--'
                              : _formatDuration(controller.duration!),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: '上一首',
                          onPressed: controller.canPrevious
                              ? controller.previous
                              : null,
                          icon: Icon(Icons.skip_previous_rounded, size: 40),
                        ),
                        IconButton(
                          tooltip: controller.isPlaying ? '暂停' : '播放',
                          onPressed: controller.isPlaying
                              ? controller.pause
                              : controller.play,
                          icon: Icon(
                            controller.isPlaying
                                ? Icons.pause_circle
                                : Icons.play_circle,
                            size: 64,
                          ),
                        ),
                        IconButton(
                          tooltip: '下一首',
                          onPressed: controller.canNext
                              ? controller.next
                              : null,
                          icon: Icon(Icons.skip_next_rounded, size: 40),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          key: const ValueKey('player-skip-backward'),
                          onPressed: () => controller.seekBy(
                            Duration(seconds: -rewindSeconds),
                          ),
                          icon: const Icon(Icons.replay_rounded),
                          label: Text('$rewindSeconds 秒'),
                        ),
                        const SizedBox(width: 24),
                        TextButton.icon(
                          key: const ValueKey('player-skip-forward'),
                          onPressed: () => controller.seekBy(
                            Duration(seconds: forwardSeconds),
                          ),
                          icon: const Icon(Icons.forward_rounded),
                          label: Text('$forwardSeconds 秒'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.center,
                      child: OutlinedButton.icon(
                        key: const ValueKey('sleep-timer-button'),
                        onPressed: () => _showSleepTimer(context),
                        icon: const Icon(Icons.bedtime_outlined),
                        label: Text(_sleepTimerLabel(controller)),
                      ),
                    ),
                    if (showSubtitles &&
                        (track.lyrics?.trim().isNotEmpty == true ||
                            track.lyricsUrl?.trim().isNotEmpty == true)) ...[
                      const SizedBox(height: 20),
                      Text(
                        '台词 / 歌词',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (track.lyrics?.trim().isNotEmpty == true)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: SelectableText(track.lyrics!.trim()),
                          ),
                        )
                      else
                        _SubtitleAttachment(track.lyricsUrl!),
                    ],
                    const SizedBox(height: 24),
                    Text('播放列表', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    for (
                      var index = 0;
                      index < controller.queue.length;
                      index++
                    )
                      ListTile(
                        selected: index == controller.currentIndex,
                        leading: Icon(
                          index == controller.currentIndex
                              ? Icons.graphic_eq
                              : Icons.music_note,
                        ),
                        title: Text(controller.queue[index].title),
                        subtitle: Text(
                          '${controller.queue[index].rj} · '
                          '${sourceDisplayName(controller.queue[index].sourceKey)}',
                        ),
                        onTap: () => controller.jumpTo(index),
                      ),
                  ],
                ),
        );
      },
    );
  }

  String _sleepTimerLabel(PlaybackController controller) {
    final remaining = controller.sleepTimerRemaining;
    if (remaining == null) return '定时关闭';
    final minutes = remaining.inMinutes;
    final seconds = remaining.inSeconds % 60;
    return '剩余 $minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _showSleepTimer(BuildContext context) async {
    const choices = <(String, Duration)>[
      ('15 分钟', Duration(minutes: 15)),
      ('30 分钟', Duration(minutes: 30)),
      ('45 分钟', Duration(minutes: 45)),
      ('60 分钟', Duration(minutes: 60)),
      ('90 分钟', Duration(minutes: 90)),
    ];
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('定时关闭')),
            for (final (label, duration) in choices)
              ListTile(
                title: Text(label),
                onTap: () {
                  controller.setSleepTimer(duration);
                  Navigator.pop(context);
                },
              ),
            if (controller.sleepTimerRemaining != null)
              ListTile(
                leading: const Icon(Icons.timer_off_outlined),
                title: const Text('取消定时'),
                onTap: () {
                  controller.setSleepTimer(null);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _artwork(String? url, String sourceKey, double width) {
    Widget fallback({bool withKey = false}) => Container(
      key: withKey ? const ValueKey('player-artwork') : null,
      width: width,
      height: width,
      color: Colors.black12,
      alignment: Alignment.center,
      child: const Icon(Icons.headphones, size: 88),
    );
    if (url == null || url.trim().isEmpty) return fallback(withKey: true);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: width,
        child: CachedCoverImage(
          key: const ValueKey('player-artwork'),
          url: url,
          sourceKey: sourceKey,
          fit: BoxFit.cover,
          decodeWidth: width.round(),
          fallbackAspectRatio: 1,
        ),
      ),
    );
  }

  Widget _errorFeedback(BuildContext context, String error) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          Tooltip(
            message: '重试',
            child: TextButton.icon(
              onPressed: controller.retry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _progress(BuildContext context) {
    final durationMs = controller.duration?.inMilliseconds ?? 0;
    final canSeek = durationMs > 0;
    final maxValue = canSeek ? durationMs.toDouble() : 1.0;
    final position = controller.position.inMilliseconds
        .clamp(0, canSeek ? durationMs : 1)
        .toDouble();
    final buffered = controller.bufferedPosition.inMilliseconds
        .clamp(0, canSeek ? durationMs : 1)
        .toDouble();
    final colors = Theme.of(context).colorScheme;
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 5,
        activeTrackColor: colors.primary.withValues(alpha: 0.86),
        secondaryActiveTrackColor: colors.secondary.withValues(alpha: 0.58),
        inactiveTrackColor: colors.surfaceContainerHighest.withValues(
          alpha: 0.42,
        ),
        overlayColor: colors.primary.withValues(alpha: 0.16),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      child: Slider(
        value: position,
        min: 0,
        max: maxValue,
        secondaryTrackValue: canSeek ? buffered : null,
        onChanged: canSeek
            ? (value) => controller.seek(Duration(milliseconds: value.round()))
            : null,
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _FavoriteButton extends StatefulWidget {
  const _FavoriteButton({
    super.key,
    required this.controller,
    required this.rj,
    this.onFavorite,
    this.isFavorite,
  });

  final PlaybackController controller;
  final String rj;
  final Future<void> Function(String rj)? onFavorite;
  final bool Function(String rj)? isFavorite;

  @override
  State<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<_FavoriteButton> {
  late Future<bool> _favorite;

  @override
  void initState() {
    super.initState();
    _favorite = _readFavorite();
  }

  @override
  void didUpdateWidget(covariant _FavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rj != widget.rj ||
        oldWidget.isFavorite != widget.isFavorite) {
      _favorite = _readFavorite();
    }
  }

  Future<bool> _readFavorite() async =>
      widget.isFavorite?.call(widget.rj) ??
      await widget.controller.favoriteStatusFor(widget.rj);

  Future<void> _toggle() async {
    if (widget.onFavorite == null) {
      final next = await widget.controller.toggleFavorite(widget.rj);
      if (mounted) {
        setState(() {
          _favorite = Future.value(next);
        });
      }
      return;
    }
    await widget.onFavorite!(widget.rj);
    if (!mounted) return;
    setState(() {
      _favorite = Future.value(_readFavoriteFromHost());
    });
  }

  bool _readFavoriteFromHost() => widget.isFavorite?.call(widget.rj) ?? false;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _favorite,
    builder: (context, snapshot) {
      final favorite = snapshot.data ?? false;
      return IconButton.filledTonal(
        tooltip: favorite ? '取消收藏' : '收藏',
        onPressed: snapshot.connectionState == ConnectionState.waiting
            ? null
            : _toggle,
        icon: Icon(favorite ? Icons.favorite : Icons.favorite_border),
      );
    },
  );
}

class _SubtitleAttachment extends StatefulWidget {
  const _SubtitleAttachment(this.url);

  final String url;

  @override
  State<_SubtitleAttachment> createState() => _SubtitleAttachmentState();
}

class _SubtitleAttachmentState extends State<_SubtitleAttachment> {
  late Future<String> _text;

  @override
  void initState() {
    super.initState();
    _text = _load();
  }

  @override
  void didUpdateWidget(covariant _SubtitleAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _text = _load();
  }

  Future<String> _load() async {
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('字幕地址无效');
    }
    late final List<int> bytes;
    String? contentType;
    if (uri.scheme.toLowerCase() == 'file') {
      bytes = await File.fromUri(uri).readAsBytes();
    } else {
      if (!uri.hasAuthority ||
          (uri.scheme.toLowerCase() != 'http' &&
              uri.scheme.toLowerCase() != 'https')) {
        throw const FormatException('字幕地址无效');
      }
      final client = ApiTimeoutClient(http.Client());
      try {
        final response = await client.get(
          uri,
          headers: mediaRequestHeaders(uri),
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('字幕请求失败（HTTP ${response.statusCode}）');
        }
        bytes = response.bodyBytes;
        contentType = response.headers['content-type'];
      } finally {
        client.close();
      }
    }
    if (bytes.length > 8 * 1024 * 1024) {
      throw const FormatException('字幕文件超过 8 MB');
    }
    final text = decodeTextBytes(
      bytes,
      contentType: contentType,
      fileName: uri.pathSegments.isEmpty ? null : uri.pathSegments.last,
    );
    final document = isHtmlText(contentType: contentType, fileName: uri.path)
        ? sanitizeHtmlToText(text)
        : text;
    return readableSubtitleText(
      document,
      contentType: contentType,
      fileName: uri.pathSegments.isEmpty ? null : uri.pathSegments.last,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _text,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (snapshot.hasError) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Text('字幕读取失败：${snapshot.error}'),
        );
      }
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SelectableText(snapshot.data ?? ''),
        ),
      );
    },
  );
}
