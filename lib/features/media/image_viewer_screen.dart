import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/local/disk_image_cache.dart';
import '../../domain/track_node.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';

class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.track,
    this.sourceKey,
    this.headers = const {},
    this.playback,
    this.imageCache,
  });

  final TrackNode track;
  final String? sourceKey;
  final Map<String, String> headers;
  final PlaybackController? playback;
  final DiskImageCache? imageCache;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  final TransformationController _transformation = TransformationController();
  Size _viewportSize = Size.zero;
  Offset? _doubleTapPosition;
  int _imageRevision = 0;
  late Future<File?> _imageFile;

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
    }
  }

  Future<File?> _loadImage() async {
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    final uri = Uri.tryParse(rawUrl ?? '');
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    return (widget.imageCache ?? DiskImageCache.instance).getFile(
      uri,
      sourceKey: widget.sourceKey,
      headers: widget.headers,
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
          IconButton(
            tooltip: '缩小',
            icon: const Icon(Icons.remove),
            onPressed: () => _zoomBy(0.8),
          ),
          IconButton(
            tooltip: '放大',
            icon: const Icon(Icons.add),
            onPressed: () => _zoomBy(1.25),
          ),
          IconButton(
            tooltip: '重置缩放',
            icon: const Icon(Icons.fit_screen_outlined),
            onPressed: _reset,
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
                            return Image.file(
                              file,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.high,
                              errorBuilder: (_, _, _) => _imageError(),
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
          }),
          icon: const Icon(Icons.refresh),
          label: const Text('重新加载'),
        ),
      ],
    ),
  );

  void _zoomBy(double factor) {
    final current = _transformation.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(1.0, 8.0);
    final center = Offset(_viewportSize.width / 2, _viewportSize.height / 2);
    _transformation.value = _transformation.value.clone()
      ..translate(center.dx, center.dy)
      ..scale(target / current)
      ..translate(-center.dx, -center.dy);
  }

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
      ..translate(point.dx, point.dy)
      ..scale(2.5)
      ..translate(-point.dx, -point.dy);
  }
}
