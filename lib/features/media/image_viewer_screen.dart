import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../data/local/disk_image_cache.dart';
import '../../domain/track_node.dart';
import 'image_ocr_service.dart';
import 'external_file_export_service.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/translation_service_scope.dart';

class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.track,
    this.sourceKey,
    this.headers = const {},
    this.playback,
    this.imageCache,
    this.imageOcr,
    this.imageSizeResolver,
    this.developerLogs,
  });

  final TrackNode track;
  final String? sourceKey;
  final Map<String, String> headers;
  final PlaybackController? playback;
  final DiskImageCache? imageCache;
  final ImageOcrService? imageOcr;
  final Future<Size> Function(File file)? imageSizeResolver;
  final DeveloperLogService? developerLogs;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  final TransformationController _transformation = TransformationController();
  Size _viewportSize = Size.zero;
  Offset? _doubleTapPosition;
  int _imageRevision = 0;
  late Future<File?> _imageFile;
  List<ImageOcrBlock> _translatedBlocks = const [];
  Map<String, String> _translatedTextByOriginal = const {};
  Size? _sourceImageSize;
  bool _showTranslatedImage = false;
  bool _translationInProgress = false;

  ImageOcrService get _imageOcr => widget.imageOcr ?? imageOcrService;

  @override
  void initState() {
    super.initState();
    _imageFile = _loadImage();
  }

  @override
  void didUpdateWidget(covariant ImageViewerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.streamUrl != widget.track.streamUrl ||
        oldWidget.track.downloadUrl != widget.track.downloadUrl ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.headers.toString() != widget.headers.toString()) {
      _imageFile = _loadImage();
      _translatedBlocks = const [];
      _translatedTextByOriginal = const {};
      _sourceImageSize = null;
      _showTranslatedImage = false;
    }
  }

  Future<File?> _loadImage() async {
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    final uri = Uri.tryParse(rawUrl ?? '');
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      _recordLog('图片预览地址无效', level: DeveloperLogLevel.warning);
      return null;
    }
    final stopwatch = Stopwatch()..start();
    try {
      final file = await (widget.imageCache ?? DiskImageCache.instance).getFile(
        uri,
        sourceKey: widget.sourceKey,
        headers: widget.headers,
      );
      _recordLog(
        '图片预览加载完成 source=${widget.sourceKey ?? 'unknown'} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return file;
    } catch (error, stackTrace) {
      _recordLog(
        '图片预览加载失败 source=${widget.sourceKey ?? 'unknown'} '
        'errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void _recordLog(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final logs = widget.developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(
            '媒体图片 track=${widget.track.trackKey} $message',
            level: level,
            error: error,
            stackTrace: stackTrace,
          )
          .catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _transformation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    final uri = Uri.tryParse(rawUrl ?? '');
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.track.title),
        actions: [
          _translationAction(context),
          PopupMenuButton<String>(
            key: const ValueKey('image-export-menu'),
            tooltip: '导出图片',
            onSelected: (value) {
              switch (value) {
                case 'gallery':
                  unawaited(_saveToGallery());
                case 'directory':
                  unawaited(_exportToDirectory());
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(value: 'gallery', child: Text('保存到相册')),
              PopupMenuItem<String>(value: 'directory', child: Text('导出到指定目录')),
            ],
          ),
        ],
      ),
      body: Padding(
        padding: EdgeInsets.only(
          bottom:
              miniPlayerInset(widget.playback) +
              MediaQuery.paddingOf(context).bottom,
        ),
        child: uri == null || !uri.hasScheme || !uri.hasAuthority
            ? const Center(child: Text('图片地址无效'))
            : LayoutBuilder(
                builder: (context, constraints) {
                  _viewportSize = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  return GestureDetector(
                    onDoubleTapDown: (details) =>
                        _doubleTapPosition = details.localPosition,
                    onDoubleTap: _toggleDoubleTapZoom,
                    child: InteractiveViewer(
                      key: const ValueKey('image-interactive-viewer'),
                      transformationController: _transformation,
                      constrained: true,
                      minScale: 1,
                      maxScale: 8,
                      boundaryMargin: const EdgeInsets.all(80),
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox(
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        child: FutureBuilder<File?>(
                          key: ValueKey('image-request-$_imageRevision'),
                          future: _imageFile,
                          builder: (context, snapshot) {
                            final file = snapshot.data;
                            if (snapshot.hasError ||
                                (snapshot.connectionState ==
                                        ConnectionState.done &&
                                    file == null)) {
                              return _imageError();
                            }
                            if (file == null) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(
                                  file,
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.high,
                                  errorBuilder: (_, _, _) => _imageError(),
                                ),
                                if (_showTranslatedImage)
                                  ..._buildTranslationOverlays(
                                    Size(
                                      constraints.maxWidth,
                                      constraints.maxHeight,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }

  void _reset() {
    _transformation.value = Matrix4.identity();
  }

  Widget _imageError() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.broken_image_outlined, size: 44),
        const SizedBox(height: 8),
        const Text('图片加载失败'),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () => setState(() {
            _imageRevision++;
            _imageFile = _loadImage();
            _translatedBlocks = const [];
            _translatedTextByOriginal = const {};
            _sourceImageSize = null;
            _showTranslatedImage = false;
          }),
          icon: const Icon(Icons.refresh),
          label: const Text('重新加载'),
        ),
      ],
    ),
  );

  Widget _translationAction(BuildContext context) {
    final service = TranslationServiceScope.maybeOf(context);
    final hasTranslation = _translatedTextByOriginal.isNotEmpty;
    final tooltip = _translationInProgress
        ? '正在翻译图片文字'
        : hasTranslation
        ? (_showTranslatedImage ? '显示原图文字' : '显示图片译文')
        : '翻译图片文字';
    return IconButton(
      key: const ValueKey('image-translate'),
      tooltip: tooltip,
      onPressed: _translationInProgress
          ? null
          : hasTranslation
          ? () => setState(() => _showTranslatedImage = !_showTranslatedImage)
          : service == null
          ? null
          : _translateImageText,
      icon: _translationInProgress
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              hasTranslation
                  ? Icons.translate_rounded
                  : Icons.g_translate_outlined,
            ),
    );
  }

  Future<void> _saveToGallery() async {
    final stopwatch = Stopwatch()..start();
    _recordLog('图片保存到相册开始');
    try {
      final file = await _imageFile;
      if (file == null) throw const FormatException('图片尚未加载完成');
      final bytes = await file.readAsBytes();
      final fileName = _exportFileName(file);
      final uri = await externalFileExportService.saveImageToGallery(
        fileName: fileName,
        mimeType: _mimeTypeFor(fileName),
        bytes: bytes,
      );
      _recordLog(
        '图片保存到相册完成 fileName=$fileName '
        'bytes=${bytes.length} elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      if (!mounted) return;
      _showMessage(uri == null ? '图片未保存到相册' : '图片已保存到相册');
    } catch (error, stackTrace) {
      _recordLog(
        '图片保存到相册失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      _showMessage('保存到相册失败：$error');
    }
  }

  Future<void> _exportToDirectory() async {
    final stopwatch = Stopwatch()..start();
    _recordLog('图片导出到指定目录开始');
    try {
      final file = await _imageFile;
      if (file == null) throw const FormatException('图片尚未加载完成');
      final uri = await externalFileExportService.copyFile(file);
      _recordLog('图片导出到指定目录完成 elapsedMs=${stopwatch.elapsedMilliseconds}');
      if (!mounted) return;
      _showMessage(uri == null ? '未导出图片' : '图片已导出到指定目录');
    } catch (error, stackTrace) {
      _recordLog(
        '图片导出到指定目录失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      _showMessage('导出图片失败：$error');
    }
  }

  String _exportFileName(File file) {
    final sourceName = file.uri.pathSegments.isEmpty
        ? ''
        : file.uri.pathSegments.last;
    if (sourceName.isNotEmpty && sourceName.contains('.')) return sourceName;
    final title = widget.track.title.trim();
    return title.isEmpty ? 'image.jpg' : '$title.jpg';
  }

  String _mimeTypeFor(String fileName) {
    final extension = fileName.split('.').last.toLowerCase();
    return switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'bmp' => 'image/bmp',
      'avif' => 'image/avif',
      _ => 'image/jpeg',
    };
  }

  Future<void> _translateImageText() async {
    final translationService = TranslationServiceScope.maybeOf(context);
    if (translationService == null || _translationInProgress) return;
    final stopwatch = Stopwatch()..start();
    _recordLog('图片文字翻译开始');
    setState(() => _translationInProgress = true);
    try {
      final ocrStatus = await _imageOcr.status();
      if (!ocrStatus.supported) {
        _showMessage('当前设备不支持日文图片 OCR');
        return;
      }
      if (!ocrStatus.available) {
        _showMessage('请先在设置中下载日文图片 OCR 模型');
        return;
      }
      final imageFile = await _imageFile;
      if (imageFile == null) {
        _showMessage('图片尚未加载完成');
        return;
      }
      final sourceSize = await _readImageSize(imageFile);
      final recognizedBlocks = await _imageOcr.recognize(imageFile);
      final japaneseBlocks = recognizedBlocks
          .where((block) => _containsJapaneseImageText(block.text))
          .toList(growable: false);
      if (japaneseBlocks.isEmpty) {
        _showMessage('图片中没有识别到日文文字');
        return;
      }

      // OCR can return the same label more than once. Translate each distinct
      // line once, while keeping every original box available for the overlay.
      final distinctTexts = japaneseBlocks
          .map((block) => block.text.trim())
          .where((text) => text.isNotEmpty)
          .toSet()
          .toList(growable: false);
      final translatedTextByOriginal = <String, String>{};
      const batchSize = 4;
      for (var offset = 0; offset < distinctTexts.length; offset += batchSize) {
        final batch = distinctTexts.skip(offset).take(batchSize).toList();
        final translated = await Future.wait(
          batch.map(
            (text) => translationService.translate(text, sourceLanguage: 'ja'),
          ),
        );
        for (var index = 0; index < batch.length; index++) {
          translatedTextByOriginal[batch[index]] = translated[index].trim();
        }
      }
      final hasVisibleTranslation = translatedTextByOriginal.entries.any(
        (entry) => entry.value.isNotEmpty && entry.value != entry.key,
      );
      if (!hasVisibleTranslation) {
        _showMessage('没有获得可显示的译文');
        return;
      }
      if (!mounted) return;
      setState(() {
        _sourceImageSize = sourceSize;
        _translatedBlocks = japaneseBlocks;
        _translatedTextByOriginal = translatedTextByOriginal;
        _showTranslatedImage = true;
      });
      _recordLog(
        '图片文字翻译完成 blocks=${japaneseBlocks.length} '
        'distinct=${distinctTexts.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
    } catch (error, stackTrace) {
      _recordLog(
        '图片文字翻译失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage('图片文字翻译失败：$error');
    } finally {
      if (mounted) setState(() => _translationInProgress = false);
    }
  }

  Future<Size> _readImageSize(File file) async {
    final resolver = widget.imageSizeResolver;
    if (resolver != null) return resolver(file);
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    final codec = await ui.instantiateImageCodecFromBuffer(buffer);
    try {
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      return size;
    } finally {
      codec.dispose();
      buffer.dispose();
    }
  }

  List<Widget> _buildTranslationOverlays(Size viewportSize) {
    final sourceSize = _sourceImageSize;
    if (sourceSize == null ||
        sourceSize.isEmpty ||
        viewportSize.isEmpty ||
        _translatedBlocks.isEmpty) {
      return const [];
    }
    final scale = math.min(
      viewportSize.width / sourceSize.width,
      viewportSize.height / sourceSize.height,
    );
    final renderedWidth = sourceSize.width * scale;
    final renderedHeight = sourceSize.height * scale;
    final imageLeft = (viewportSize.width - renderedWidth) / 2;
    final imageTop = (viewportSize.height - renderedHeight) / 2;
    final overlays = <Widget>[];
    for (var index = 0; index < _translatedBlocks.length; index++) {
      final block = _translatedBlocks[index];
      final translated = _translatedTextByOriginal[block.text.trim()];
      if (translated == null ||
          translated.isEmpty ||
          translated == block.text.trim()) {
        continue;
      }
      final left = imageLeft + block.left * scale;
      final top = imageTop + block.top * scale;
      final width = block.width * scale;
      final height = block.height * scale;
      if (width <= 0 || height <= 0) continue;
      overlays.add(
        Positioned(
          key: ValueKey('image-translation-overlay-$index'),
          left: left,
          top: top,
          width: width,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xE6000000),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  translated,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return overlays;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  bool _containsJapaneseImageText(String text) =>
      RegExp(r'[\u3040-\u30ff\u31f0-\u31ff\u3400-\u4dbf\u4e00-\u9fff]')
          .hasMatch(text);

  void _toggleDoubleTapZoom() {
    final current = _transformation.value.getMaxScaleOnAxis();
    if (current > 1.05) {
      _reset();
      return;
    }
    final point =
        _doubleTapPosition ??
        Offset(_viewportSize.width / 2, _viewportSize.height / 2);
    _transformation.value = Matrix4.identity()
      ..translateByDouble(point.dx, point.dy, 0, 1)
      ..scaleByDouble(2.5, 2.5, 1, 1)
      ..translateByDouble(-point.dx, -point.dy, 0, 1);
  }
}
