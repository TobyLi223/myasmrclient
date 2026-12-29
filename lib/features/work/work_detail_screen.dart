import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/developer_log.dart';
import '../../app/route_names.dart';
import '../../app/detail_navigation_gate.dart';
import '../../data/local/work_repository.dart';
import '../../data/translation_service.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/japanese_asmr_entry.dart';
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
import '../media/media_download_service.dart';
import '../media/text_document_viewer_screen.dart';
import '../media/video_player_screen.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../saved/saved_work_collections_dialog.dart';
import '../settings/app_settings_scope.dart';
import '../settings/translation_service_scope.dart';
import '../../widgets/cached_cover_image.dart';
import '../../domain/work_card_metadata.dart';
import 'japanese_asmr_browser.dart';
import 'track_tree_model.dart';

String? playbackUrlForTrack(
  TrackNode track, {
  required String sourceKey,
  String playbackQuality = 'quality',
}) {
  if (sourceKey == 'eara') {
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

Map<String, dynamic> _sourceMetadata(SourceWork source) {
  final json = source.metadataJson;
  if (json == null || json.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(json);
    return decoded is Map<String, dynamic> ? decoded : const {};
  } on FormatException {
    return const {};
  }
}

String? _metadataText(Map<String, dynamic> metadata, String key) {
  final value = metadata[key];
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

List<String> _metadataStrings(Map<String, dynamic> metadata, String key) {
  final value = metadata[key];
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

class _DownloadableTrack {
  const _DownloadableTrack({
    required this.source,
    required this.track,
    required this.relativePath,
  });

  final SourceWork source;
  final TrackNode track;
  final String relativePath;

  String get taskKey =>
      '${source.sourceKey}|${source.sourceId}|${track.trackKey}';

  bool get usesHlsCache {
    final uri = Uri.tryParse(track.downloadUrl ?? track.streamUrl ?? '');
    return uri != null &&
        (uri.path.toLowerCase().endsWith('.m3u8') ||
            uri.fragment.toLowerCase().endsWith('.m3u8') ||
            uri.fragment.startsWith('eara-chapter='));
  }
}

class _DownloadSelectionDialog extends StatefulWidget {
  const _DownloadSelectionDialog({
    required this.entries,
    required this.sourceName,
  });

  final List<_DownloadableTrack> entries;
  final String Function(String sourceKey) sourceName;

  @override
  State<_DownloadSelectionDialog> createState() =>
      _DownloadSelectionDialogState();
}

class _DownloadSelectionDialogState extends State<_DownloadSelectionDialog> {
  late final Set<String> _selected = {
    for (final entry in widget.entries) entry.taskKey,
  };

  @override
  Widget build(BuildContext context) {
    final allSelected = _selected.length == widget.entries.length;
    return AlertDialog(
      title: const Text('选择要下载的文件'),
      content: SizedBox(
        width: 560,
        height: MediaQuery.sizeOf(context).height * 0.62,
        child: Column(
          children: [
            Row(
              children: [
                Text('已选 ${_selected.length} / ${widget.entries.length}'),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    if (allSelected) {
                      _selected.clear();
                    } else {
                      _selected
                        ..clear()
                        ..addAll(widget.entries.map((entry) => entry.taskKey));
                    }
                  }),
                  child: Text(allSelected ? '全不选' : '全选'),
                ),
              ],
            ),
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('作品详情数据会一并保留；不包含推荐作品。HLS 音轨会缓存到应用内，暂不支持导出为独立媒体文件。'),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.entries.length,
                itemBuilder: (context, index) {
                  final entry = widget.entries[index];
                  final fileName = entry.relativePath.split('/').last;
                  final relativeDirectory = entry.relativePath
                      .split('/')
                      .skip(2)
                      .take(
                        entry.relativePath.split('/').length > 3
                            ? entry.relativePath.split('/').length - 3
                            : 0,
                      )
                      .join('/');
                  final sourceLabel = widget.sourceName(entry.source.sourceKey);
                  return CheckboxListTile(
                    key: ValueKey('download-select-${entry.taskKey}'),
                    dense: true,
                    value: _selected.contains(entry.taskKey),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${entry.usesHlsCache ? 'HLS 缓存 · ' : ''}'
                      '$sourceLabel · ${entry.source.rj}'
                      '${relativeDirectory.isEmpty ? '' : ' · $relativeDirectory'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onChanged: (selected) => setState(() {
                      if (selected == true) {
                        _selected.add(entry.taskKey);
                      } else {
                        _selected.remove(entry.taskKey);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, Set<String>.of(_selected)),
          icon: const Icon(Icons.download_outlined),
          label: Text('加入队列（${_selected.length}）'),
        ),
      ],
    );
  }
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
  String playbackQuality = 'quality',
  String? workTitle,
}) {
  final tracks = <AudioTrack>[];
  final orderedTracks = [...source.tracks]
    ..sort((a, b) {
      final byOrder = a.sortOrder.compareTo(b.sortOrder);
      return byOrder == 0 ? a.trackKey.compareTo(b.trackKey) : byOrder;
    });
  for (final item in orderedTracks) {
    if (classifyMedia(item) != MediaKind.audio) continue;
    final url = playbackUrlForTrack(
      item,
      sourceKey: source.sourceKey,
      playbackQuality: playbackQuality,
    );
    if (url == null) continue;
    final subtitleAttachments = _subtitleAttachmentsForTrack(
      item,
      source.tracks,
    );
    tracks.add(
      AudioTrack(
        rj: source.rj,
        sourceKey: source.sourceKey,
        sourceId: source.sourceId,
        trackKey: item.trackKey,
        title: item.title,
        album: source.title,
        workTitle: workTitle ?? source.title,
        artworkUrl: source.coverUrl,
        uri: url,
        lyrics: _lyricsFromTrack(item),
        lyricsUrl: subtitleAttachments.isEmpty
            ? null
            : subtitleAttachments.first.url,
        subtitleAttachments: subtitleAttachments,
      ),
    );
  }
  return tracks;
}

List<SubtitleAttachment> _subtitleAttachmentsForTrack(
  TrackNode audio,
  List<TrackNode> tracks,
) {
  final audioBase = _audioBaseName(_trackPath(audio));
  final siblings = tracks.where(
    (candidate) => candidate.parentKey == audio.parentKey,
  );
  final subtitles = siblings.where(_isSubtitleTrack).toList();
  var matches = audioBase == null
      ? const <TrackNode>[]
      : subtitles
            .where(
              (candidate) =>
                  _subtitleBaseName(_trackPath(candidate)) == audioBase,
            )
            .toList();
  if (matches.isEmpty) {
    final siblingAudios = siblings.where(
      (candidate) => classifyMedia(candidate) == MediaKind.audio,
    );
    final unambiguous = subtitles.where(_hasSubtitleFormatHint).toList();
    if (siblingAudios.length == 1 && unambiguous.length == 1) {
      matches = unambiguous;
    }
  }

  final result = <SubtitleAttachment>[];
  for (final candidate in matches) {
    final url = candidate.streamUrl ?? candidate.downloadUrl;
    if (url == null || url.trim().isEmpty) continue;
    result.add(SubtitleAttachment(title: candidate.title, url: url));
  }
  result.sort((first, second) {
    final firstPriority = _subtitlePriority(first.title);
    final secondPriority = _subtitlePriority(second.title);
    final byPriority = firstPriority.compareTo(secondPriority);
    if (byPriority != 0) return byPriority;
    return first.title.toLowerCase().compareTo(second.title.toLowerCase());
  });
  return List.unmodifiable(result);
}

bool _isSubtitleTrack(TrackNode track) {
  final path = _trackPath(track) ?? '';
  if (_subtitleExtension(path) != null) return true;
  final mime = (track.mimeType ?? track.type)
      .split(';')
      .first
      .trim()
      .toLowerCase();
  return mime == 'text/plain' ||
      const {
        'text/vtt',
        'application/x-subrip',
        'application/srt',
        'text/srt',
        'text/x-lrc',
        'application/x-lrc',
        'text/x-ass',
        'text/x-ssa',
        'application/ttml+xml',
      }.contains(mime);
}

bool _hasSubtitleFormatHint(TrackNode track) {
  if (_subtitleExtension(_trackPath(track) ?? '') != null) return true;
  final mime = (track.mimeType ?? track.type)
      .split(';')
      .first
      .trim()
      .toLowerCase();
  return mime != 'text/plain' && _isSubtitleTrack(track);
}

String? _subtitleExtension(String path) {
  final lower = path.toLowerCase();
  for (final extension in const [
    '.lrc',
    '.vtt',
    '.srt',
    '.ass',
    '.ssa',
    '.sbv',
    '.sub',
    '.txt',
  ]) {
    if (lower.endsWith(extension)) return extension;
  }
  return null;
}

String? _audioBaseName(String? path) {
  if (path == null || path.isEmpty) return null;
  final base = _withoutExtension(path);
  return base.isEmpty ? null : base;
}

String? _subtitleBaseName(String? path) {
  if (path == null || path.isEmpty) return null;
  var base = path;
  final extension = _subtitleExtension(base);
  if (extension != null) {
    base = base.substring(0, base.length - extension.length);
  }
  base = base.replaceFirst(
    RegExp(r'\.(?:ja|jp|jpn|en|eng|zh|zh-cn|zh-tw|chs|cht|ko|kor)$'),
    '',
  );
  final audioExtension = _lastExtension(base);
  if (audioExtension != null && _audioExtensions.contains(audioExtension)) {
    base = base.substring(0, base.length - audioExtension.length);
  }
  return base.isEmpty ? null : base;
}

const _audioExtensions = {
  '.mp3',
  '.m4a',
  '.aac',
  '.flac',
  '.wav',
  '.opus',
  '.ogg',
  '.wma',
};

int _subtitlePriority(String title) {
  final extension = _subtitleExtension(title.toLowerCase());
  return switch (extension) {
    '.lrc' => 0,
    '.vtt' => 1,
    '.srt' => 2,
    '.ass' || '.ssa' => 3,
    '.sbv' || '.sub' => 4,
    '.txt' => 5,
    _ => 6,
  };
}

String? _lastExtension(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 ? null : path.substring(dot).toLowerCase();
}

String? _trackPath(TrackNode track) {
  final title = track.title.replaceAll('\\', '/').trim();
  if (title.isNotEmpty) {
    return _decodeFilename(title.split('/').last);
  }
  final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
  if (uri == null || uri.pathSegments.isEmpty) return null;
  return uri.pathSegments.last.toLowerCase();
}

String _decodeFilename(String value) {
  try {
    return Uri.decodeComponent(value).toLowerCase();
  } on FormatException {
    return value.toLowerCase();
  } on ArgumentError {
    return value.toLowerCase();
  }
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
    this.initialSourceKey,
    this.onLoadSourceTracks,
    this.onLoadSimilarWorks,
    this.onFindAsmrOneWorkByRj,
    this.mediaHeaders,
    this.account,
    this.favoriteSourceKey,
    this.developerLogs,
    this.translationService,
  });

  final Work work;
  final WorkRepository repository;
  final Future<void> Function() onChanged;
  final PlaybackController? playback;
  final String? initialSourceKey;
  final Future<SourceWork> Function(SourceWork source)? onLoadSourceTracks;
  final Future<List<SourceWork>> Function(Work work)? onLoadSimilarWorks;
  final Future<SourceWork?> Function(String rj)? onFindAsmrOneWorkByRj;
  final MediaHeadersLoader? mediaHeaders;
  final AsmrOneAccountController? account;
  final String? favoriteSourceKey;
  final DeveloperLogService? developerLogs;
  final TranslationService? translationService;

  @override
  State<WorkDetailScreen> createState() => _WorkDetailScreenState();
}

class _WorkDetailScreenState extends State<WorkDetailScreen> {
  static int _nextExpansionSession = 0;
  late final int _expansionSession = _nextExpansionSession++;

  late bool favorite = widget.work.isFavoriteForSource(
    widget.favoriteSourceKey,
  );
  late Work _work = widget.work;
  bool _showSimilarWorks = true;
  bool _loadingInitialTracks = false;
  bool _resolvingAsmrOneSource = false;
  String? _initialTracksError;
  bool _similarLoading = false;
  String? _similarError;
  String? _loadedSimilarItemId;
  int _similarRequestGeneration = 0;
  List<SourceWork> _similarWorks = const [];
  final Map<String, TrackTreeModel> _trackModels = {};
  final Set<String> _crossSourceLookupsInFlight = {};
  final Map<String, String> _pageTranslations = {};
  bool _translatingPage = false;
  bool _showOriginalTitle = false;

  void _recordFailure(String operation, Object error) {
    final logs = widget.developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(
            '$operation 失败 errorType=${error.runtimeType} rj=${widget.work.rj}',
            level: DeveloperLogLevel.warning,
          )
          .catchError((_) {}),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.account?.addListener(_onAccountChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadInitialSourceTracks());
    });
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
      _invalidateSimilarRequest();
      _loadSimilarWorksIfNeeded();
    } else if (oldWidget.onLoadSimilarWorks != widget.onLoadSimilarWorks) {
      _invalidateSimilarRequest();
      _loadSimilarWorksIfNeeded();
    } else if (oldWidget.work.rj != widget.work.rj) {
      _work = widget.work;
      _trackModels.clear();
      _pageTranslations.clear();
      _showOriginalTitle = false;
      _invalidateSimilarRequest();
      _loadSimilarWorksIfNeeded();
    }
  }

  @override
  void dispose() {
    widget.account?.removeListener(_onAccountChanged);
    super.dispose();
  }

  void _onAccountChanged() {
    _invalidateSimilarRequest();
    _loadSimilarWorksIfNeeded();
  }

  void _invalidateSimilarRequest() {
    _similarRequestGeneration++;
    _similarLoading = false;
    _loadedSimilarItemId = null;
    _similarWorks = const [];
    _similarError = null;
  }

  TranslationService? _translationServiceFor(BuildContext context) =>
      widget.translationService ?? TranslationServiceScope.maybeOf(context);

  bool _isJapaneseWorkTitle(String title, {SourceWork? work}) {
    if (containsJapaneseText(title)) return true;
    if (work == null) return false;
    return WorkCardMetadata.fromSourceWork(work).currentLanguageLabel == '日语';
  }

  String _displayTranslated(String text) => _pageTranslations[text] ?? text;

  String _displayWorkTitle(String title) =>
      _showOriginalTitle ? title : _displayTranslated(title);

  Future<String> _translatedTrackTitle(
    TranslationService service,
    String title,
  ) async {
    final normalized = title.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    final parent = slash < 0 ? '' : normalized.substring(0, slash + 1);
    final name = slash < 0 ? normalized : normalized.substring(slash + 1);
    return '$parent${await service.translateFileName(name, sourceLanguage: 'ja')}';
  }

  Future<void> _translateVisiblePage() async {
    final service = _translationServiceFor(context);
    if (service == null || _translatingPage) return;
    final requests = <String, Future<String>>{};
    if (_isJapaneseWorkTitle(_work.title, work: _heroSource())) {
      requests[_work.title] = service.translate(
        _work.title,
        sourceLanguage: 'ja',
      );
    }
    for (final source in _work.sourceWorks) {
      for (final track in source.tracks) {
        if (containsJapaneseText(track.title)) {
          requests[track.title] = _translatedTrackTitle(service, track.title);
        }
      }
    }
    for (final similar in _similarWorks) {
      if (_isJapaneseWorkTitle(similar.title, work: similar)) {
        requests[similar.title] = service.translate(
          similar.title,
          sourceLanguage: 'ja',
        );
      }
    }
    if (requests.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前页面没有可翻译的日文内容')));
      return;
    }

    setState(() {
      _translatingPage = true;
      _showOriginalTitle = false;
    });
    final translated = <String, String>{};
    var failures = 0;
    for (final entry in requests.entries) {
      try {
        translated[entry.key] = await entry.value;
      } catch (_) {
        failures++;
      }
    }
    if (!mounted) return;
    setState(() {
      _pageTranslations.addAll(translated);
      _translatingPage = false;
    });
    if (failures > 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$failures 项内容翻译失败，可检查翻译服务设置后重试')));
    }
  }

  void _undoPageTranslation() {
    setState(() {
      _pageTranslations.clear();
      _showOriginalTitle = false;
    });
  }

  void _togglePageTranslation() {
    if (_pageTranslations.isNotEmpty) {
      _undoPageTranslation();
    } else {
      unawaited(_translateVisiblePage());
    }
  }

  void _toggleOriginalTitle() {
    if (!_pageTranslations.containsKey(_work.title)) return;
    setState(() => _showOriginalTitle = !_showOriginalTitle);
  }

  String? _similarSourceItemId() {
    for (final source in _work.sourceWorks) {
      if (source.sourceKey == 'asmr-one' && source.sourceId.isNotEmpty) {
        return source.sourceId;
      }
    }
    return null;
  }

  Future<void> _loadInitialSourceTracks() async {
    final sourceKey = widget.initialSourceKey;
    final loadTracks = widget.onLoadSourceTracks;
    if (sourceKey == japaneseAsmrSourceKey) {
      await _restoreCachedWorkState();
      return;
    }
    if (sourceKey == null || loadTracks == null || _loadingInitialTracks) {
      return;
    }
    SourceWork? source;
    for (final candidate in _work.sourceWorks) {
      if (candidate.sourceKey == sourceKey) {
        source = candidate;
        break;
      }
    }
    if (source == null) return;

    if (source.tracks.isNotEmpty) {
      unawaited(_restoreCachedWorkState());
      return;
    }

    setState(() {
      _loadingInitialTracks = true;
      _initialTracksError = null;
    });
    unawaited(_restoreCachedWorkState());
    try {
      final detailed = await loadTracks(source);
      if (!mounted) return;
      setState(() {
        _work = _workWithSource(detailed);
        _trackModels.remove(_sourceCacheKey(detailed));
        _loadingInitialTracks = false;
      });
    } catch (error) {
      _recordFailure('作品详情文件列表加载', error);
      if (!mounted) return;
      setState(() {
        _initialTracksError = '文件列表加载失败';
        _loadingInitialTracks = false;
      });
    }
  }

  Future<void> _restoreCachedWorkState() async {
    final rj = _work.rj;
    final repository = widget.repository;
    try {
      final cached = await repository.getWorkSummary(rj);
      if (!mounted || _work.rj != rj) return;
      if (cached != null) {
        setState(() {
          _work = _workWithCachedState(cached);
          favorite = _work.isFavoriteForSource(widget.favoriteSourceKey);
        });
      }

      await _resolveAsmrOneSource(rj);
      if (!mounted || _work.rj != rj) return;

      // Restore file lists for other sources without delaying the first frame
      // or competing with the initial source's remote result.
      final cachedTracks = <String, List<TrackNode>>{};
      for (final source in _work.sourceWorks) {
        if (source.tracks.isNotEmpty ||
            (source.sourceKey == widget.initialSourceKey &&
                source.sourceKey != japaneseAsmrSourceKey)) {
          continue;
        }
        final tracks = await repository.getSourceTracks(
          source.sourceKey,
          source.sourceId,
        );
        if (!mounted || _work.rj != rj) return;
        if (tracks.isNotEmpty) cachedTracks[_sourceCacheKey(source)] = tracks;
      }
      if (cachedTracks.isEmpty) return;
      setState(() {
        for (final source in _work.sourceWorks) {
          final key = _sourceCacheKey(source);
          final tracks = cachedTracks[key];
          if (tracks == null || source.tracks.isNotEmpty) continue;
          _work = _workWithSource(source.copyWith(tracks: tracks));
          _trackModels.remove(key);
        }
      });
    } catch (error) {
      _recordFailure('作品本地状态恢复', error);
    }
  }

  Future<void> _resolveAsmrOneSource(String rj) async {
    final currentSourceKey = widget.initialSourceKey;
    final resolver = widget.onFindAsmrOneWorkByRj;
    if (currentSourceKey == null ||
        currentSourceKey == 'asmr-one' ||
        resolver == null ||
        _work.sourceWorks.any(
          (source) =>
              source.sourceKey == 'asmr-one' &&
              source.rj == rj &&
              source.tracks.isNotEmpty,
        ) ||
        !_crossSourceLookupsInFlight.add(rj)) {
      return;
    }

    if (mounted) setState(() => _resolvingAsmrOneSource = true);
    try {
      final linked = await resolver(rj);
      if (!mounted || _work.rj != rj || linked == null) return;
      if (linked.sourceKey != 'asmr-one' || linked.rj != rj) {
        _recordFailure(
          'ASMR.ONE 跨来源匹配结果校验',
          const FormatException(
            'Source or RJ does not match the requested work',
          ),
        );
        return;
      }
      setState(() => _work = _workWithSource(linked));
    } on Object catch (error) {
      _recordFailure('ASMR.ONE 跨来源搜索', error);
    } finally {
      _crossSourceLookupsInFlight.remove(rj);
      if (mounted && _work.rj == rj) {
        setState(() => _resolvingAsmrOneSource = false);
      }
    }
  }

  Work _workWithCachedState(Work cached) {
    final current = _work;
    final currentSourceIds = {
      for (final source in current.sourceWorks)
        '${source.sourceKey}\u0000${source.sourceId}',
    };
    return Work(
      rj: current.rj,
      title: current.title,
      sourceWorks: [
        ...current.sourceWorks,
        for (final source in cached.sourceWorks)
          if (!currentSourceIds.contains(
            '${source.sourceKey}\u0000${source.sourceId}',
          ))
            source,
      ],
      isFavorite: cached.isFavorite,
      isCloudFavorite: cached.isCloudFavorite,
      localFavoriteSources: cached.localFavoriteSources,
      notes: cached.notes,
      personalRating: cached.personalRating,
      personalReview: cached.personalReview,
      favoritedAt: cached.favoritedAt,
      savedUpdatedAt: cached.savedUpdatedAt,
      listeningState: cached.listeningState,
    );
  }

  Work _workWithSource(SourceWork replacement) => Work(
    rj: _work.rj,
    title: _work.title,
    sourceWorks: [
      for (final source in _work.sourceWorks)
        if (source.sourceKey == replacement.sourceKey &&
            source.sourceId == replacement.sourceId)
          replacement
        else
          source,
      if (!_work.sourceWorks.any(
        (source) =>
            source.sourceKey == replacement.sourceKey &&
            source.sourceId == replacement.sourceId,
      ))
        replacement,
    ],
    isFavorite: _work.isFavorite,
    isCloudFavorite: _work.isCloudFavorite,
    localFavoriteSources: _work.localFavoriteSources,
    notes: _work.notes,
    personalRating: _work.personalRating,
    personalReview: _work.personalReview,
    favoritedAt: _work.favoritedAt,
    savedUpdatedAt: _work.savedUpdatedAt,
    listeningState: _work.listeningState,
  );

  String _sourceCacheKey(SourceWork source) =>
      '${source.sourceKey}|${source.sourceId}';

  TrackTreeModel _trackModel(SourceWork source) => _trackModels.putIfAbsent(
    _sourceCacheKey(source),
    () => TrackTreeModel.fromSourceWork(source),
  );

  void _loadSimilarWorksIfNeeded({bool retry = false}) {
    final loadSimilarWorks = widget.onLoadSimilarWorks;
    final account = widget.account;
    final token = account?.token;
    final itemId = loadSimilarWorks == null
        ? _similarSourceItemId()
        : _work.rj.trim();
    final requestKey = loadSimilarWorks == null ? itemId : 'work:$itemId';
    if (!_showSimilarWorks ||
        itemId == null ||
        (loadSimilarWorks == null &&
            (account == null || token == null || token.isEmpty)) ||
        _similarLoading ||
        (!retry && _loadedSimilarItemId == requestKey)) {
      return;
    }

    final requestGeneration = ++_similarRequestGeneration;
    _loadedSimilarItemId = requestKey;
    setState(() {
      _similarLoading = true;
      _similarError = null;
    });
    () async {
      try {
        final similarWorks = loadSimilarWorks == null
            ? (await account!.repository.listSimilarWorks(token!, itemId)).items
            : await loadSimilarWorks(_work);
        if (!mounted || requestGeneration != _similarRequestGeneration) return;
        setState(() {
          _similarWorks = similarWorks
              .where((work) => work.rj != widget.work.rj)
              .toList(growable: false);
          _similarLoading = false;
        });
      } catch (error) {
        _recordFailure('相似作品加载', error);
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
    final navigationKey = 'similar:${source.sourceKey}:${source.sourceId}';
    if (!DetailNavigationGate.shared.tryEnter(navigationKey)) return;
    try {
      final work = Work(
        rj: source.rj,
        title: source.title,
        sourceWorks: [source],
        isFavorite: false,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: workDetailRouteName),
          builder: (_) => WorkDetailScreen(
            work: work,
            repository: widget.repository,
            onChanged: widget.onChanged,
            playback: widget.playback,
            initialSourceKey: source.sourceKey,
            onLoadSourceTracks:
                widget.onLoadSourceTracks ??
                (source.sourceKey != 'asmr-one'
                    ? null
                    : (source) async {
                        final token = account?.token;
                        if (account == null || token == null || token.isEmpty) {
                          throw StateError('请先登录 ASMR.ONE');
                        }
                        final details = await Future.wait<Object>([
                          account.repository.getTracks(token, source.sourceId),
                          account.repository.getWork(token, source.sourceId),
                        ]);
                        final tracks = details[0] as List<TrackNode>;
                        final metadata = details[1] as SourceWork;
                        final detailed = metadata.copyWith(tracks: tracks);
                        await widget.repository.upsertSourceWork(detailed);
                        return detailed;
                      }),
            onLoadSimilarWorks: widget.onLoadSimilarWorks,
            mediaHeaders: widget.mediaHeaders,
            account: account,
            favoriteSourceKey: source.sourceKey,
            developerLogs: widget.developerLogs,
          ),
        ),
      );
    } catch (error) {
      _recordFailure('打开相似作品', error);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('打开相似作品失败，请稍后重试')));
    } finally {
      DetailNavigationGate.shared.leave(navigationKey);
    }
  }

  Future<void> _setFavorite(Work work, bool value) async {
    final sourceKey = work.favoriteSourceFor(widget.favoriteSourceKey);
    if (widget.favoriteSourceKey == 'asmr-one') {
      final account = widget.account;
      if (account == null) throw StateError('ASMR.ONE 账户服务不可用');
      await account.setAsmrOneFavorite(work.rj, value);
    } else if (widget.favoriteSourceKey == 'eara' && widget.account != null) {
      await widget.account!.setEaraFavorite(work.rj, value);
    } else {
      await widget.repository.setFavorite(work.rj, value, sourceKey: sourceKey);
    }
    final logs = widget.developerLogs;
    if (logs != null) {
      unawaited(
        logs
            .record('作品收藏更新 source=$sourceKey isFavorite=$value rj=${work.rj}')
            .catchError((_) {}),
      );
    }
  }

  Future<void> _manageFavoriteTargets(Work work) async {
    try {
      final collections = await widget.repository.listSavedCollections();
      final collectionIds = await widget.repository.listSavedCollectionIds([
        work.rj,
      ]);
      final account = widget.account;
      final cloudMemberships =
          account != null &&
              account.isLoggedIn &&
              account.cloudPlaylists.isNotEmpty
          ? await account.cloudPlaylistMembershipsFor(work.rj)
          : const <String>{};
      if (!mounted) return;
      const localFavoriteId = 'local';
      const officialFavouriteId = 'official-favourites';
      const favoriteTargetId = localFavoriteId;
      final selected = <String>{
        if (widget.favoriteSourceKey == 'asmr-one'
            ? work.localFavoriteSources.contains('local')
            : work.isFavoriteForSource(widget.favoriteSourceKey))
          favoriteTargetId,
        if (widget.favoriteSourceKey == 'asmr-one' &&
            account?.hasOfficialFavourite(work.rj) == true)
          officialFavouriteId,
        for (final id in collectionIds[work.rj] ?? const <int>{})
          'collection-$id',
        for (final id in cloudMemberships) 'cloud-$id',
      };
      final result = await showDialog<Set<String>>(
        context: context,
        builder: (_) => SavedWorkCollectionsDialog(
          initiallySelected: selected,
          localFavorite: SavedWorkCollectionTarget(
            id: favoriteTargetId,
            title: '本地收藏',
            subtitle: widget.favoriteSourceKey == 'eara'
                ? 'Eara'
                : widget.favoriteSourceKey == 'asmr-one'
                ? 'ASMR.ONE'
                : null,
          ),
          officialFavourites:
              widget.favoriteSourceKey == 'asmr-one' &&
                  account?.isLoggedIn == true
              ? const SavedWorkCollectionTarget(
                  id: officialFavouriteId,
                  title: '官方收藏夹',
                  subtitle: 'asmr.one/favourites',
                )
              : null,
          localCollections: [
            for (final collection in collections)
              SavedWorkCollectionTarget(
                id: 'collection-${collection.id}',
                title: collection.name,
              ),
          ],
          cloudPlaylists: [
            if (account != null && account.isLoggedIn)
              for (final playlist in account.cloudPlaylists)
                if (account.canAddWorksToCloudPlaylist(playlist))
                  SavedWorkCollectionTarget(
                    id: 'cloud-${playlist.id}',
                    title: playlist.displayName,
                    subtitle: switch (playlist.name) {
                      '__SYS_PLAYLIST_LIKED' => '独立于官方收藏夹的系统歌单',
                      AsmrOneAccountController.otherSourcePlaylistName =>
                        widget.favoriteSourceKey == 'eara'
                            ? '随 Eara 本地收藏同步'
                            : null,
                      _ => null,
                    },
                    enabled:
                        !(playlist.name ==
                                AsmrOneAccountController
                                    .otherSourcePlaylistName &&
                            widget.favoriteSourceKey == 'eara'),
                  ),
          ],
        ),
      );
      if (result == null || !mounted) return;

      final wasFavorite = selected.contains(favoriteTargetId);
      final shouldFavorite = result.contains(favoriteTargetId);
      if (wasFavorite != shouldFavorite) {
        if (widget.favoriteSourceKey == 'asmr-one') {
          await widget.repository.setFavorite(
            work.rj,
            shouldFavorite,
            sourceKey: 'local',
          );
        } else {
          await _setFavorite(work, shouldFavorite);
        }
      }

      if (account != null && account.isLoggedIn) {
        final wasOfficialFavourite = selected.contains(officialFavouriteId);
        final shouldBeOfficialFavourite = result.contains(officialFavouriteId);
        if (wasOfficialFavourite != shouldBeOfficialFavourite) {
          final synced = await account.setAsmrOneOfficialFavourite(
            work.rj,
            shouldBeOfficialFavourite,
          );
          if (!synced) throw StateError('官方收藏夹同步失败');
        }
      }

      for (final collection in collections) {
        final id = 'collection-${collection.id}';
        final wasMember = selected.contains(id);
        final shouldBeMember = result.contains(id);
        if (wasMember == shouldBeMember) continue;
        await widget.repository.setSavedCollectionMembership(
          collection.id,
          work.rj,
          shouldBeMember,
        );
      }

      var changedCloudMembership = false;
      if (account != null && account.isLoggedIn) {
        for (final playlist in account.cloudPlaylists) {
          final id = 'cloud-${playlist.id}';
          final wasMember = selected.contains(id);
          final shouldBeMember = result.contains(id);
          if (wasMember == shouldBeMember) continue;
          await account.setCloudPlaylistMembership(
            playlistId: playlist.id,
            rj: work.rj,
            isMember: shouldBeMember,
            currentMembership: wasMember,
            refreshSelected: false,
          );
          changedCloudMembership = true;
        }
      }
      if (changedCloudMembership) await account?.refreshSelectedCloudPlaylist();
      if (mounted) {
        setState(() {
          favorite = widget.favoriteSourceKey == 'asmr-one'
              ? result.contains(favoriteTargetId) ||
                    result.contains(officialFavouriteId)
              : result.contains(favoriteTargetId);
        });
      }
      await widget.onChanged();
    } catch (error) {
      _recordFailure('更新收藏位置', error);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('更新收藏位置失败：$error')));
    }
  }

  Future<void> _toggleFavorite() async {
    final next = !favorite;
    try {
      await _setFavorite(widget.work, next);
      if (!mounted) return;
      setState(() => favorite = next);
      await widget.onChanged();
    } catch (error) {
      _recordFailure('收藏同步', error);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('收藏同步失败：$error')));
    }
  }

  Future<void> _showSourcePage(BuildContext context, SourceWork source) async {
    final pageUrl = source.pageUrl?.trim();
    if (pageUrl == null || pageUrl.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂无网页地址')));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('打开网页'),
        content: SelectableText(pageUrl),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: pageUrl));
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('复制地址'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _showDownloadSelection(BuildContext context) async {
    final files = _downloadableTracks();
    if (files.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前详情页没有可下载的媒体文件')));
      return;
    }
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _DownloadSelectionDialog(
        entries: files,
        sourceName: sourceDisplayName,
      ),
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;
    final selectedFiles = files
        .where((entry) => selected.contains(entry.taskKey))
        .toList(growable: false);
    var queued = 0;
    Object? lastError;
    for (final entry in selectedFiles) {
      try {
        await _enqueueDownload(context, entry);
        queued++;
      } on Object catch (error) {
        lastError = error;
      }
    }
    if (!context.mounted) return;
    final message = lastError == null
        ? '已加入下载/缓存队列：$queued 个文件'
        : '已加入 $queued 个下载/缓存任务，另有 ${selectedFiles.length - queued} 个失败：$lastError';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  List<_DownloadableTrack> _downloadableTracks() {
    final entries = <_DownloadableTrack>[];
    for (final source in _work.sourceWorks) {
      for (final track in source.tracks) {
        final rawUrl = track.downloadUrl ?? track.streamUrl;
        if (rawUrl == null || rawUrl.trim().isEmpty) continue;
        if (classifyMedia(track) == MediaKind.folder) continue;
        final folders = _parentFolderTitles(source, track);
        final fileName = _downloadFileName(track, Uri.tryParse(rawUrl));
        entries.add(
          _DownloadableTrack(
            source: source,
            track: track,
            relativePath: mediaRelativePath(
              sourceName: sourceDisplayName(source.sourceKey),
              rj: source.rj,
              parentFolders: folders,
              fileName: fileName,
            ),
          ),
        );
      }
    }
    return entries;
  }

  List<String> _parentFolderTitles(SourceWork source, TrackNode track) {
    final byKey = {for (final item in source.tracks) item.trackKey: item};
    final result = <String>[];
    final visited = <String>{};
    var parentKey = track.parentKey;
    while (parentKey != null && visited.add(parentKey)) {
      final parent = byKey[parentKey];
      if (parent == null) break;
      final name = parent.title.trim();
      if (name.isNotEmpty) result.add(name);
      parentKey = parent.parentKey;
    }
    return result.reversed.toList(growable: false);
  }

  String _downloadFileName(TrackNode track, Uri? uri) {
    var name = track.title.trim().replaceAll('\\', '/').split('/').last.trim();
    if (name.isEmpty) {
      name = uri?.pathSegments.isNotEmpty == true
          ? uri!.pathSegments.last
          : track.trackKey;
    }
    final urlLeaf = uri?.pathSegments.isNotEmpty == true
        ? uri!.pathSegments.last
        : '';
    final urlDot = urlLeaf.lastIndexOf('.');
    final urlExtension = urlDot > 0 ? urlLeaf.substring(urlDot) : '';
    if (urlExtension.isNotEmpty && !name.contains('.')) {
      name = '$name$urlExtension';
    }
    return name;
  }

  Future<void> _enqueueDownload(
    BuildContext context,
    _DownloadableTrack entry,
  ) async {
    final rawUrl = entry.track.downloadUrl ?? entry.track.streamUrl;
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      throw const FormatException('没有可下载的文件地址');
    }
    final uri = Uri.parse(rawUrl);
    final headers = await _headersFor(entry.source.sourceKey, uri);
    await mediaDownloadService.enqueue(
      mediaDownloadRequestForTrack(
        source: entry.source,
        track: entry.track,
        work: _work,
        relativePath: entry.relativePath,
        headers: headers,
      ),
    );
    final logs = widget.developerLogs;
    if (logs != null) {
      unawaited(
        logs
            .record(
              '媒体下载已排队 source=${entry.source.sourceKey} '
              'track=${entry.track.trackKey}',
            )
            .catchError((_) {}),
      );
    }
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

  SourceWork? _heroSource() {
    final visibleSources = _visibleSourceWorks;
    final preferred = widget.initialSourceKey;
    if (preferred != null) {
      for (final source in visibleSources) {
        if (source.sourceKey == preferred &&
            (source.coverUrl?.trim().isNotEmpty ?? false)) {
          return source;
        }
      }
    }
    for (final source in visibleSources) {
      if (source.coverUrl?.trim().isNotEmpty ?? false) return source;
    }
    return visibleSources.isEmpty ? null : visibleSources.first;
  }

  List<SourceWork> get _visibleSourceWorks {
    final preferred = widget.initialSourceKey;
    final currentSourceKey =
        preferred != null &&
            _work.sourceWorks.any((source) => source.sourceKey == preferred)
        ? preferred
        : _work.sourceWorks
                  .where((source) => source.sourceKey != 'asmr-one')
                  .firstOrNull
                  ?.sourceKey ??
              _work.sourceWorks.firstOrNull?.sourceKey;
    return _work.sourceWorks
        .where(
          (source) =>
              source.sourceKey == 'asmr-one' ||
              source.sourceKey == currentSourceKey,
        )
        .toList(growable: false);
  }

  Future<void> _openHeroCover(SourceWork source, String coverUrl) async {
    final uri = Uri.tryParse(coverUrl);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return;
    final headers = await _headersFor(source.sourceKey, uri);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ImageViewerScreen(
          track: TrackNode(
            trackKey: 'work-cover',
            parentKey: null,
            title: _work.title,
            type: 'image',
            streamUrl: coverUrl,
            sortOrder: 0,
          ),
          sourceKey: source.sourceKey,
          headers: headers,
          playback: widget.playback,
          developerLogs: widget.developerLogs,
        ),
      ),
    );
  }

  Widget _detailHero(BuildContext context) {
    final source = _heroSource();
    final coverUrl = source?.coverUrl;
    final colors = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final compactViewport = viewport.height <= 700;
    final coverHeight = math
        .min(viewport.width * 0.94, viewport.height * 0.48)
        .clamp(260.0, 420.0)
        .toDouble();
    final titleOverlap = compactViewport ? 58.0 : 78.0;
    final pageColor = colors.surface;
    return SizedBox(
      height: coverHeight + titleOverlap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox(
            width: double.infinity,
            height: coverHeight,
            child: ClipRRect(
              key: const ValueKey('work-detail-hero-cover'),
              borderRadius: BorderRadius.zero,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  coverUrl == null || coverUrl.trim().isEmpty
                      ? _coverFallback(colors, expanded: true)
                      : InkWell(
                          onTap: source == null
                              ? null
                              : () => _openHeroCover(source, coverUrl),
                          child: CachedCoverImage(
                            url: coverUrl,
                            sourceKey: source?.sourceKey,
                            decodeWidth: 768,
                          ),
                        ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.38),
                              Colors.transparent,
                              pageColor.withValues(alpha: 0.04),
                              pageColor.withValues(alpha: 0.88),
                            ],
                            stops: const [0, 0.28, 0.64, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 8,
            child: DecoratedBox(
              key: const ValueKey('work-detail-hero-title-surface'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    pageColor.withValues(alpha: 0),
                    pageColor.withValues(alpha: 0.94),
                  ],
                ),
                boxShadow: const [
                  BoxShadow(color: Colors.transparent, blurRadius: 0),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPress: _toggleOriginalTitle,
                  child: Text(
                    key: const ValueKey('work-detail-hero-title'),
                    _displayWorkTitle(_work.title),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                      height: 1.14,
                      shadows: [
                        Shadow(
                          color: colors.surface.withValues(alpha: 0.82),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPage(BuildContext context, double playerInset) => Scaffold(
    extendBodyBehindAppBar: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        tooltip: '返回',
        icon: const Icon(Icons.arrow_back),
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.black.withValues(alpha: 0.34),
        ),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      actions: [
        GestureDetector(
          key: ValueKey('favorite-${widget.work.rj}'),
          behavior: HitTestBehavior.opaque,
          onTap: _toggleFavorite,
          onLongPress: () => _manageFavoriteTargets(widget.work),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: DecoratedBox(
                key: const ValueKey('work-detail-favorite-scrim'),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.34),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 40,
                  child: Icon(
                    favorite ? Icons.bookmark : Icons.bookmark_border,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('work-detail-translate-page-button'),
          tooltip: _pageTranslations.isEmpty ? '翻译本页' : '撤销翻译',
          icon: _translatingPage
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  _pageTranslations.isEmpty
                      ? Icons.g_translate_rounded
                      : Icons.translate,
                ),
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.black.withValues(alpha: 0.34),
          ),
          onPressed: _translatingPage ? null : _togglePageTranslation,
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: ListView(
      padding: EdgeInsets.fromLTRB(
        0,
        0,
        0,
        28 + playerInset + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _detailHero(context),
        if (_heroSource() case final source?) ...[
          _detailInfoSection(context, source),
          const SizedBox(height: 12),
          _detailActionBar(context, source),
        ],
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('来源与文件', style: Theme.of(context).textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        if (_resolvingAsmrOneSource)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        for (final source in _visibleSourceWorks)
          _sourceSection(context, source),
        if (_showSimilarWorks &&
            (widget.onLoadSimilarWorks != null ||
                _similarSourceItemId() != null))
          _similarWorksSection(context),
      ],
    ),
  );

  Widget _detailInfoSection(BuildContext context, SourceWork source) {
    final colors = Theme.of(context).colorScheme;
    final metadata = WorkCardMetadata.fromSourceWork(source);
    final circle = metadata.circleNames.isEmpty
        ? metadata.valueFor(CardTagCategory.circle)
        : metadata.circleNames.join('、');
    final rawVoices = metadata.voiceActors.isEmpty
        ? metadata.valueFor(CardTagCategory.voiceActors)
        : metadata.voiceActors.join('、');
    final voices = rawVoices
        ?.split(RegExp(r'[,;|/，、；]+'))
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .join('、');
    final tags = source.tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);

    return Container(
      key: const ValueKey('work-detail-info-section'),
      color: colors.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                source.rj.isEmpty ? _work.rj : source.rj,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (circle != null && circle.isNotEmpty) ...[
                const SizedBox(width: 14),
                Container(width: 1, height: 24, color: colors.outlineVariant),
                const SizedBox(width: 14),
                Icon(
                  Icons.storefront_outlined,
                  size: 23,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    circle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ],
          ),
          if (voices != null && voices.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.badge_outlined,
                  size: 24,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    voices,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const Icon(Icons.sell_outlined, size: 23),
                  const SizedBox(width: 10),
                  for (var index = 0; index < tags.length; index++) ...[
                    if (index > 0) const SizedBox(width: 18),
                    Text(
                      '#${tags[index]}',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _detailActionBar(BuildContext context, SourceWork source) {
    final colors = Theme.of(context).colorScheme;
    final background = colors.surfaceContainerHighest.withValues(alpha: 0.72);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: DecoratedBox(
        key: const ValueKey('work-detail-action-bar'),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              Expanded(
                child: _detailAction(
                  context,
                  icon: Icons.download_outlined,
                  label: '下载',
                  onTap: () => _showDownloadSelection(context),
                ),
              ),
              Expanded(
                child: _detailAction(
                  context,
                  icon: favorite ? Icons.bookmark : Icons.bookmark_border,
                  label: '保存',
                  onTap: _toggleFavorite,
                ),
              ),
              Expanded(
                child: _detailAction(
                  context,
                  icon: Icons.open_in_new,
                  label: '打开网页',
                  accent: true,
                  onTap: () => _showSourcePage(context, source),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailAction(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool accent = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 25,
                color: accent ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: accent ? colors.primary : colors.onSurfaceVariant,
                    fontWeight: accent ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
    final hasAccount = widget.account?.token?.isNotEmpty ?? false;
    final message = widget.onLoadSimilarWorks == null && !hasAccount
        ? '登录 ASMR.ONE 账户后可查看相似作品'
        : null;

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
                            sourceKey: similar.sourceKey,
                            decodeWidth: 128,
                          ),
                        ),
                  title: Text(
                    _displayTranslated(similar.title),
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
    final isJapaneseAsmr = source.sourceKey == japaneseAsmrSourceKey;
    final website = isJapaneseAsmr ? Uri.tryParse(source.pageUrl ?? '') : null;
    final sourceMetadata = isJapaneseAsmr
        ? _sourceMetadata(source)
        : const <String, dynamic>{};
    final description = _metadataText(sourceMetadata, 'description');
    final descriptionImages = _metadataStrings(
      sourceMetadata,
      'descriptionImages',
    );
    final sourceDuration = source.duration ?? _audioDuration(source);
    final trackModel = _trackModel(source);
    final roots = trackModel.childrenOf(null);
    final colors = Theme.of(context).colorScheme;
    final metadata = WorkCardMetadata.fromSourceWork(source);
    final releaseDate = metadata.valueFor(CardTagCategory.releaseDate);
    final circle = metadata.valueFor(CardTagCategory.circle);
    final voices = metadata.valueFor(CardTagCategory.voiceActors);
    final sourceLabel = sourceDisplayName(source.sourceKey);
    final sourceDescription = sourceDisplayName(source.sourceKey);
    final initialExpansionPath = _initialExpansionPath(
      context,
      source,
      trackModel,
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerLow.withValues(alpha: 0.82),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              key: ValueKey('work-detail-source-header-${source.sourceKey}'),
              padding: const EdgeInsets.fromLTRB(4, 2, 2, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      sourceLabel,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (sourceDescription != sourceLabel)
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              sourceDescription,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ),
                          Icon(Icons.arrow_drop_down, color: colors.primary),
                        ],
                      ),
                    ),
                  if (!isJapaneseAsmr)
                    IconButton(
                      key: ValueKey(
                        'work-detail-source-refresh-${source.sourceKey}',
                      ),
                      tooltip: '刷新文件列表',
                      visualDensity: VisualDensity.compact,
                      onPressed:
                          source.sourceKey == widget.initialSourceKey &&
                              widget.onLoadSourceTracks != null
                          ? _loadInitialSourceTracks
                          : null,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                ],
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('来源编号：${source.sourceId}'),
                      Text('RJ：${source.rj}'),
                      if (releaseDate != null) Text('日期：$releaseDate'),
                      if (circle != null) Text('社团：$circle'),
                      if (voices != null) Text('CV：$voices'),
                      if (sourceDuration != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.schedule,
                                size: 15,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 3),
                              Text('总时长：${_formatDuration(sourceDuration)}'),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (_loadingInitialTracks &&
                source.sourceKey == widget.initialSourceKey) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(minHeight: 2),
            ],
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
            if (description != null || descriptionImages.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('作品简介', style: Theme.of(context).textTheme.titleMedium),
              if (description != null) ...[
                const SizedBox(height: 4),
                Text(description),
              ],
              for (var index = 0; index < descriptionImages.length; index++)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: CachedCoverImage(
                      key: ValueKey(
                        'work-detail-japanese-asmr-description-image-'
                        '${source.sourceId}-$index',
                      ),
                      url: descriptionImages[index],
                      sourceKey: japaneseAsmrSourceKey,
                      fit: BoxFit.contain,
                      decodeWidth: 1200,
                      fallbackAspectRatio: 16 / 9,
                    ),
                  ),
                ),
            ],
            const Divider(height: 20),
            if (isJapaneseAsmr)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: website == null || !website.hasAuthority
                          ? null
                          : () => openJapaneseAsmrPage(context, website),
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('在浏览器打开原站'),
                    ),
                  ),
                  if (roots.isNotEmpty)
                    _trackTree(
                      context,
                      source,
                      trackModel,
                      roots,
                      initialExpansionPath,
                    ),
                ],
              )
            else if (roots.isNotEmpty)
              _trackTree(
                context,
                source,
                trackModel,
                roots,
                initialExpansionPath,
              )
            else if (_loadingInitialTracks &&
                source.sourceKey == widget.initialSourceKey)
              const Padding(
                key: ValueKey('work-detail-track-loading'),
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_initialTracksError != null &&
                source.sourceKey == widget.initialSourceKey)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(child: Text(_initialTracksError!)),
                    TextButton(
                      onPressed: _loadInitialSourceTracks,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Column(
                    children: [
                      Icon(
                        Icons.playlist_add_check_rounded,
                        size: 54,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '$sourceDescription 暂未收录',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '暂无文件列表',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.72,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Set<String> _initialExpansionPath(
    BuildContext context,
    SourceWork source,
    TrackTreeModel trackModel,
  ) {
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
            !trackModel.hasAudioType(path.last, settings.preferredAudioType)) ||
        (settings.preferEffectsFolder &&
            !trackModel.hasEffectsFolder(path.last))) {
      return const {};
    }
    return path.toSet();
  }

  Widget _coverFallback(ColorScheme colors, {bool expanded = false}) {
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Icon(Icons.headphones_rounded, color: colors.onSurfaceVariant),
      ),
    );
    if (expanded) return content;
    return SizedBox(width: 64, height: 64, child: content);
  }

  Widget _trackTree(
    BuildContext context,
    SourceWork source,
    TrackTreeModel trackModel,
    List<TrackNode> nodes,
    Set<String> initialExpansionPath, [
    int depth = 0,
  ]) => Column(
    children: [
      for (final node in nodes)
        _trackNode(
          context,
          source,
          trackModel,
          node,
          trackModel.childrenOf(node.trackKey),
          initialExpansionPath,
          depth,
        ),
    ],
  );

  Widget _trackNode(
    BuildContext context,
    SourceWork source,
    TrackTreeModel trackModel,
    TrackNode track,
    List<TrackNode> children,
    Set<String> initialExpansionPath,
    int depth,
  ) {
    final kind = classifyMedia(track);
    if (children.isEmpty && kind != MediaKind.folder) {
      return _trackTile(context, source, track, depth);
    }

    final summary = trackModel.summaryOf(track.trackKey);
    final parts = <String>[
      if (summary.audio > 0) '${summary.audio} 音频',
      if (summary.video > 0) '${summary.video} 视频',
      if (summary.image > 0) '${summary.image} 图片',
      if (summary.documents > 0) '${summary.documents} 文档',
    ];
    if (parts.isEmpty) parts.add('${children.length} 个项目');
    if (summary.bytes > 0) parts.add(_formatFileSize(summary.bytes));

    final initiallyExpanded = initialExpansionPath.contains(track.trackKey);
    return _LazyTrackExpansion(
      key: ValueKey('lazy-folder-${source.sourceKey}-${track.trackKey}'),
      storageKey: 'lazy-folder-${source.sourceKey}-${track.trackKey}',
      initiallyExpanded: initiallyExpanded,
      builder: (context, hasBuiltChildren, onExpansionChanged) => ExpansionTile(
        key: PageStorageKey<String>(
          initiallyExpanded
              ? 'folder-${source.sourceKey}-${track.trackKey}-preference-$_expansionSession'
              : 'folder-${source.sourceKey}-${track.trackKey}',
        ),
        initiallyExpanded: initiallyExpanded,
        onExpansionChanged: onExpansionChanged,
        leading: _typeIcon(MediaKind.folder, Theme.of(context).colorScheme),
        tilePadding: EdgeInsetsDirectional.only(
          start: 8 + (depth.clamp(0, 4) * 8),
          end: 6,
          top: 2,
          bottom: 2,
        ),
        childrenPadding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
        collapsedBackgroundColor: Theme.of(context)
            .colorScheme
            .surfaceContainerLow,
        dense: true,
        visualDensity: const VisualDensity(horizontal: -2, vertical: -3),
        title: Text(
          trackModel.displayTitle(track),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          parts.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        children: children.isEmpty
            ? const [ListTile(title: Text('空文件夹'))]
            : hasBuiltChildren
            ? [
                _trackTree(
                  context,
                  source,
                  trackModel,
                  children,
                  initialExpansionPath,
                  depth + 1,
                ),
              ]
            : const [],
      ),
    );
  }

  Widget _trackTile(
    BuildContext context,
    SourceWork source,
    TrackNode track, [
    int depth = 0,
  ]) {
    final kind = classifyMedia(track);
    final url = track.streamUrl ?? track.downloadUrl;
    final playbackQuality =
        AppSettingsScope.maybeOf(context)?.settings.playbackQuality ??
        'quality';
    final playbackUrl = kind == MediaKind.audio
        ? playbackUrlForTrack(
            track,
            sourceKey: source.sourceKey,
            playbackQuality: playbackQuality,
          )
        : null;
    final canOpen = url != null;
    VoidCallback? action;

    if (kind == MediaKind.audio &&
        playbackUrl != null &&
        widget.playback != null) {
      action = () async {
        final playable = audioTracksForSource(
          source,
          playbackQuality: playbackQuality,
          workTitle: _work.title,
        );
        final index = playable.indexWhere(
          (item) => item.trackKey == track.trackKey && item.uri == playbackUrl,
        );
        final logs = widget.developerLogs;
        if (logs != null) {
          unawaited(
            logs
                .record(
                  '音轨选择 source=${source.sourceKey} '
                  'sourceId=${source.sourceId} track=${track.trackKey} '
                  'playableCount=${playable.length} selectedIndex=$index',
                  level: index < 0
                      ? DeveloperLogLevel.warning
                      : DeveloperLogLevel.info,
                )
                .catchError((_) {}),
          );
        }
        if (index >= 0) {
          await widget.playback!.playQueue(
            playable,
            initialIndex: index,
            restoreSavedPosition: false,
          );
        } else if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('此文件暂时无法播放，请刷新文件列表后重试')));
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
              sourceKey: source.sourceKey,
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
              sourceKey: source.sourceKey,
              headers: headers,
              playback: widget.playback,
              developerLogs: widget.developerLogs,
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
              sourceKey: source.sourceKey,
              headers: headers,
              playback: widget.playback,
              developerLogs: widget.developerLogs,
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

    return Material(
      key: ValueKey('track-ink-material-${source.sourceKey}-${track.trackKey}'),
      type: MaterialType.transparency,
      child: ListTile(
        key: ValueKey('track-${source.sourceKey}-${track.trackKey}'),
        dense: false,
        contentPadding: EdgeInsetsDirectional.only(
          start: 10 + (depth.clamp(0, 4) * 8),
          end: 10,
        ),
        leading: _typeIcon(kind, colors, track: track),
        title: Text(
          track.title.trim().isEmpty
              ? track.type
              : _displayTranslated(track.title.trim()),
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
      ),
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

  Future<Map<String, String>> _headersFor(String sourceKey, Uri uri) async =>
      await widget.mediaHeaders?.call(sourceKey, uri) ?? const {};

  Future<void> _download(
    BuildContext context,
    TrackNode track,
    String sourceKey,
  ) async {
    final logs = widget.developerLogs;
    if (logs != null) {
      unawaited(
        logs
            .record('媒体下载开始 source=$sourceKey track=${track.trackKey}')
            .catchError((_) {}),
      );
    }
    try {
      final source = _work.sourceWorks.firstWhere(
        (item) => item.sourceKey == sourceKey,
      );
      final entry = _downloadableTracks().firstWhere(
        (item) =>
            item.source.sourceKey == sourceKey &&
            item.track.trackKey == track.trackKey,
      );
      await _enqueueDownload(context, entry);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已加入${sourceDisplayName(source.sourceKey)}下载/缓存队列'),
        ),
      );
    } catch (error) {
      if (logs != null) {
        unawaited(
          logs
              .record(
                '媒体下载失败 source=$sourceKey track=${track.trackKey} '
                'errorType=${error.runtimeType}',
                level: DeveloperLogLevel.warning,
              )
              .catchError((_) {}),
        );
      }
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

class _LazyTrackExpansion extends StatefulWidget {
  const _LazyTrackExpansion({
    super.key,
    required this.storageKey,
    required this.initiallyExpanded,
    required this.builder,
  });

  final String storageKey;
  final bool initiallyExpanded;
  final Widget Function(
    BuildContext context,
    bool hasBuiltChildren,
    ValueChanged<bool> onExpansionChanged,
  )
  builder;

  @override
  State<_LazyTrackExpansion> createState() => _LazyTrackExpansionState();
}

class _LazyTrackExpansionState extends State<_LazyTrackExpansion> {
  late bool _hasBuiltChildren = widget.initiallyExpanded;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final savedExpansion = PageStorage.maybeOf(context)
        ?.readState(context, identifier: widget.storageKey);
    if (savedExpansion == true) _hasBuiltChildren = true;
  }

  @override
  void didUpdateWidget(covariant _LazyTrackExpansion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initiallyExpanded && widget.initiallyExpanded) {
      _hasBuiltChildren = true;
    }
  }

  void _onExpansionChanged(bool expanded) {
    PageStorage.maybeOf(context)
        ?.writeState(context, expanded, identifier: widget.storageKey);
    if (expanded && !_hasBuiltChildren) {
      setState(() => _hasBuiltChildren = true);
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _hasBuiltChildren, _onExpansionChanged);
}
