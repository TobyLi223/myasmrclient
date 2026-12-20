import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/local/work_repository.dart';
import '../../data/local/local_subtitle_library.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/media_kind.dart';
import '../../domain/source_display_name.dart';
import '../../domain/source_host_policy.dart';
import '../../domain/source_work.dart';
import '../../domain/global_keyword_filter.dart';
import '../../domain/track_node.dart';
import '../../domain/track_path_preference_resolver.dart';
import '../../domain/work.dart';
import '../account/asmr_one_account_controller.dart';
import '../media/image_viewer_screen.dart';
import '../media/media_file_service.dart';
import '../media/text_document_viewer_screen.dart';
import '../media/video_player_screen.dart';
import '../player/full_player_screen.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/app_settings_scope.dart';
import '../../widgets/cached_cover_image.dart';
import '../../domain/work_card_metadata.dart';

String? playbackUrlForTrack(
  TrackNode track, {
  required String sourceKey,
  String playbackQuality = 'quality',
}) {
  if (sourceKey == 'eara' || sourceKey == 'jp-asmr') {
    final streamUrl = track.streamUrl;
    final preferred = streamUrl?.contains('#eara-chapter=') == true
        ? streamUrl
        : track.downloadUrl ?? streamUrl;
    return _earaMediaUrl(preferred) ?? _earaMediaUrl(streamUrl);
  }
  if (sourceKey == 'asmr-one' && playbackQuality == 'data-saving') {
    final lowQualityUrl = _lowQualityStreamUrl(track);
    if (lowQualityUrl != null) return lowQualityUrl;
  }
  return track.streamUrl ?? track.downloadUrl;
}

String? _earaMediaUrl(String? value) {
  if (value == null) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || isJapaneseAsmrHost(uri)) return null;
  return value;
}

String? _lowQualityStreamUrl(TrackNode track) {
  final extraJson = track.extraJson;
  if (extraJson == null) return null;
  try {
    final raw = jsonDecode(extraJson);
    if (raw is! Map<String, dynamic>) return null;
    for (final key in const [
      'streamLowQualityUrl',
      'stream_low_quality_url',
      'lowQualityStreamUrl',
      'low_quality_stream_url',
      'lowQualityUrl',
      'low_quality_url',
      'lowQualityMediaStreamUrl',
      'mediaStreamUrlLowQuality',
      'media_stream_url_low_quality',
      'streamUrlLowQuality',
      'stream_url_low_quality',
    ]) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }
  } on FormatException {
    return null;
  }
  return null;
}

List<AudioTrack> audioTracksForSource(
  SourceWork source, {
  LocalSubtitleLibrary? subtitleLibrary,
  String playbackQuality = 'quality',
}) {
  final tracks = <AudioTrack>[];
  for (final item in source.tracks) {
    if (classifyMedia(item) != MediaKind.audio) continue;
    final url = playbackUrlForTrack(
      item,
      sourceKey: source.sourceKey,
      playbackQuality: playbackQuality,
    );
    if (url == null) continue;
    final localLyrics = _localSubtitleText(subtitleLibrary, source, item);
    tracks.add(
      AudioTrack(
        rj: source.rj,
        sourceKey: source.sourceKey,
        sourceId: source.sourceId,
        trackKey: item.trackKey,
        title: item.title,
        album: source.title,
        artworkUrl: source.coverUrl,
        uri: url,
        lyrics: localLyrics ?? _lyricsFromTrack(item),
        lyricsUrl: localLyrics == null
            ? _subtitleForTrack(item, source.tracks)
            : null,
      ),
    );
  }
  return tracks;
}

String? _localSubtitleText(
  LocalSubtitleLibrary? subtitleLibrary,
  SourceWork source,
  TrackNode audio,
) {
  final path = _trackPath(audio);
  if (subtitleLibrary == null || path == null) return null;
  return subtitleLibrary.textForTrack(rj: source.rj, trackPath: path);
}

