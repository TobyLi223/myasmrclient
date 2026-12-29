import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/remote/japanese_asmr_repository.dart';
import '../../data/translation_service.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/japanese_asmr_tags.dart';
import '../../domain/rj_number.dart';
import '../../domain/work.dart';
import '../../widgets/cached_cover_image.dart';
import '../settings/translation_service_scope.dart';
import 'japanese_asmr_browser.dart';

typedef JapaneseAsmrDetailLoader = Future<JapaneseAsmrEntry> Function();
typedef JapaneseAsmrCachedDetailLoader = Future<JapaneseAsmrEntry?> Function();
typedef JapaneseAsmrDisplayTags = List<String> Function(
  JapaneseAsmrEntry entry,
);
typedef JapaneseAsmrDisplayVoiceActors = List<String> Function(
  JapaneseAsmrEntry entry,
);
typedef JapaneseAsmrPlayRequest = Future<void> Function(
  JapaneseAsmrEntry entry, {
  Duration? initialPosition,
});
typedef JapaneseAsmrDownloadRequest = Future<void> Function(
  JapaneseAsmrEntry entry,
);
typedef JapaneseAsmrLocalWorkResolver = Future<Work?> Function(
  JapaneseAsmrEntry entry,
);
typedef JapaneseAsmrLocalWorkOpener = Future<void> Function(Work work);
typedef JapaneseAsmrBrowserOpener = Future<void> Function(Uri uri);
typedef JapaneseAsmrCommentSubmitRequest = Future<void> Function({
  required String postId,
  required String author,
  required String comment,
});

class JapaneseAsmrDetailScreen extends StatefulWidget {
  const JapaneseAsmrDetailScreen({
    super.key,
    required this.entry,
    required this.loadDetail,
    required this.displayTags,
    this.displayVoiceActors,
    this.loadCachedDetail,
    this.resolveLocalWork,
    this.onOpenLocalWork,
    this.openInBrowser,
    this.onPlay,
    this.onDownload,
    this.onSubmitComment,
  });

  final JapaneseAsmrEntry entry;
  final JapaneseAsmrCachedDetailLoader? loadCachedDetail;
  final JapaneseAsmrDetailLoader loadDetail;
  final JapaneseAsmrDisplayTags displayTags;
  final JapaneseAsmrDisplayVoiceActors? displayVoiceActors;
  final JapaneseAsmrLocalWorkResolver? resolveLocalWork;
  final JapaneseAsmrLocalWorkOpener? onOpenLocalWork;
  final JapaneseAsmrBrowserOpener? openInBrowser;
  final JapaneseAsmrPlayRequest? onPlay;
  final JapaneseAsmrDownloadRequest? onDownload;
  final JapaneseAsmrCommentSubmitRequest? onSubmitComment;

  @override
  State<JapaneseAsmrDetailScreen> createState() =>
      _JapaneseAsmrDetailScreenState();
}

