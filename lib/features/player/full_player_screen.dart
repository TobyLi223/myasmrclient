import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../domain/player_lyrics.dart';
import '../../domain/source_display_name.dart';
import '../../domain/subtitle_content.dart';
import '../../widgets/cached_cover_image.dart';
import '../settings/app_settings_scope.dart';
import '../settings/translation_service_scope.dart';
import 'audio_playback_service.dart';
import 'playback_controller.dart';
import 'player_cover_palette.dart';
import 'player_subtitle_loader.dart';
import 'subtitle_request_cache.dart';

class FullPlayerScreen extends StatefulWidget {
  const FullPlayerScreen({
    super.key,
    required this.controller,
    this.onFavorite,
    this.isFavorite,
    this.onOpenWorkDetails,
  });

  final PlaybackController controller;
  final Future<void> Function(String rj)? onFavorite;
  final bool Function(String rj)? isFavorite;
  final VoidCallback? onOpenWorkDetails;

  @override
  State<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends State<FullPlayerScreen> {
  final SubtitleRequestCache<PlayerSubtitleDocument> _subtitleCache =
      SubtitleRequestCache<PlayerSubtitleDocument>();
  bool _immersiveLyrics = false;
  bool _showQueue = false;
  bool _lyricsBuilt = false;
  bool _queueBuilt = false;
  String? _selectedSubtitleUrl;
  String? _trackIdentity;
  String? _subtitlePrefetchIdentity;
  String? _coverIdentity;
  Color? _coverPalette;
  File? _coverFile;
  String? _coverPaletteFilePath;
  String? _coverPaletteInFlightPath;
  File? _pendingCoverPaletteFile;
  String? _pendingCoverPaletteIdentity;
  Animation<double>? _routeAnimation;
  bool _routeTransitionComplete = true;
  PlayerSubtitleDocument? _translatedSubtitle;
  bool _showTranslatedSubtitle = false;
  bool _subtitleTranslationInProgress = false;

  PlaybackController get controller => widget.controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routeAnimation = ModalRoute.of(context)?.animation;
    if (identical(routeAnimation, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatusChanged);
    _routeAnimation = routeAnimation;
    _routeTransitionComplete =
        routeAnimation == null ||
        routeAnimation.status == AnimationStatus.completed;
    routeAnimation?.addStatusListener(_onRouteAnimationStatusChanged);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatusChanged);
    _subtitleCache.clear();
    super.dispose();
  }