String? _subtitleForTrack(TrackNode audio, List<TrackNode> tracks) {
  final audioPath = _trackPath(audio);
  if (audioPath == null) return null;
  final audioBase = _withoutExtension(audioPath.split('/').last);
  final subtitles = tracks.where((candidate) {
    final path = _trackPath(candidate);
    return path != null &&
        const ['.lrc', '.vtt', '.srt'].any(path.endsWith) &&
        candidate.parentKey == audio.parentKey;
  }).toList();
  final exact = subtitles.where((candidate) {
    final path = _trackPath(candidate)!;
    return _withoutExtension(path.split('/').last) == audioBase;
  }).toList();
  if (exact.length == 1) {
    return exact.single.streamUrl ?? exact.single.downloadUrl;
  }

  final siblingAudios = tracks.where(
    (candidate) =>
        candidate.parentKey == audio.parentKey &&
        classifyMedia(candidate) == MediaKind.audio,
  );
  if (siblingAudios.length == 1 && subtitles.length == 1) {
    return subtitles.single.streamUrl ?? subtitles.single.downloadUrl;
  }
  return null;
}

String? _trackPath(TrackNode track) {
  final title = track.title.replaceAll('\\', '/').trim();
  if (title.isNotEmpty && title.split('/').last.contains('.')) {
    return title.toLowerCase();
  }
  final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
  final urlPath = uri?.path;
  if (urlPath != null && urlPath.isNotEmpty) return urlPath.toLowerCase();
  return title.isEmpty ? null : title.toLowerCase();
}

String _withoutExtension(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 ? path : path.substring(0, dot);
}