class _JapaneseAsmrDetailScreenState extends State<JapaneseAsmrDetailScreen> {
  late JapaneseAsmrEntry _entry = widget.entry;
  bool _showingCachedDetail = false;
  bool _loading = false;
  bool _translationLoading = false;
  bool _showTranslation = false;
  bool _openingLocalWork = false;
  bool _audioPlayBusy = false;
  bool _audioDownloadBusy = false;
  String? _loadError;
  String? _translation;
  Work? _localWork;
  int _loadGeneration = 0;
  int _entryGeneration = 0;
  int _audioActionGeneration = 0;
  int _translationGeneration = 0;
  int _commentSubmissionGeneration = 0;
  bool _commentSubmissionBusy = false;
  String? _commentSubmissionStatus;
  final _commentController = TextEditingController();
  final _commentAuthorController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_resolveLocalWork(_entry, _entryGeneration));
    unawaited(_load(cachedFirst: true));
  }

  @override
  void didUpdateWidget(covariant JapaneseAsmrDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.postId != widget.entry.postId) {
      _commentSubmissionGeneration++;
      _commentController.clear();
      _commentAuthorController.clear();
      _commentSubmissionBusy = false;
      _commentSubmissionStatus = null;
      _setEntry(widget.entry, cached: false);
      unawaited(_load(cachedFirst: true));
    }
  }

  @override
  void dispose() {
    _commentController.dispose();
    _commentAuthorController.dispose();
    super.dispose();
  }

  Future<void> _load({bool cachedFirst = false}) async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }

    final readCache = cachedFirst ? widget.loadCachedDetail : null;
    if (readCache != null) {
      try {
        final cached = await readCache();
        if (_isCurrent(generation) &&
            cached != null &&
            cached.postId == widget.entry.postId) {
          _setEntry(cached, cached: true);
        }
      } on Object {
        // A cache read is only an optimization; continue with the public page.
      }
    }

    if (!_isCurrent(generation)) return;
    try {
      final refreshed = await widget.loadDetail();
      if (!_isCurrent(generation)) return;
      if (refreshed.postId != widget.entry.postId) {
        throw const FormatException('Japanese ASMR returned a different post.');
      }
      _setEntry(refreshed, cached: false);
    } on JapaneseAsmrChallengeException {
      if (!_isCurrent(generation)) return;
      setState(() {
        _loadError = '自动验证未完成或已取消。可点重试再次加载。';
      });
    } on Object {
      if (!_isCurrent(generation)) return;
      setState(() {
        _loadError = '详情加载失败';
      });
    } finally {
      if (_isCurrent(generation)) {
        setState(() => _loading = false);
      }
    }
  }

  bool _isCurrent(int generation) => mounted && generation == _loadGeneration;

  void _setEntry(JapaneseAsmrEntry value, {required bool cached}) {
    final samePost = _entry.postId == value.postId;
    final generation = ++_entryGeneration;
    if (!samePost) _audioActionGeneration++;
    setState(() {
      if (_entry.postId != value.postId ||
          _entry.description?.trim() != value.description?.trim()) {
        _translationGeneration++;
        _translationLoading = false;
        _translation = null;
        _showTranslation = false;
      }
      _entry = value;
      _showingCachedDetail = cached;
      _localWork = null;
      if (!samePost) {
        _audioPlayBusy = false;
        _audioDownloadBusy = false;
      }
    });
    unawaited(_resolveLocalWork(value, generation));
  }

  Future<void> _resolveLocalWork(
    JapaneseAsmrEntry entry,
    int generation,
  ) async {
    final resolver = widget.resolveLocalWork;
    final opener = widget.onOpenLocalWork;
    final rj = _normalizedRj(entry.rj);
    if (resolver == null || opener == null || rj == null) return;
    try {
      final work = await resolver(entry);
      if (!mounted || generation != _entryGeneration) return;
      final linked =
          work != null &&
          _normalizedRj(work.rj) == rj &&
          work.sourceWorks.any(
            (source) =>
                source.sourceKey == japaneseAsmrSourceKey &&
                source.sourceId == entry.postId &&
                _normalizedRj(source.rj) == rj,
          );
      if (linked) setState(() => _localWork = work);
    } on Object {
      // The public detail remains usable without the local library.
    }
  }

  String? _normalizedRj(String? value) {
    if (value == null) return null;
    try {
      return normalizeRj(value);
    } on ArgumentError {
      return null;
    }
  }

  TranslationService? _translationService(BuildContext context) =>
      TranslationServiceScope.maybeOf(context);

  Future<void> _translateDescription() async {
    final description = _entry.description?.trim();
    final service = _translationService(context);
    if (description == null ||
        description.isEmpty ||
        service == null ||
        _translationLoading) {
      return;
    }
    final generation = ++_translationGeneration;
    setState(() => _translationLoading = true);
    try {
      final translated = await service.translateLongText(
        description,
        sourceLanguage: 'ja',
      );
      if (!mounted || generation != _translationGeneration) return;
      setState(() {
        _translation = translated;
        _showTranslation = true;
      });
    } on Object {
      if (!mounted || generation != _translationGeneration) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('简介翻译失败')));
    } finally {
      if (mounted && generation == _translationGeneration) {
        setState(() => _translationLoading = false);
      }
    }
  }

  Future<void> _openSourcePage() => openJapaneseAsmrPage(
    context,
    _entry.pageUri,
    launch: widget.openInBrowser ?? openJapaneseAsmrInBrowser,
  );

  Future<void> _openLocalWork() async {
    final work = _localWork;
    final opener = widget.onOpenLocalWork;
    if (work == null || opener == null || _openingLocalWork) return;
    setState(() => _openingLocalWork = true);
    try {
      await opener(work);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法打开本地作品')));
    } finally {
      if (mounted) setState(() => _openingLocalWork = false);
    }
  }

  Future<void> _playAudio({Duration? initialPosition}) async {
    final entry = _entry;
    final callback = widget.onPlay;
    if (_audioPlayBusy ||
        callback == null ||
        japaneseAsmrSafeAudioUrl(entry.audioUrl) == null) {
      return;
    }
    final generation = _audioActionGeneration;
    setState(() => _audioPlayBusy = true);
    try {
      await callback(entry, initialPosition: initialPosition);
    } on Object {
      if (!mounted || generation != _audioActionGeneration) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('播放失败，请重试')));
    } finally {
      if (mounted && generation == _audioActionGeneration) {
        setState(() => _audioPlayBusy = false);
      }
    }
  }

  Future<void> _downloadAudio() async {
    final entry = _entry;
    final callback = widget.onDownload;
    final audioUrl = japaneseAsmrSafeAudioUrl(entry.audioUrl);
    if (_audioDownloadBusy || callback == null || audioUrl == null) return;
    final generation = _audioActionGeneration;
    final isHls = audioUrl.toLowerCase().endsWith('.m3u8');
    setState(() => _audioDownloadBusy = true);
    try {
      await callback(entry);
    } on Object {
      if (!mounted || generation != _audioActionGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isHls ? '缓存音频失败，请重试' : '下载音频失败，请重试')),
      );
    } finally {
      if (mounted && generation == _audioActionGeneration) {
        setState(() => _audioDownloadBusy = false);
      }
    }
  }

  Future<void> _submitComment() async {
    final callback = widget.onSubmitComment;
    final comment = _commentController.text.trim();
    if (callback == null || comment.isEmpty || _commentSubmissionBusy) return;
    final generation = ++_commentSubmissionGeneration;
    setState(() {
      _commentSubmissionBusy = true;
      _commentSubmissionStatus = null;
    });
    try {
      await callback(
        postId: _entry.postId,
        author: _commentAuthorController.text.trim(),
        comment: comment,
      );
      if (!mounted || generation != _commentSubmissionGeneration) return;
      setState(() {
        _commentController.clear();
        _commentSubmissionStatus = '评论已提交，等待站点审核。';
      });
    } on Object {
      if (!mounted || generation != _commentSubmissionGeneration) return;
      setState(() {
        _commentSubmissionStatus = '提交结果无法确认。请先刷新评论列表，确认后再决定是否重新提交。';
      });
    } finally {
      if (mounted && generation == _commentSubmissionGeneration) {
        setState(() => _commentSubmissionBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tags = widget.displayTags(_entry);
    final voiceActors =
        widget.displayVoiceActors?.call(_entry) ?? _entry.voiceActors;
    final categories = _uniqueCategoryLabels(_entry.categories);
    final description = _entry.description?.trim();
    final descriptionParts = _entry.descriptionParts;
    final descriptionImages = _entry.descriptionImages;
    final displayDescription = _showTranslation && _translation != null
        ? _translation!
        : description;
    final rj = _normalizedRj(_entry.rj);
    final audioUrl = japaneseAsmrSafeAudioUrl(_entry.audioUrl);
    final hasAudioActions =
        audioUrl != null &&
        (widget.onPlay != null || widget.onDownload != null);
    final isHls = audioUrl?.toLowerCase().endsWith('.m3u8') ?? false;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: colors.surface,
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
          IconButton(
            tooltip: '浏览器打开作品原页',
            onPressed: _openSourcePage,
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.black.withValues(alpha: 0.34),
            ),
            icon: const Icon(Icons.open_in_browser),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SelectionArea(
        child: ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _detailHero(context),
            _detailInfoSection(context, rj, voiceActors, tags, categories),
            const SizedBox(height: 12),
            _detailActionBar(
              context,
              isHls,
              showPlay: hasAudioActions && widget.onPlay != null,
              showDownload: hasAudioActions && widget.onDownload != null,
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: LinearProgressIndicator(),
              ),
            if (_loadError case final error?) _statusCard(context, error),
            if (_localWork != null) _localWorkAction(context),
            _detailContent(
              context,
              audioUrl: audioUrl,
              displayDescription: displayDescription,
              description: description,
              descriptionParts: descriptionParts,
              descriptionImages: descriptionImages,
            ),
            _recommendationsSection(context),
            _commentsSection(context),
          ],
        ),
      ),
    );
  }

  Widget _detailHero(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final coverHeight = math
        .min(viewport.width * 0.94, viewport.height * 0.48)
        .clamp(260.0, 420.0)
        .toDouble();
    final titleOverlap = viewport.height <= 700 ? 58.0 : 78.0;
    final coverUrl = _entry.coverUrl?.trim();
    return SizedBox(
      key: const ValueKey('japanese-asmr-detail-hero'),
      height: coverHeight + titleOverlap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox(
            width: double.infinity,
            height: coverHeight,
            child: ClipRRect(
              borderRadius: BorderRadius.zero,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  coverUrl == null || coverUrl.isEmpty
                      ? _coverFallback(context)
                      : CachedCoverImage(
                          key: const ValueKey('japanese-asmr-detail-cover'),
                          url: coverUrl,
                          sourceKey: japaneseAsmrSourceKey,
                          decodeWidth: 768,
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
                              colors.surface.withValues(alpha: 0.04),
                              colors.surface.withValues(alpha: 0.9),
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
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colors.surface.withValues(alpha: 0),
                    colors.surface.withValues(alpha: 0.94),
                  ],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
                child: Text(
                  key: const ValueKey('japanese-asmr-detail-title'),
                  _entry.title,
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
        ],
      ),
    );
  }

  Widget _coverFallback(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.headphones_rounded,
          size: 72,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _detailInfoSection(
    BuildContext context,
    String? rj,
    List<String> voiceActors,
    List<String> tags,
    List<String> categories,
  ) {
    final colors = Theme.of(context).colorScheme;
    final circle = _entry.circle?.trim();
    final rating = _entry.sourceMetadata['ageRating']?.trim();
    return Container(
      key: const ValueKey('japanese-asmr-detail-info-section'),
      color: colors.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (rj != null)
                Text(
                  rj,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (circle != null && circle.isNotEmpty) ...[
                if (rj != null) const SizedBox(width: 14),
                if (rj != null)
                  Container(width: 1, height: 24, color: colors.outlineVariant),
                if (rj != null) const SizedBox(width: 14),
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
          if (voiceActors.isNotEmpty) ...[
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
                    voiceActors.join('、'),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
          if (rating != null && rating.isNotEmpty) ...[
            const SizedBox(height: 12),
            _metadataRow(context, '年龄分级', rating),
          ],
          if (_entry.releaseDate case final date? when date.isNotEmpty) ...[
            const SizedBox(height: 4),
            _metadataRow(context, '发售日期', date),
          ],
          if (_entry.duration case final duration?
              when duration > Duration.zero)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.schedule,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text('总时长：${_formatAudioPosition(duration)}'),
                ],
              ),
            ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('标签', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final tag in tags)
                  Chip(
                    label: Text(tag, maxLines: 1),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                  ),
              ],
            ),
          ],
          if (categories.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('分类', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final category in categories)
                  Chip(
                    label: Text(category, maxLines: 1),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                  ),
              ],
            ),
          ],
          if (_showingCachedDetail)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '缓存详情',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  Widget _detailActionBar(
    BuildContext context,
    bool isHls, {
    required bool showPlay,
    required bool showDownload,
  }) {
    final colors = Theme.of(context).colorScheme;
    final background = colors.surfaceContainerHighest.withValues(alpha: 0.72);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: DecoratedBox(
        key: const ValueKey('japanese-asmr-detail-action-bar'),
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
              if (showPlay)
                Expanded(
                  child: _detailAction(
                    context,
                    icon: Icons.play_arrow,
                    label: _audioPlayBusy ? '准备中' : '播放',
                    onTap: _audioPlayBusy ? null : _playAudio,
                    accent: true,
                    busy: _audioPlayBusy,
                  ),
                ),
              if (showDownload)
                Expanded(
                  child: _detailAction(
                    context,
                    icon: Icons.download_outlined,
                    label: _audioDownloadBusy
                        ? '准备中'
                        : isHls
                        ? '缓存音频'
                        : '下载音频',
                    onTap: _audioDownloadBusy ? null : _downloadAudio,
                    busy: _audioDownloadBusy,
                  ),
                ),
              Expanded(
                child: _detailAction(
                  context,
                  icon: Icons.open_in_browser,
                  label: '打开网页',
                  onTap: _openSourcePage,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metadataRow(BuildContext context, String label, String value) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 74, child: Text(label)),
      Expanded(child: Text(value)),
    ],
  );

  Widget _detailAction(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool accent = false,
    bool busy = false,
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
              if (busy)
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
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

  Widget _statusCard(BuildContext context, String error) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        color: colors.surfaceContainerLow.withValues(alpha: 0.82),
        child: ListTile(
          title: Text(error),
          trailing: TextButton.icon(
            onPressed: () => _load(),
            icon: const Icon(Icons.refresh),
            label: const Text('重试'),
          ),
        ),
      ),
    );
  }

  Widget _localWorkAction(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        onPressed: _openingLocalWork ? null : _openLocalWork,
        icon: const Icon(Icons.library_music_outlined),
        label: const Text('打开本地作品'),
      ),
    ),
  );

  Widget _detailContent(
    BuildContext context, {
    required String? audioUrl,
    required String? displayDescription,
    required String? description,
    required List<JapaneseAsmrDescriptionPart> descriptionParts,
    required List<String> descriptionImages,
  }) {
    final hasDescription =
        (displayDescription?.isNotEmpty ?? false) ||
        descriptionImages.isNotEmpty;
    final showChapters =
        audioUrl != null && widget.onPlay != null && _entry.chapters.isNotEmpty;
    if (!showChapters && !hasDescription) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Card(
        color: colors.surfaceContainerLow.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showChapters) ...[
                Text('章节', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                for (final chapter in _entry.chapters)
                  ListTile(
                    key: ValueKey(
                      'japanese-asmr-chapter-${_entry.postId}-${chapter.start.inMilliseconds}',
                    ),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    enabled: !_audioPlayBusy,
                    leading: const Icon(Icons.play_circle_outline),
                    title: Text(
                      chapter.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(_formatAudioPosition(chapter.start)),
                    onTap: _audioPlayBusy
                        ? null
                        : () => _playAudio(initialPosition: chapter.start),
                  ),
              ],
              if (hasDescription) ...[
                if (showChapters) const Divider(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '作品简介',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if ((description?.isNotEmpty ?? false) &&
                        _translation != null &&
                        _showTranslation)
                      IconButton(
                        tooltip: '显示原文',
                        onPressed: () =>
                            setState(() => _showTranslation = false),
                        icon: const Icon(Icons.translate),
                      )
                    else if ((description?.isNotEmpty ?? false) &&
                        _translation != null)
                      IconButton(
                        tooltip: '显示译文',
                        onPressed: () =>
                            setState(() => _showTranslation = true),
                        icon: const Icon(Icons.translate),
                      )
                    else if ((description?.isNotEmpty ?? false) &&
                        _translationService(context) != null)
                      IconButton(
                        tooltip: _translationLoading ? '正在翻译' : '翻译简介',
                        onPressed: _translationLoading
                            ? null
                            : _translateDescription,
                        icon: _translationLoading
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.g_translate_outlined),
                      ),
                  ],
                ),
                if (descriptionParts.isNotEmpty && !_showTranslation)
                  for (var index = 0; index < descriptionParts.length; index++)
                    _descriptionPart(
                      context,
                      descriptionParts[index],
                      index: index,
                    )
                else ...[
                  if (displayDescription case final text? when text.isNotEmpty)
                    Text(text),
                  for (var index = 0; index < descriptionImages.length; index++)
                    _descriptionImage(descriptionImages[index], index: index),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _descriptionPart(
    BuildContext context,
    JapaneseAsmrDescriptionPart part, {
    required int index,
  }) {
    if (part.text case final text?) return Text(text);
    if (part.imageUrl case final imageUrl?) {
      return _descriptionImage(imageUrl, index: index);
    }
    return const SizedBox.shrink();
  }

  Widget _descriptionImage(String url, {required int index}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CachedCoverImage(
        key: ValueKey('japanese-asmr-description-image-$index'),
        url: url,
        sourceKey: japaneseAsmrSourceKey,
        fit: BoxFit.contain,
        decodeWidth: 1200,
        fallbackAspectRatio: 16 / 9,
      ),
    ),
  );

  Widget _recommendationsSection(BuildContext context) {
    final randomPost = _entry.randomPost;
    final featuredPosts = _entry.featuredPosts;
    final moreLikeThis = _entry.moreLikeThis;
    if (randomPost == null && featuredPosts.isEmpty && moreLikeThis.isEmpty) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Card(
        key: const ValueKey('japanese-asmr-recommendations'),
        color: colors.surfaceContainerLow.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (randomPost != null) ...[
                Text(
                  'Random post',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Center(
                  child: _relatedCover(randomPost, width: 190, height: 142),
                ),
              ],
              if (featuredPosts.isNotEmpty) ...[
                if (randomPost != null) const Divider(height: 24),
                Text(
                  'Featured Posts',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 142,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: featuredPosts.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) => _relatedCover(
                      featuredPosts[index],
                      width: 190,
                      height: 142,
                    ),
                  ),
                ),
              ],
              if (moreLikeThis.isNotEmpty) ...[
                if (randomPost != null || featuredPosts.isNotEmpty)
                  const Divider(height: 24),
                Text(
                  'More Like This',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                for (final post in moreLikeThis)
                  ListTile(
                    key: ValueKey('japanese-asmr-related-${post.postId}'),
                    contentPadding: EdgeInsets.zero,
                    leading: _relatedCover(post, width: 72, height: 72),
                    title: Text(
                      post.title?.isNotEmpty == true ? post.title! : '未命名作品',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: post.updatedAt == null || post.updatedAt!.isEmpty
                        ? null
                        : Text('更新：${post.updatedAt}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _openRelatedPost(post),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _relatedCover(
    JapaneseAsmrRelatedPost post, {
    required double width,
    required double height,
  }) => Semantics(
    button: true,
    label: post.title?.isNotEmpty == true ? post.title : '打开推荐作品',
    child: InkWell(
      key: ValueKey('japanese-asmr-related-cover-${post.postId}'),
      onTap: () => _openRelatedPost(post),
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: CachedCoverImage(
            url: post.coverUrl,
            sourceKey: japaneseAsmrSourceKey,
            fit: BoxFit.cover,
            decodeWidth: 512,
            fallbackAspectRatio: width / height,
          ),
        ),
      ),
    ),
  );

  Future<void> _openRelatedPost(JapaneseAsmrRelatedPost post) =>
      openJapaneseAsmrPage(
        context,
        japaneseAsmrHomeUri.replace(pathSegments: [post.postId, '']),
        launch: widget.openInBrowser ?? openJapaneseAsmrInBrowser,
      );

  Widget _commentsSection(BuildContext context) {
    if (_entry.comments.isEmpty &&
        _entry.commentCount == null &&
        widget.onSubmitComment == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final count = _entry.commentCount ?? _entry.comments.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Card(
        key: const ValueKey('japanese-asmr-comments'),
        color: colors.surfaceContainerLow.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '评论（$count）',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (widget.onSubmitComment != null) ...[
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('japanese-asmr-comment-input'),
                  controller: _commentController,
                  minLines: 3,
                  maxLines: 7,
                  maxLength: 5000,
                  enabled: !_commentSubmissionBusy,
                  textInputAction: TextInputAction.newline,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '发表评论',
                    hintText: '评论会按站点规则审核后发布',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                TextField(
                  key: const ValueKey('japanese-asmr-comment-author'),
                  controller: _commentAuthorController,
                  maxLength: 50,
                  enabled: !_commentSubmissionBusy,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: '署名（可选）',
                    border: OutlineInputBorder(),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    key: const ValueKey('japanese-asmr-submit-comment'),
                    onPressed:
                        _commentSubmissionBusy ||
                            _commentController.text.trim().isEmpty
                        ? null
                        : _submitComment,
                    icon: _commentSubmissionBusy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_outlined),
                    label: Text(_commentSubmissionBusy ? '正在提交' : '发表评论'),
                  ),
                ),
                if (_commentSubmissionStatus case final status?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      status,
                      key: const ValueKey('japanese-asmr-comment-status'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: status.startsWith('评论已提交')
                            ? colors.primary
                            : colors.error,
                      ),
                    ),
                  ),
                const Divider(height: 24),
              ],
              if (_entry.comments.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text('暂无评论'),
                )
              else
                for (
                  var index = 0;
                  index < _entry.comments.length;
                  index++
                ) ...[
                  if (index > 0) const Divider(height: 20),
                  Padding(
                    padding: EdgeInsets.only(
                      top: 10,
                      left: _entry.comments[index].depth.clamp(0, 4) * 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _entry.comments[index].author,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (_entry.comments[index].publishedAt
                                case final date? when date.isNotEmpty)
                              Text(
                                date,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(_entry.comments[index].content),
                      ],
                    ),
                  ),
                ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatAudioPosition(Duration position) {
    final hours = position.inHours;
    final minutes = position.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = position.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  List<String> _uniqueCategoryLabels(Iterable<JapaneseAsmrTag> categories) {
    final labels = <String>[];
    final seenSlugs = <String>{};
    final seenLabels = <String>{};
    for (final category in categories) {
      final slug = japaneseAsmrTagSlugKey(category.slug);
      final label = category.label.trim();
      if (slug.isEmpty ||
          label.isEmpty ||
          !seenSlugs.add(slug) ||
          !seenLabels.add(label.toLowerCase())) {
        continue;
      }
      labels.add(label);
    }
    return labels;
  }
}