  void _onRouteAnimationStatusChanged(AnimationStatus status) {
    final complete = status == AnimationStatus.completed;
    if (_routeTransitionComplete == complete) return;
    setState(() => _routeTransitionComplete = complete);
    final file = _pendingCoverPaletteFile;
    final identity = _pendingCoverPaletteIdentity;
    if (complete && file != null && identity != null) {
      _pendingCoverPaletteFile = null;
      _pendingCoverPaletteIdentity = null;
      _sampleCoverPalette(file, identity);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final track = controller.currentTrack;
        if (track == null) {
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
            body: const Center(child: Text('播放列表为空')),
          );
        }

        final trackIdentity =
            '${track.sourceKey}|${track.sourceId}|${track.trackKey}';
        final coverIdentity =
            '${track.sourceKey}|${track.sourceId}|${track.artworkUrl ?? ''}';
        if (_trackIdentity != trackIdentity) {
          _trackIdentity = trackIdentity;
          _selectedSubtitleUrl = null;
          _immersiveLyrics = false;
          _showQueue = false;
          _lyricsBuilt = false;
          _queueBuilt = false;
          _subtitleCache.clear();
          _subtitlePrefetchIdentity = null;
          _translatedSubtitle = null;
          _showTranslatedSubtitle = false;
          _subtitleTranslationInProgress = false;
        }
        if (_coverIdentity != coverIdentity) {
          _coverIdentity = coverIdentity;
          _coverPalette = null;
          _coverFile = null;
          _coverPaletteFilePath = null;
          _coverPaletteInFlightPath = null;
          _pendingCoverPaletteFile = null;
          _pendingCoverPaletteIdentity = null;
        }
        _prefetchSubtitleDocument(track, trackIdentity);

        final baseColor =
            _coverPalette ?? Theme.of(context).colorScheme.primaryContainer;
        final surfaceColor = _playerSurfaceColor(baseColor);
        final theme = Theme.of(context);
        final playerTheme = theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            primary: Colors.white,
            secondary: Colors.white70,
            surface: surfaceColor,
            surfaceContainerHighest: Colors.white24,
            onSurface: Colors.white,
            onSurfaceVariant: Colors.white70,
          ),
          iconTheme: theme.iconTheme.copyWith(color: Colors.white),
          textTheme: theme.textTheme.apply(
            bodyColor: Colors.white,
            displayColor: Colors.white,
          ),
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            systemNavigationBarIconBrightness: Brightness.light,
            systemStatusBarContrastEnforced: false,
            systemNavigationBarContrastEnforced: false,
          ),
          child: Theme(
            data: playerTheme,
            child: Scaffold(
              backgroundColor: surfaceColor,
              extendBody: true,
              body: Builder(
                builder: (playerContext) =>
                    _playerBody(playerContext, track, baseColor),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showLyrics() {
    setState(() {
      _lyricsBuilt = true;
      _immersiveLyrics = true;
      _showQueue = false;
    });
  }

  void _showArtwork() => setState(() => _immersiveLyrics = false);

  void _toggleQueue() {
    setState(() {
      _queueBuilt = true;
      _showQueue = !_showQueue;
    });
  }

  void _onCoverFileLoaded(File file, String identity) {
    if (!mounted || identity != _coverIdentity) return;
    if (_coverFile?.path != file.path) {
      setState(() {
        _coverFile = file;
        _coverPalette = null;
        _coverPaletteFilePath = null;
      });
    }
    if (!_routeTransitionComplete) {
      _pendingCoverPaletteFile = file;
      _pendingCoverPaletteIdentity = identity;
      return;
    }
    _sampleCoverPalette(file, identity);
  }

  void _sampleCoverPalette(File file, String identity) {
    if (_coverPaletteFilePath == file.path ||
        _coverPaletteInFlightPath == file.path) {
      return;
    }
    _coverPaletteInFlightPath = file.path;
    unawaited(
      samplePlayerCoverPalette(file).then((color) {
        if (!mounted || identity != _coverIdentity) return;
        if (_coverPaletteInFlightPath == file.path) {
          _coverPaletteInFlightPath = null;
        }
        if (_coverFile?.path != file.path) return;
        _coverPaletteFilePath = file.path;
        if (color == null || color == _coverPalette) return;
        setState(() => _coverPalette = color);
      }),
    );
  }

  Widget _playerBody(BuildContext context, AudioTrack track, Color palette) {
    final subtitleFuture = _subtitleDocumentFor(track);
    final content = _playerContent(context, track, subtitleFuture);
    return Stack(
      key: const ValueKey('player-dynamic-backdrop'),
      fit: StackFit.expand,
      children: [
        _playerBackdrop(context, palette),
        SafeArea(
          minimum: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Column(
            children: [
              _playerHeader(context, track),
              Expanded(child: content),
              _secondaryActions(context, track, subtitleFuture),
              const SizedBox(height: 4),
              AnimatedBuilder(
                animation: controller.timelineListenable,
                builder: (context, _) => _PlayerTimeline(
                  position: controller.position,
                  duration: controller.duration,
                  bufferedPosition: controller.bufferedPosition,
                  onSeek: controller.seek,
                ),
              ),
              const SizedBox(height: 6),
              _transportRow(context, track),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ],
    );
  }

  Widget _playerContent(
    BuildContext context,
    AudioTrack track,
    Future<PlayerSubtitleDocument?>? subtitleFuture,
  ) {
    final error = controller.errorMessage;
    if (error != null) return Center(child: _errorFeedback(context, error));
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!_showQueue && !_immersiveLyrics || _lyricsBuilt)
          Offstage(
            offstage: _showQueue || _immersiveLyrics,
            child: TickerMode(
              enabled: !_showQueue && !_immersiveLyrics,
              child: _coverContent(context, track),
            ),
          ),
        if (_lyricsBuilt)
          Offstage(
            offstage: _showQueue || !_immersiveLyrics,
            child: TickerMode(
              enabled: !_showQueue && _immersiveLyrics,
              child: FutureBuilder<PlayerSubtitleDocument?>(
                key: const ValueKey('player-lyrics-state'),
                future: subtitleFuture,
                builder: (context, snapshot) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _showArtwork,
                  child: _lyricsContent(
                    context,
                    track,
                    snapshot,
                    onRetry: () => setState(() {}),
                  ),
                ),
              ),
            ),
          ),
        if (_queueBuilt)
          Offstage(
            offstage: !_showQueue,
            child: TickerMode(enabled: _showQueue, child: _queueList(context)),
          ),
      ],
    );
  }

  Widget _coverContent(BuildContext context, AudioTrack track) {
    final identity =
        '${track.sourceKey}|${track.sourceId}|${track.artworkUrl ?? ''}';
    final settings = AppSettingsScope.maybeOf(context)?.settings;
    final rewindSeconds = settings?.rewindSkipSeconds ?? 15;
    final forwardSeconds = settings?.forwardSkipSeconds ?? 15;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxSize = constraints.maxHeight < constraints.maxWidth
            ? constraints.maxHeight
            : constraints.maxWidth;
        final coverSize = (maxSize * 0.9).clamp(0.0, 480.0).toDouble();
        return Center(
          child: SizedBox.square(
            dimension: coverSize,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('player-artwork-toggle'),
                    onTap: _showLyrics,
                    child: _playerArtwork(
                      track.artworkUrl,
                      track.sourceKey,
                      coverSize,
                      controller,
                      onFileLoaded: (file) =>
                          _onCoverFileLoaded(file, identity),
                    ),
                  ),
                ),
                Positioned(
                  left: 6,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _SkipButton(
                      key: const ValueKey('player-skip-backward'),
                      forward: false,
                      seconds: rewindSeconds,
                      onPressed: () =>
                          controller.seekBy(Duration(seconds: -rewindSeconds)),
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _SkipButton(
                      key: const ValueKey('player-skip-forward'),
                      forward: true,
                      seconds: forwardSeconds,
                      onPressed: () =>
                          controller.seekBy(Duration(seconds: forwardSeconds)),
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

  Widget _playerBackdrop(BuildContext context, Color palette) {
    final file = _coverFile;
    final media = MediaQuery.of(context);
    // The backdrop is heavily blurred, so a capped decode keeps it cheap without
    // changing the sharpness of the foreground cover.
    final backdropCacheWidth = (media.size.width * media.devicePixelRatio)
        .round()
        .clamp(320, 640)
        .toInt();
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: _playerSurfaceColor(palette)),
        if (file != null && _routeTransitionComplete)
          RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 34, sigmaY: 34),
              child: Opacity(
                opacity: 0.48,
                child: Image.file(
                  file,
                  fit: BoxFit.cover,
                  cacheWidth: backdropCacheWidth,
                  filterQuality: FilterQuality.low,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeInOutCubic,
          color: Color.lerp(
            palette,
            Colors.black,
            0.58,
          )!.withValues(alpha: file == null ? 1 : 0.72),
        ),
        const ColoredBox(color: Color(0x16000000)),
      ],
    );
  }

  Widget _playerHeader(BuildContext context, AudioTrack track) => SizedBox(
    height: 56,
    child: Row(
      children: [
        IconButton(
          key: const ValueKey('player-collapse'),
          tooltip: '收起播放器',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ScrollableTrackTitle(
                  key: const ValueKey('player-track-title'),
                  title: track.title,
                  style: Theme.of(context).textTheme.titleMedium!,
                  onLongPress: null,
                ),
                const SizedBox(height: 2),
                Text(
                  '${track.rj} · ${sourceDisplayName(track.sourceKey)}',
                  key: const ValueKey('player-track-source'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (_immersiveLyrics && track.subtitleAttachments.length > 1)
          _subtitlePicker(track),
        IconButton(
          key: ValueKey(
            _immersiveLyrics ? 'player-cover-return' : 'player-lyrics-toggle',
          ),
          tooltip: _immersiveLyrics ? '返回封面' : '显示歌词或台词',
          onPressed: _immersiveLyrics ? _showArtwork : _showLyrics,
          icon: Icon(
            _immersiveLyrics ? Icons.album_outlined : Icons.lyrics_outlined,
          ),
        ),
      ],
    ),
  );

  Color _playerSurfaceColor(Color palette) =>
      Color.lerp(palette, const Color(0xFF101114), 0.62)!;

  Future<PlayerSubtitleDocument?>? _subtitleDocumentFor(AudioTrack track) {
    final attachment = _selectedAttachment(track);
    final url = attachment?.url.trim();
    if (url != null && url.isNotEmpty) {
      final key =
          '${track.sourceKey}|${track.sourceId}|${track.trackKey}|$url|'
          '${attachment?.title ?? ''}';
      return _subtitleCache.load(
        key,
        () => _loadSubtitleWithLog(
          url,
          track: track,
          fileName: attachment?.title,
        ),
      );
    }
    final lyrics = track.lyrics?.trim() ?? '';
    if (lyrics.isNotEmpty) {
      final key = '${track.sourceKey}|${track.trackKey}|inline';
      return _subtitleCache.load(
        key,
        () async => PlayerSubtitleDocument(
          text: readableSubtitleText(lyrics),
          cues: parseTimedSubtitleCues(lyrics),
        ),
      );
    }
    final lyricsUrl = track.lyricsUrl?.trim() ?? '';
    if (lyricsUrl.isEmpty) return null;
    final key =
        '${track.sourceKey}|${track.sourceId}|${track.trackKey}|$lyricsUrl';
    return _subtitleCache.load(
      key,
      () => _loadSubtitleWithLog(lyricsUrl, track: track),
    );
  }

  Future<PlayerSubtitleDocument> _loadSubtitleWithLog(
    String url, {
    required AudioTrack track,
    String? fileName,
  }) async {
    final stopwatch = Stopwatch()..start();
    _recordPlayerLog(
      '播放器字幕加载开始 source=${track.sourceKey} track=${track.trackKey}',
    );
    try {
      final document = await loadPlayerSubtitleDocument(
        url,
        sourceKey: track.sourceKey,
        fileName: fileName,
        headersForMedia: controller.loadMediaHeaders,
      );
      _recordPlayerLog(
        '播放器字幕加载完成 source=${track.sourceKey} '
        'track=${track.trackKey} cues=${document.cues.length} '
        'characters=${document.text.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return document;
    } catch (error, stackTrace) {
      _recordPlayerLog(
        '播放器字幕加载失败 source=${track.sourceKey} '
        'track=${track.trackKey} errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void _recordPlayerLog(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final logs = controller.developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(message, level: level, error: error, stackTrace: stackTrace)
          .catchError((_) {}),
    );
  }

  void _prefetchSubtitleDocument(AudioTrack track, String trackIdentity) {
    final requestIdentity = trackIdentity;
    if (_subtitlePrefetchIdentity == requestIdentity) return;
    _subtitlePrefetchIdentity = requestIdentity;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _trackIdentity != trackIdentity) return;
      final future = _subtitleDocumentFor(track);
      future?.then<void>((_) {}, onError: (_, _) {});
    });
  }

  SubtitleAttachment? _selectedAttachment(AudioTrack track) {
    for (final attachment in track.subtitleAttachments) {
      if (_selectedSubtitleUrl == null ||
          attachment.url == _selectedSubtitleUrl) {
        return attachment;
      }
    }
    return null;
  }

  Widget _subtitlePicker(AudioTrack track) => PopupMenuButton<String>(
    key: const ValueKey('player-subtitle-select'),
    tooltip: '选择字幕文件',
    initialValue: _selectedAttachment(track)?.url,
    onSelected: (url) => setState(() {
      _selectedSubtitleUrl = url;
      _translatedSubtitle = null;
      _showTranslatedSubtitle = false;
    }),
    itemBuilder: (context) => [
      for (final attachment in track.subtitleAttachments)
        PopupMenuItem(
          value: attachment.url,
          child: Text(
            attachment.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    icon: const Icon(Icons.subtitles_outlined),
  );

  Widget _subtitleTranslationControl(
    AudioTrack track,
    Future<PlayerSubtitleDocument?>? subtitleFuture,
  ) {
    if (subtitleFuture == null) {
      return _subtitleTranslationAction(track, hasJapaneseSubtitle: false);
    }
    return FutureBuilder<PlayerSubtitleDocument?>(
      future: subtitleFuture,
      builder: (context, snapshot) {
        final document = snapshot.data;
        final hasJapaneseSubtitle =
            snapshot.connectionState == ConnectionState.done &&
            document != null &&
            containsJapaneseText(document.text);
        return _subtitleTranslationAction(
          track,
          hasJapaneseSubtitle: hasJapaneseSubtitle,
        );
      },
    );
  }

  Widget _subtitleTranslationAction(
    AudioTrack track, {
    required bool hasJapaneseSubtitle,
  }) {
    final hasTranslation = _translatedSubtitle != null;
    final canTranslate =
        hasJapaneseSubtitle && TranslationServiceScope.maybeOf(context) != null;
    return IconButton(
      key: const ValueKey('player-subtitle-translate'),
      tooltip: _subtitleTranslationInProgress
          ? '正在翻译字幕'
          : !hasJapaneseSubtitle
          ? '仅支持日文字幕'
          : hasTranslation
          ? (_showTranslatedSubtitle ? '显示原文字幕' : '显示译文字幕')
          : '翻译字幕',
      style: IconButton.styleFrom(
        foregroundColor: canTranslate ? Colors.white : Colors.white38,
        disabledForegroundColor: Colors.white38,
      ),
      onPressed: _subtitleTranslationInProgress || !canTranslate
          ? null
          : hasTranslation
          ? () => setState(
              () => _showTranslatedSubtitle = !_showTranslatedSubtitle,
            )
          : () => _translateSubtitle(track),
      icon: _subtitleTranslationInProgress
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(hasTranslation ? Icons.translate : Icons.g_translate_outlined),
    );
  }

  Future<void> _translateSubtitle(AudioTrack track) async {
    final service = TranslationServiceScope.maybeOf(context);
    if (service == null || _subtitleTranslationInProgress) return;
    setState(() => _subtitleTranslationInProgress = true);
    try {
      // Reuses the same in-flight/cached subtitle future used by the lyrics
      // view; this action never reloads an audio track or its artwork.
      final document = await _subtitleDocumentFor(track);
      if (document == null ||
          (document.text.trim().isEmpty && document.cues.isEmpty)) {
        throw const FormatException('当前没有可翻译的字幕');
      }
      final PlayerSubtitleDocument translated;
      if (document.cues.isEmpty) {
        translated = PlayerSubtitleDocument(
          text: await service.translateLongText(
            document.text,
            sourceLanguage: 'ja',
          ),
          cues: const [],
        );
      } else {
        final translatedCues = await Future.wait(
          document.cues.map(
            (cue) async => SubtitleCue(
              position: cue.position,
              text: await service.translate(cue.text, sourceLanguage: 'ja'),
            ),
          ),
        );
        translated = PlayerSubtitleDocument(
          text: translatedCues.map((cue) => cue.text).join('\n'),
          cues: List.unmodifiable(translatedCues),
        );
      }
      if (!mounted) return;
      setState(() {
        _translatedSubtitle = translated;
        _showTranslatedSubtitle = true;
        _subtitleTranslationInProgress = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _subtitleTranslationInProgress = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('字幕翻译失败：$error')));
    }
  }

  Widget _lyricsContent(
    BuildContext context,
    AudioTrack track,
    AsyncSnapshot<PlayerSubtitleDocument?> snapshot, {
    required VoidCallback onRetry,
  }) {
    if (snapshot.connectionState == ConnectionState.waiting ||
        snapshot.connectionState == ConnectionState.active) {
      return const Center(
        child: CircularProgressIndicator(
          key: ValueKey('player-subtitle-loading'),
        ),
      );
    }
    if (snapshot.hasError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline),
            const SizedBox(height: 8),
            const Text('字幕读取失败'),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      );
    }
    final document = snapshot.data;
    if (document == null ||
        (document.text.trim().isEmpty && document.cues.isEmpty)) {
      return const Center(child: Text('暂无歌词或台词'));
    }
    final visibleDocument = _showTranslatedSubtitle
        ? _translatedSubtitle ?? document
        : document;
    if (visibleDocument.cues.isNotEmpty) {
      return _TimedLyrics(
        cues: visibleDocument.cues,
        positionListenable: controller.positionListenable,
        onSeek: controller.seek,
      );
    }
    return ShaderMask(
      key: const ValueKey('player-lyrics-text-edge-fade'),
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0, 0.12, 0.88, 1],
      ).createShader(bounds),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            visibleDocument.text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(height: 1.6),
          ),
        ),
      ),
    );
  }

  Widget _secondaryActions(
    BuildContext context,
    AudioTrack track,
    Future<PlayerSubtitleDocument?>? subtitleFuture,
  ) => SizedBox(
    key: const ValueKey('player-secondary-actions'),
    height: 48,
    child: Row(
      children: [
        if (track.rj.trim().isNotEmpty)
          Expanded(
            child: _FavoriteButton(
              key: ValueKey('player-favorite-${track.rj}'),
              controller: controller,
              rj: track.rj,
              onFavorite: widget.onFavorite,
              isFavorite: widget.isFavorite,
            ),
          ),
        Expanded(child: _subtitleTranslationControl(track, subtitleFuture)),
        Expanded(
          child: PopupMenuButton<PlaybackMode>(
            key: const ValueKey('player-playback-mode'),
            tooltip: _playbackModeLabel(controller.playbackMode),
            initialValue: controller.playbackMode,
            onSelected: controller.setPlaybackMode,
            itemBuilder: (context) => [
              for (final (mode, label) in const [
                (PlaybackMode.sequence, '顺序播放'),
                (PlaybackMode.repeatList, '列表循环'),
                (PlaybackMode.repeatOne, '单曲循环'),
              ])
                PopupMenuItem(
                  value: mode,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: mode == controller.playbackMode
                            ? const Icon(Icons.check_rounded, size: 18)
                            : null,
                      ),
                      Text(label),
                    ],
                  ),
                ),
            ],
            icon: const Icon(Icons.repeat_rounded, size: 22),
          ),
        ),
        Expanded(
          child: IconButton(
            key: const ValueKey('player-segment-loop'),
            tooltip: _segmentLoopTooltip(),
            onPressed: () {
              if (controller.segmentLoopEnd != null) {
                controller.clearSegmentLoop();
              } else if (controller.segmentLoopStart == null) {
                controller.markSegmentLoopStart();
              } else {
                controller.markSegmentLoopEnd();
              }
            },
            icon: Icon(
              Icons.compare_arrows_rounded,
              size: 22,
              color: controller.segmentLoopStart == null
                  ? null
                  : Colors.amberAccent,
            ),
          ),
        ),
        Expanded(
          child: IconButton(
            key: const ValueKey('sleep-timer-button'),
            tooltip: _sleepTimerLabel(controller),
            visualDensity: VisualDensity.compact,
            onPressed: () => _showSleepTimer(context),
            icon: Icon(
              Icons.bedtime_outlined,
              size: 22,
              color: controller.sleepTimerRemaining == null
                  ? null
                  : Colors.amberAccent,
            ),
          ),
        ),
      ],
    ),
  );

  String _playbackModeLabel(PlaybackMode mode) => switch (mode) {
    PlaybackMode.sequence => '顺序播放',
    PlaybackMode.repeatList => '列表循环',
    PlaybackMode.repeatOne => '单曲循环',
  };

  String _segmentLoopTooltip() {
    final start = controller.segmentLoopStart;
    final end = controller.segmentLoopEnd;
    if (start == null) return '标记 A 点';
    if (end == null) return '标记 B 点（A ${_formatDuration(start)}）';
    return '关闭 A-B 循环（A ${_formatDuration(start)} · B ${_formatDuration(end)}）';
  }

  Widget _transportRow(BuildContext context, AudioTrack track) => SizedBox(
    key: const ValueKey('player-transport'),
    height: 64,
    child: Row(
      children: [
        if (track.rj.trim().isNotEmpty)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: IconButton(
                key: const ValueKey('player-work-details'),
                tooltip: '作品详情',
                onPressed: widget.onOpenWorkDetails,
                icon: const Icon(Icons.info_outline_rounded, size: 22),
              ),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: IconButton(
              key: const ValueKey('player-previous'),
              tooltip: '上一首',
              onPressed: controller.canPrevious ? controller.previous : null,
              icon: const Icon(Icons.skip_previous_rounded, size: 30),
            ),
          ),
        ),
        SizedBox(
          key: const ValueKey('player-play-pause'),
          width: 64,
          height: 64,
          child: IconButton(
            tooltip: controller.isLoading
                ? '正在缓冲'
                : controller.isPlaying
                ? '暂停'
                : '播放',
            onPressed: controller.isLoading
                ? null
                : controller.isPlaying
                ? controller.pause
                : controller.play,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 64, height: 64),
            splashRadius: 32,
            style: IconButton.styleFrom(
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
            ),
            icon: SizedBox.square(
              key: const ValueKey('player-play-pause-icon-slot'),
              dimension: 54,
              child: Center(
                child: controller.isLoading
                    ? const SizedBox.square(
                        key: ValueKey('player-playback-loading'),
                        dimension: 30,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 120),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        child: Icon(
                          key: ValueKey<bool>(controller.isPlaying),
                          controller.isPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_fill_rounded,
                          size: 54,
                        ),
                      ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: IconButton(
              key: const ValueKey('player-next'),
              tooltip: '下一首',
              onPressed:
                  controller.canNext ||
                      (controller.playbackMode == PlaybackMode.repeatList &&
                          controller.queue.length > 1)
                  ? controller.next
                  : null,
              icon: const Icon(Icons.skip_next_rounded, size: 30),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: IconButton(
              key: const ValueKey('player-queue-toggle'),
              tooltip: _showQueue ? '隐藏播放列表' : '播放列表',
              onPressed: _toggleQueue,
              icon: Icon(
                _showQueue ? Icons.queue_music : Icons.playlist_play_rounded,
                size: 22,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _queueList(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
        child: Row(
          children: [
            Text(
              '播放列表',
              key: const ValueKey('player-queue-heading'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const Spacer(),
            Text(
              '${controller.queue.length} 首',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white70),
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView.builder(
          key: const ValueKey('player-queue-list'),
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: controller.queue.length,
          itemBuilder: (context, index) {
            final track = controller.queue[index];
            final selected = index == controller.currentIndex;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Material(
                color: selected
                    ? Colors.white.withValues(alpha: 0.13)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  key: ValueKey('player-queue-track-$index'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => controller.jumpTo(index),
                  child: SizedBox(
                    height: 68,
                    child: Row(
                      children: [
                        Container(
                          width: 3,
                          height: 36,
                          decoration: BoxDecoration(
                            color: selected ? Colors.white : Colors.transparent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Icon(
                          selected
                              ? Icons.graphic_eq_rounded
                              : Icons.music_note_rounded,
                          size: 21,
                          color: selected ? Colors.white : Colors.white70,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                selected
                                    ? '正在播放 · ${track.rj}'
                                    : '${track.rj} · ${sourceDisplayName(track.sourceKey)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                        if (selected)
                          const Padding(
                            padding: EdgeInsets.only(right: 14),
                            child: Icon(Icons.equalizer_rounded, size: 20),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );

  String _sleepTimerLabel(PlaybackController playback) {
    final remaining = playback.sleepTimerRemaining;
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
}

Widget _playerArtwork(
  String? url,
  String sourceKey,
  double width,
  PlaybackController controller, {
  required ValueChanged<File> onFileLoaded,
}) {
  if (url == null || url.trim().isEmpty) {
    return Container(
      key: const ValueKey('player-artwork'),
      width: width,
      height: width,
      color: Colors.black12,
      alignment: Alignment.center,
      child: const Icon(Icons.headphones, size: 88),
    );
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: SizedBox.square(
      dimension: width,
      child: CachedCoverImage(
        key: const ValueKey('player-artwork'),
        url: url,
        sourceKey: sourceKey,
        headersLoader: controller.loadMediaHeaders,
        onFileLoaded: onFileLoaded,
        fit: BoxFit.cover,
        decodeWidth: width.round() * 2,
        fallbackAspectRatio: 1,
      ),
    ),
  );
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    super.key,
    required this.forward,
    required this.seconds,
    required this.onPressed,
  });

  final bool forward;
  final int seconds;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 56,
    child: Stack(
      alignment: Alignment.center,
      children: [
        IconButton(
          tooltip: forward ? '快进 $seconds 秒' : '快退 $seconds 秒',
          onPressed: onPressed,
          icon: Icon(
            forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
            size: 27,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 44, height: 52),
        ),
        Positioned(
          bottom: 2,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                child: Text(
                  '$seconds',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _ScrollableTrackTitle extends StatefulWidget {
  const _ScrollableTrackTitle({
    super.key,
    required this.title,
    required this.style,
    this.onLongPress,
  });

  final String title;
  final TextStyle style;
  final VoidCallback? onLongPress;

  @override
  State<_ScrollableTrackTitle> createState() => _ScrollableTrackTitleState();
}

class _ScrollableTrackTitleState extends State<_ScrollableTrackTitle> {
  final ScrollController _scrollController = ScrollController();
  bool _showingEnd = false;

  @override
  void didUpdateWidget(covariant _ScrollableTrackTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _showingEnd = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: widget.title, style: widget.style),
        textDirection: Directionality.of(context),
        maxLines: 1,
      )..layout();
      final overflows = painter.width > constraints.maxWidth + 1;
      return GestureDetector(
        key: const ValueKey('player-track-title-tap'),
        behavior: HitTestBehavior.opaque,
        onTap: !overflows
            ? null
            : () {
                if (!_scrollController.hasClients) return;
                _showingEnd = !_showingEnd;
                _scrollController.animateTo(
                  _showingEnd ? _scrollController.position.maxScrollExtent : 0,
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeInOut,
                );
              },
        onLongPress: widget.onLongPress,
        child: ClipRect(
          child: SingleChildScrollView(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            child: Text(
              widget.title,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: widget.style,
            ),
          ),
        ),
      );
    },
  );
}

class _PlayerTimeline extends StatefulWidget {
  const _PlayerTimeline({
    required this.position,
    required this.duration,
    required this.bufferedPosition,
    required this.onSeek,
  });

  final Duration position;
  final Duration? duration;
  final Duration bufferedPosition;
  final ValueChanged<Duration> onSeek;

  @override
  State<_PlayerTimeline> createState() => _PlayerTimelineState();
}

class _PlayerTimelineState extends State<_PlayerTimeline> {
  double? _previewMilliseconds;
  bool _isScrubbing = false;

  @override
  void didUpdateWidget(covariant _PlayerTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isScrubbing && oldWidget.position != widget.position) {
      _previewMilliseconds = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final durationMilliseconds = widget.duration?.inMilliseconds ?? 0;
    final canSeek = durationMilliseconds > 0;
    final maximum = canSeek ? durationMilliseconds.toDouble() : 1.0;
    final position =
        (_previewMilliseconds ?? widget.position.inMilliseconds.toDouble())
            .clamp(0.0, maximum)
            .toDouble();
    final buffered = widget.bufferedPosition.inMilliseconds
        .clamp(0, canSeek ? durationMilliseconds : 1)
        .toDouble();
    return SizedBox(
      height: 48,
      child: Row(
        key: const ValueKey('player-timeline'),
        children: [
          SizedBox(
            width: 44,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _formatDuration(Duration(milliseconds: position.round())),
                key: const ValueKey('player-current-time'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white70,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 5,
                activeTrackColor: Colors.white,
                secondaryActiveTrackColor: Colors.white60,
                inactiveTrackColor: Colors.white38,
                overlayColor: Colors.white24,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                key: const ValueKey('player-progress'),
                value: position,
                min: 0,
                max: maximum,
                secondaryTrackValue: canSeek ? buffered : null,
                onChangeStart: canSeek
                    ? (value) => setState(() {
                        _isScrubbing = true;
                        _previewMilliseconds = value;
                      })
                    : null,
                onChanged: canSeek
                    ? (value) => setState(() => _previewMilliseconds = value)
                    : null,
                onChangeEnd: canSeek
                    ? (value) {
                        setState(() {
                          _isScrubbing = false;
                          _previewMilliseconds = null;
                        });
                        widget.onSeek(Duration(milliseconds: value.round()));
                      }
                    : null,
              ),
            ),
          ),
          SizedBox(
            width: 44,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                widget.duration == null
                    ? '--:--'
                    : _formatDuration(widget.duration!),
                key: const ValueKey('player-total-time'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white70,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '${duration.inMinutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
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
          _favorite = Future<bool>.value(next);
        });
      }
      return;
    }
    await widget.onFavorite!(widget.rj);
    if (!mounted) return;
    final next = _readFavoriteFromHost();
    setState(() {
      _favorite = Future<bool>.value(next);
    });
  }

  bool _readFavoriteFromHost() => widget.isFavorite?.call(widget.rj) ?? false;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _favorite,
    builder: (context, snapshot) {
      final favorite = snapshot.data ?? false;
      return IconButton(
        tooltip: favorite ? '取消收藏' : '收藏',
        onPressed: snapshot.connectionState == ConnectionState.waiting
            ? null
            : _toggle,
        icon: Icon(favorite ? Icons.favorite : Icons.favorite_border),
      );
    },
  );
}

class _TimedLyrics extends StatefulWidget {
  const _TimedLyrics({
    required this.cues,
    required this.positionListenable,
    required this.onSeek,
  });

  final List<SubtitleCue> cues;
  final ValueListenable<Duration> positionListenable;
  final ValueChanged<Duration> onSeek;

  @override
  State<_TimedLyrics> createState() => _TimedLyricsState();
}

class _TimedLyricsState extends State<_TimedLyrics> {
  static const double _itemExtent = 76;
  static const double _indicatorHalfHeight = 38;
  final ScrollController _scrollController = ScrollController();
  late final ValueNotifier<Duration> _indicatorPosition;
  Timer? _resumeAutoFollowTimer;
  bool _userDragging = false;
  late List<int> _cueIndicesByPosition;
  late int _lastActiveIndex;

  int get _activeIndex {
    final cues = widget.cues;
    final position = widget.positionListenable.value;
    var low = 0;
    var high = _cueIndicesByPosition.length;
    while (low < high) {
      final middle = low + ((high - low) >> 1);
      if (cues[_cueIndicesByPosition[middle]].position <= position) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low == 0 ? -1 : _cueIndicesByPosition[low - 1];
  }

  @override
  void initState() {
    super.initState();
    _sortCueIndices();
    _indicatorPosition = ValueNotifier(widget.positionListenable.value);
    _lastActiveIndex = _activeIndex;
    widget.positionListenable.addListener(_onPositionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
  }

  @override
  void didUpdateWidget(covariant _TimedLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionListenable != widget.positionListenable) {
      oldWidget.positionListenable.removeListener(_onPositionChanged);
      widget.positionListenable.addListener(_onPositionChanged);
    }
    if (oldWidget.cues != widget.cues) {
      _sortCueIndices();
      _lastActiveIndex = _activeIndex;
      if (!_isManualScrollPosition) {
        _indicatorPosition.value = widget.positionListenable.value;
      } else {
        _updateIndicatorForScrollOffset();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  bool get _isManualScrollPosition =>
      _userDragging || _resumeAutoFollowTimer != null;

  void _sortCueIndices() {
    _cueIndicesByPosition =
        List<int>.generate(widget.cues.length, (index) => index)
          ..sort((first, second) {
            final byPosition = widget.cues[first].position.compareTo(
              widget.cues[second].position,
            );
            return byPosition != 0 ? byPosition : first.compareTo(second);
          });
  }

  void _onPositionChanged() {
    if (!_isManualScrollPosition) {
      _indicatorPosition.value = widget.positionListenable.value;
    }
    final activeIndex = _activeIndex;
    if (activeIndex == _lastActiveIndex) return;
    _lastActiveIndex = activeIndex;
    if (mounted) setState(() {});
    if (!_userDragging && _resumeAutoFollowTimer == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
      _resumeAutoFollowTimer?.cancel();
      _resumeAutoFollowTimer = null;
      _updateIndicatorForScrollOffset();
    } else if (notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      if (_isManualScrollPosition) _updateIndicatorForScrollOffset();
    } else if (notification is ScrollEndNotification && _userDragging) {
      _userDragging = false;
      _resumeAutoFollowTimer?.cancel();
      _resumeAutoFollowTimer = Timer(const Duration(seconds: 3), () {
        _resumeAutoFollowTimer = null;
        _indicatorPosition.value = widget.positionListenable.value;
        _scrollToActive();
      });
    }
    return false;
  }

  void _updateIndicatorForScrollOffset() {
    if (!_scrollController.hasClients || widget.cues.isEmpty) return;
    final position = _scrollController.position;
    final verticalPadding =
        (position.viewportDimension / 2 - _indicatorHalfHeight).clamp(
          0.0,
          double.infinity,
        );
    final centeredIndex =
        ((position.pixels +
                    position.viewportDimension / 2 -
                    verticalPadding -
                    _indicatorHalfHeight) /
                _itemExtent)
            .round()
            .clamp(0, widget.cues.length - 1);
    final cuePosition = widget.cues[centeredIndex].position;
    if (_indicatorPosition.value != cuePosition) {
      _indicatorPosition.value = cuePosition;
    }
  }

  void _scrollToActive() {
    if (!mounted ||
        !_scrollController.hasClients ||
        _userDragging ||
        _resumeAutoFollowTimer != null ||
        _activeIndex < 0 ||
        widget.cues.isEmpty) {
      return;
    }
    final targetOffset = (_activeIndex * _itemExtent).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if ((_scrollController.position.pixels - targetOffset).abs() > 1) {
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  void dispose() {
    widget.positionListenable.removeListener(_onPositionChanged);
    _resumeAutoFollowTimer?.cancel();
    _indicatorPosition.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final activeIndex = _activeIndex;
      final verticalPadding = (constraints.maxHeight / 2 - 38)
          .clamp(0.0, double.infinity)
          .toDouble();
      return Stack(
        fit: StackFit.expand,
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: ShaderMask(
              key: const ValueKey('player-lyrics-edge-fade'),
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [0, 0.12, 0.88, 1],
              ).createShader(bounds),
              child: ListView.builder(
                key: const ValueKey('player-timed-lyrics'),
                controller: _scrollController,
                itemExtent: _itemExtent,
                padding: EdgeInsets.symmetric(vertical: verticalPadding),
                itemCount: widget.cues.length,
                itemBuilder: (context, index) {
                  final active = index == activeIndex;
                  final cue = widget.cues[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        const SizedBox(width: 48),
                        Expanded(
                          child: Center(
                            child: InkWell(
                              key: ValueKey('player-lyric-line-$index'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => widget.onSeek(cue.position),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium!
                                      .copyWith(
                                        fontSize: active ? 23 : 20,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                        height: 1.35,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                            .withValues(
                                              alpha: active ? 1 : 0.56,
                                            ),
                                      ),
                                  child: Text(
                                    cue.text,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 44),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          if (activeIndex >= 0) ...[
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 48,
              child: IgnorePointer(
                child: Center(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: _indicatorPosition,
                    builder: (context, position, _) => Text(
                      _formatDuration(position),
                      key: const ValueKey('player-lyric-time-indicator'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Colors.white70,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 44,
              child: IgnorePointer(
                child: Center(
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    key: ValueKey('player-lyric-active-indicator'),
                    size: 30,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
}