String? _lyricsFromTrack(TrackNode track) {
  final json = track.extraJson;
  if (json == null) return null;
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) return null;
    for (final key in const ['lyrics', 'lyric', 'lrc', 'transcript']) {
      final value = decoded[key];
      if (value is String && value.trim().isNotEmpty) return value;
      if (value is Map<String, dynamic>) {
        for (final nestedKey in const ['text', 'content', 'lrc']) {
          final nested = value[nestedKey];
          if (nested is String && nested.trim().isNotEmpty) return nested;
        }
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

class WorkDetailScreen extends StatefulWidget {
  const WorkDetailScreen({
    super.key,
    required this.work,
    required this.repository,
    required this.onChanged,
    this.playback,
    this.onOpenPlayer,
    this.mediaHeaders,
    this.account,
    this.favoriteSourceKey,
    this.subtitleLibrary,
  });

  final Work work;
  final WorkRepository repository;
  final Future<void> Function() onChanged;
  final PlaybackController? playback;
  final VoidCallback? onOpenPlayer;
  final MediaHeadersLoader? mediaHeaders;
  final AsmrOneAccountController? account;
  final String? favoriteSourceKey;
  final LocalSubtitleLibrary? subtitleLibrary;

  @override
  State<WorkDetailScreen> createState() => _WorkDetailScreenState();
}

class _WorkDetailScreenState extends State<WorkDetailScreen> {
  static int _nextExpansionSession = 0;
  late final int _expansionSession = _nextExpansionSession++;

  late bool favorite = widget.work.isFavoriteForSource(
    widget.favoriteSourceKey,
  );
  bool _showSimilarWorks = true;
  bool _similarLoading = false;
  String? _similarError;
  String? _loadedSimilarItemId;
  int _similarRequestGeneration = 0;
  List<SourceWork> _similarWorks = const [];

  @override
  void initState() {
    super.initState();
    widget.account?.addListener(_onAccountChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _showSimilarWorks =
        AppSettingsScope.maybeOf(context)?.settings.showSimilarWorks ?? true;
    _loadSimilarWorksIfNeeded();
  }

  @override
  void didUpdateWidget(covariant WorkDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account) {
      oldWidget.account?.removeListener(_onAccountChanged);
      widget.account?.addListener(_onAccountChanged);
      _loadedSimilarItemId = null;
      _similarWorks = const [];
      _similarError = null;
      _loadSimilarWorksIfNeeded();
    } else if (oldWidget.work.rj != widget.work.rj) {
      _loadedSimilarItemId = null;
      _similarWorks = const [];
      _similarError = null;
      _loadSimilarWorksIfNeeded();
    }
  }

  @override
  void dispose() {
    widget.account?.removeListener(_onAccountChanged);
    super.dispose();
  }

  void _onAccountChanged() => _loadSimilarWorksIfNeeded();

  String? _similarSourceItemId() {
    for (final source in widget.work.sourceWorks) {
      if (source.sourceKey == 'asmr-one' && source.sourceId.isNotEmpty) {
        return source.sourceId;
      }
    }
    return null;
  }

  void _loadSimilarWorksIfNeeded({bool retry = false}) {
    final account = widget.account;
    if (account == null) return;
    final token = account.token;
    final itemId = _similarSourceItemId();
    if (!_showSimilarWorks ||
        itemId == null ||
        token == null ||
        token.isEmpty ||
        _similarLoading ||
        (!retry && _loadedSimilarItemId == itemId)) {
      return;
    }

    final requestGeneration = ++_similarRequestGeneration;
    _loadedSimilarItemId = itemId;
    setState(() {
      _similarLoading = true;
      _similarError = null;
    });
    () async {
      try {
        final page = await account.repository.listSimilarWorks(token, itemId);
        if (!mounted || requestGeneration != _similarRequestGeneration) return;
        setState(() {
          _similarWorks = page.items
              .where((work) => work.rj != widget.work.rj)
              .toList(growable: false);
          _similarLoading = false;
        });
      } catch (_) {
        if (!mounted || requestGeneration != _similarRequestGeneration) return;
        setState(() {
          _similarError = '相似作品暂时无法加载';
          _similarLoading = false;
        });
      }
    }();
  }

  Future<void> _openSimilarWork(SourceWork source) async {
    final account = widget.account;
    final token = account?.token;
    if (account == null || token == null || token.isEmpty) return;
    try {
      final tracks = await account.repository.getTracks(token, source.sourceId);
      final detailed = await account.repository.getWork(
        token,
        source.sourceId,
        tracks: tracks,
      );
      await widget.repository.upsertSourceWork(detailed);
      final work = await widget.repository.getWork(detailed.rj);
      if (!mounted || work == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WorkDetailScreen(
            work: work,
            repository: widget.repository,
            onChanged: widget.onChanged,
            playback: widget.playback,
            onOpenPlayer: widget.onOpenPlayer,
            mediaHeaders: widget.mediaHeaders,
            account: account,
            favoriteSourceKey: 'asmr-one',
            subtitleLibrary: widget.subtitleLibrary,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('打开相似作品失败，请稍后重试')));
    }
  }

  Future<void> _setFavorite(Work work, bool value) async {
    if (widget.favoriteSourceKey == 'asmr-one') {
      final account = widget.account;
      if (account == null) throw StateError('ASMR.ONE 账户服务不可用');
      await account.setAsmrOneFavorite(work.rj, value);
      return;
    }
    await widget.repository.setFavorite(
      work.rj,
      value,
      sourceKey: work.favoriteSourceFor(widget.favoriteSourceKey),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playback = widget.playback;
    final page = _buildPage(context, miniPlayerInset(playback));
    if (playback == null) return page;
    return AnimatedBuilder(
      animation: playback,
      builder: (_, _) => _buildPage(context, miniPlayerInset(playback)),
    );
  }

  Widget _buildPage(BuildContext context, double playerInset) => Scaffold(
    appBar: AppBar(
      title: Text(widget.work.rj),
      actions: [
        IconButton(
          key: ValueKey('favorite-${widget.work.rj}'),
          icon: Icon(favorite ? Icons.bookmark : Icons.bookmark_border),
          tooltip: favorite ? '取消收藏' : '加入收藏',
          onPressed: () async {
            final next = !favorite;
            try {
              await _setFavorite(widget.work, next);
              if (!mounted) return;
              setState(() => favorite = next);
              await widget.onChanged();
            } catch (error) {
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('收藏同步失败：$error')));
            }
          },
        ),
      ],
    ),
    body: ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 28 + playerInset),
      children: [
        Text(
          widget.work.title,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 18),
        Text('来源与文件', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final source in widget.work.sourceWorks)
          _sourceSection(context, source),
        if (_showSimilarWorks) _similarWorksSection(context),
      ],
    ),
  );

  Widget _similarWorksSection(BuildContext context) {
    final settings = AppSettingsScope.maybeOf(context)?.settings;
    final globalFilter = GlobalKeywordFilter.parse(
      settings?.globalFilterText ?? '',
    );
    final visibleSimilarWorks = _similarWorks
        .where((work) {
          final metadata = WorkCardMetadata.fromSourceWork(work);
          return globalFilter.matches(
            title: work.title,
            rj: work.rj,
            tags: work.tags,
            voiceActors:
                metadata.valueFor(CardTagCategory.voiceActors)?.split(',') ??
                const [],
            circles:
                metadata.valueFor(CardTagCategory.circle)?.split(',') ??
                const [],
          );
        })
        .toList(growable: false);
    final itemId = _similarSourceItemId();
    final hasAccount = widget.account?.token?.isNotEmpty ?? false;
    final message = itemId == null
        ? '此作品没有 ASMR.ONE 编号，无法查询相似作品'
        : hasAccount
        ? null
        : '登录 ASMR.ONE 账户后可查看相似作品';

    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('相似作品', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (message != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(message),
              ),
            )
          else if (_similarLoading)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (_similarError != null)
            Card(
              child: ListTile(
                title: Text(_similarError!),
                trailing: TextButton(
                  onPressed: () => _loadSimilarWorksIfNeeded(retry: true),
                  child: const Text('重试'),
                ),
              ),
            )
          else if (visibleSimilarWorks.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('没有找到相似作品'),
              ),
            )
          else
            for (final similar in visibleSimilarWorks)
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  key: ValueKey('similar-work-${similar.rj}'),
                  leading: similar.coverUrl == null
                      ? const Icon(Icons.headphones_rounded)
                      : SizedBox(
                          width: 48,
                          height: 48,
                          child: CachedCoverImage(
                            url: similar.coverUrl!,
                            decodeWidth: 128,
                          ),
                        ),
                  title: Text(
                    similar.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(similar.rj),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openSimilarWork(similar),
                ),
              ),
        ],
      ),
    );
  }

  Widget _sourceSection(BuildContext context, SourceWork source) {
    final sourceDuration = source.duration ?? _audioDuration(source);
    final roots = _children(source, null);
    final colors = Theme.of(context).colorScheme;
    final coverUri = Uri.tryParse(source.coverUrl ?? '');
    final metadata = WorkCardMetadata.fromSourceWork(source);
    final releaseDate = metadata.valueFor(CardTagCategory.releaseDate);
    final circle = metadata.valueFor(CardTagCategory.circle);
    final voices = metadata.valueFor(CardTagCategory.voiceActors);
    final initialExpansionPath = _initialExpansionPath(context, source);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (coverUri != null && coverUri.hasScheme)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 76,
                      height: 76,
                      child: CachedCoverImage(
                        url: coverUri.toString(),
                        decodeWidth: 256,
                      ),
                    ),
                  )
                else
                  _coverFallback(colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sourceDisplayName(source.sourceKey),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text('来源编号：${source.sourceId}'),
                      Text('RJ：${source.rj}'),
                      if (releaseDate != null) Text('日期：$releaseDate'),
                      if (circle != null) Text('社团：$circle'),
                      if (voices != null) Text('CV：$voices'),
                      if (sourceDuration != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('总时长：${_formatDuration(sourceDuration)}'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (source.tags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final tag in source.tags)
                    Chip(
                      label: Text(tag, maxLines: 1),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                    ),
                ],
              ),
            ],
            const Divider(height: 20),
            if (roots.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('暂无文件列表'),
              )
            else
              _trackTree(context, source, null, roots, initialExpansionPath),
          ],
        ),
      ),
    );
  }

  Set<String> _initialExpansionPath(BuildContext context, SourceWork source) {
    final settings = AppSettingsScope.maybeOf(context)?.settings;
    if (settings == null ||
        (!settings.preferEffectsFolder &&
            settings.preferredAudioType == 'all')) {
      return const {};
    }
    final path = TrackPathPreferenceResolver.expansionPath(
      source.tracks,
      preferEffectsFolder: settings.preferEffectsFolder,
      preferredAudioType: settings.preferredAudioType,
    );
    if (path.isEmpty ||
        (!settings.preferEffectsFolder &&
            settings.preferredAudioType != 'all' &&
            !_hasAudioType(source, path.last, settings.preferredAudioType)) ||
        (settings.preferEffectsFolder &&
            !_hasEffectsFolder(source, path.last))) {
      return const {};
    }
    return path.toSet();
  }

  bool _hasEffectsFolder(SourceWork source, String folderKey) {
    final byKey = {for (final track in source.tracks) track.trackKey: track};
    final folder = byKey[folderKey];
    if (folder == null || _looksLikeEffects(folder.title))
      return folder != null;
    final childrenByParent = <String?, List<TrackNode>>{};
    for (final track in source.tracks) {
      (childrenByParent[track.parentKey] ??= []).add(track);
    }
    final pending = [...?childrenByParent[folderKey]];
    while (pending.isNotEmpty) {
      final track = pending.removeLast();
      final children = childrenByParent[track.trackKey];
      if (children != null && children.isNotEmpty) {
        pending.addAll(children);
      } else if (classifyMedia(track) == MediaKind.audio &&
          _looksLikeEffects(track.title)) {
        return true;
      }
    }
    return false;
  }

  bool _looksLikeEffects(String value) {
    final normalized = value.toLowerCase();
    if (const ['効果音', '効果', '效果音', '效果', '音效'].any(normalized.contains)) {
      return true;
    }
    return RegExp(
      r'(^|[\s_\-./()[\]　])(sound[\s_-]*effects?|sfx|se)(?=$|[\s_\-./()[\]　])',
    ).hasMatch(normalized);
  }

  bool _hasAudioType(SourceWork source, String folderKey, String audioType) {
    final childrenByParent = <String?, List<TrackNode>>{};
    for (final track in source.tracks) {
      (childrenByParent[track.parentKey] ??= []).add(track);
    }
    final pending = [...?childrenByParent[folderKey]];
    while (pending.isNotEmpty) {
      final track = pending.removeLast();
      final children = childrenByParent[track.trackKey];
      if (children != null && children.isNotEmpty) {
        pending.addAll(children);
        continue;
      }
      if (classifyMedia(track) != MediaKind.audio) continue;
      final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
      final mediaPath = uri?.path.isNotEmpty == true ? uri!.path : track.title;
      final dot = mediaPath.lastIndexOf('.');
      if (dot >= 0 && mediaPath.substring(dot + 1).toLowerCase() == audioType) {
        return true;
      }
      final mime = (track.mimeType ?? '').toLowerCase().split(';').first.trim();
      if (switch (audioType) {
        'mp3' => mime == 'audio/mpeg' || mime == 'audio/mp3',
        'flac' => mime == 'audio/flac' || mime == 'audio/x-flac',
        'wav' => const [
          'audio/wav',
          'audio/wave',
          'audio/x-wav',
        ].contains(mime),
        'opus' => mime == 'audio/opus',
        'm4a' => mime == 'audio/mp4' || mime == 'audio/x-m4a',
        'aac' => mime == 'audio/aac' || mime == 'audio/aacp',
        _ => false,
      }) {
        return true;
      }
    }
    return false;
  }

  Widget _coverFallback(ColorScheme colors) => SizedBox(
    width: 76,
    height: 76,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(Icons.headphones_rounded, color: colors.onSurfaceVariant),
    ),
  );

  List<TrackNode> _children(SourceWork source, String? parentKey) =>
      source.tracks.where((node) => node.parentKey == parentKey).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  List<TrackNode> _descendants(SourceWork source, TrackNode parent) => source
      .tracks
      .where((node) => node.parentKey == parent.trackKey)
      .toList(growable: false);

  ({int audio, int video, int image, int documents, int bytes}) _folderSummary(
    SourceWork source,
    TrackNode folder,
  ) {
    var audio = 0, video = 0, image = 0, documents = 0, bytes = 0;
    void visit(TrackNode node) {
      final children = _descendants(source, node);
      if (children.isNotEmpty) {
        for (final child in children) {
          visit(child);
        }
        return;
      }
      final kind = classifyMedia(node);
      if (kind == MediaKind.audio) audio++;
      if (kind == MediaKind.video) video++;
      if (kind == MediaKind.image) image++;
      if (isTextDocumentTrack(node)) documents++;
      bytes += node.fileSizeBytes ?? 0;
    }

    for (final child in _descendants(source, folder)) {
      visit(child);
    }
    return (
      audio: audio,
      video: video,
      image: image,
      documents: documents,
      bytes: bytes,
    );
  }

  Widget _trackTree(
    BuildContext context,
    SourceWork source,
    String? parentKey,
    List<TrackNode> nodes,
    Set<String> initialExpansionPath,
  ) => Column(
    children: [
      for (final node in nodes)
        _trackNode(
          context,
          source,
          node,
          _children(source, node.trackKey),
          initialExpansionPath,
        ),
    ],
  );

  Widget _trackNode(
    BuildContext context,
    SourceWork source,
    TrackNode track,
    List<TrackNode> children,
    Set<String> initialExpansionPath,
  ) {
    final kind = classifyMedia(track);
    if (children.isEmpty && kind != MediaKind.folder) {
      return _trackTile(context, source, track);
    }

    final summary = _folderSummary(source, track);
    final parts = <String>[
      if (summary.audio > 0) '${summary.audio} 音频',
      if (summary.video > 0) '${summary.video} 视频',
      if (summary.image > 0) '${summary.image} 图片',
      if (summary.documents > 0) '${summary.documents} 文档',
    ];
    if (parts.isEmpty) parts.add('${children.length} 个项目');
    if (summary.bytes > 0) parts.add(_formatFileSize(summary.bytes));

    return ExpansionTile(
      key: PageStorageKey<String>(
        initialExpansionPath.contains(track.trackKey)
            ? 'folder-${source.sourceKey}-${track.trackKey}-preference-$_expansionSession'
            : 'folder-${source.sourceKey}-${track.trackKey}',
      ),
      initiallyExpanded: initialExpansionPath.contains(track.trackKey),
      leading: _typeIcon(MediaKind.folder, Theme.of(context).colorScheme),
      tilePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      childrenPadding: const EdgeInsets.only(left: 16, right: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      collapsedShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      collapsedBackgroundColor: Theme.of(context)
          .colorScheme
          .surfaceContainerLow,
      title: Text(track.title.isEmpty ? '文件夹' : track.title),
      subtitle: Text(
        parts.join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      children: children.isEmpty
          ? const [ListTile(title: Text('空文件夹'))]
          : [
              _trackTree(
                context,
                source,
                track.trackKey,
                children,
                initialExpansionPath,
              ),
            ],
    );
  }

  Widget _trackTile(BuildContext context, SourceWork source, TrackNode track) {
    final kind = classifyMedia(track);
    final url = track.streamUrl ?? track.downloadUrl;
    final playbackQuality =
        AppSettingsScope.maybeOf(context)?.settings.playbackQuality ??
        'quality';
    final canOpen = url != null;
    VoidCallback? action;

    if (kind == MediaKind.audio && url != null && widget.playback != null) {
      action = () async {
        final playable = audioTracksForSource(
          source,
          subtitleLibrary: widget.subtitleLibrary,
          playbackQuality: playbackQuality,
        );
        final index = playable.indexWhere(
          (item) => item.trackKey == track.trackKey,
        );
        if (index >= 0) {
          await widget.playback!.playQueue(playable, initialIndex: index);
          if (mounted) _openPlayer();
        }
      };
    } else if (canOpen && kind == MediaKind.video) {
      action = () async {
        final headers = await _headersFor(source.sourceKey, Uri.parse(url));
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VideoPlayerScreen(
              track: track,
              headers: headers,
              playback: widget.playback,
            ),
          ),
        );
      };
    } else if (canOpen && kind == MediaKind.image) {
      action = () async {
        final headers = await _headersFor(source.sourceKey, Uri.parse(url));
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ImageViewerScreen(
              track: track,
              headers: headers,
              playback: widget.playback,
            ),
          ),
        );
      };
    } else if (canOpen && isTextDocumentTrack(track)) {
      action = () async {
        final headers = await _headersFor(source.sourceKey, Uri.parse(url));
        if (!context.mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TextDocumentViewerScreen(
              track: track,
              headers: headers,
              playback: widget.playback,
            ),
          ),
        );
      };
    }

    final colors = Theme.of(context).colorScheme;
    final facts = <String>[
      _mediaLabel(kind, track),
      if (track.duration != null) _formatDuration(track.duration!),
      if (track.fileSizeBytes != null) _formatFileSize(track.fileSizeBytes!),
      if (kind == MediaKind.image ||
          kind == MediaKind.video ||
          isTextDocumentTrack(track))
        '点按打开',
    ];

    return ListTile(
      key: ValueKey('track-${source.sourceKey}-${track.trackKey}'),
      dense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      leading: _typeIcon(kind, colors, track: track),
      title: Text(
        track.title.isEmpty ? track.type : track.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        facts.join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kind == MediaKind.audio && action != null)
            IconButton(
              tooltip: kind == MediaKind.audio ? '播放' : '打开',
              icon: Icon(Icons.play_arrow_rounded),
              onPressed: action,
            ),
          if (url != null)
            IconButton(
              key: ValueKey('download-${source.sourceKey}-${track.trackKey}'),
              tooltip: '下载',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => _download(context, track, source.sourceKey),
            ),
        ],
      ),
      onTap: action,
    );
  }

  Widget _typeIcon(MediaKind kind, ColorScheme colors, {TrackNode? track}) {
    final isDocument = track != null && isTextDocumentTrack(track);
    final icon = kind == MediaKind.audio
        ? Icons.graphic_eq_rounded
        : kind == MediaKind.video
        ? Icons.videocam_rounded
        : kind == MediaKind.image
        ? Icons.image_rounded
        : kind == MediaKind.folder
        ? Icons.folder_rounded
        : isDocument
        ? Icons.description_rounded
        : Icons.insert_drive_file_outlined;
    final tint = kind == MediaKind.audio
        ? colors.primary
        : kind == MediaKind.video
        ? colors.tertiary
        : kind == MediaKind.image
        ? colors.secondary
        : colors.onSurfaceVariant;
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: tint, size: 21),
    );
  }

  void _openPlayer() {
    final callback = widget.onOpenPlayer;
    if (callback != null) {
      callback();
      return;
    }
    final playback = widget.playback;
    if (playback == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FullPlayerScreen(
          controller: playback,
          isFavorite: (rj) => rj == widget.work.rj && favorite,
          onFavorite: (rj) async {
            final work = await widget.repository.getWork(rj);
            final activeSourceKey =
                widget.favoriteSourceKey ??
                widget.playback?.currentTrack?.sourceKey;
            final isFavorite =
                work?.isFavoriteForSource(activeSourceKey) ?? false;
            final next = !isFavorite;
            if (work != null && activeSourceKey == 'asmr-one') {
              await widget.account?.setAsmrOneFavorite(rj, next);
            } else if (work != null) {
              await widget.repository.setFavorite(
                rj,
                next,
                sourceKey: work.favoriteSourceFor(activeSourceKey),
              );
            }
            if (!mounted) return;
            if (rj == widget.work.rj) setState(() => favorite = next);
            await widget.onChanged();
          },
        ),
      ),
    );
  }

  Future<Map<String, String>> _headersFor(String sourceKey, Uri uri) async =>
      await widget.mediaHeaders?.call(sourceKey, uri) ?? const {};

  Future<void> _download(
    BuildContext context,
    TrackNode track,
    String sourceKey,
  ) async {
    try {
      final rawUrl = track.downloadUrl ?? track.streamUrl;
      final headers = rawUrl == null
          ? const <String, String>{}
          : await _headersFor(sourceKey, Uri.parse(rawUrl));
      final file = await downloadMediaFile(track, headers: headers);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已保存到 ${file.path}'),
          action: SnackBarAction(
            label: '复制路径',
            onPressed: () => Clipboard.setData(ClipboardData(text: file.path)),
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('下载失败：$error')));
    }
  }

  Duration? _audioDuration(SourceWork source) {
    var totalMilliseconds = 0;
    for (final track in source.tracks) {
      final duration = track.duration;
      if (classifyMedia(track) == MediaKind.audio && duration != null) {
        totalMilliseconds += duration.inMilliseconds;
      }
    }
    return totalMilliseconds == 0
        ? null
        : Duration(milliseconds: totalMilliseconds);
  }

  String _mediaLabel(MediaKind kind, TrackNode track) =>
      isTextDocumentTrack(track)
      ? '文档'
      : switch (kind) {
          MediaKind.audio => '音频',
          MediaKind.video => '视频',
          MediaKind.image => '图片',
          MediaKind.folder => '文件夹',
          MediaKind.unknown => '文件',
        };

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}
