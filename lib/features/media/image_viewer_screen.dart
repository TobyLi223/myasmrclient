import 'package:material_ui/material_ui.dart';

import '../../domain/media_kind.dart';
import '../../domain/track_node.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';

class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.track,
    this.headers = const {},
    this.playback,
  });

  final TrackNode track;
  final Map<String, String> headers;
  final PlaybackController? playback;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  final TransformationController _transformation = TransformationController();
  Size _viewportSize = Size.zero;
  Offset? _doubleTapPosition;
  int _imageRevision = 0;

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
        padding: EdgeInsets.only(bottom: miniPlayerInset(widget.playback)),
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
                        child: Image.network(
                          key: ValueKey('image-$_imageRevision'),
                          uri.toString(),
                          headers: {
                            ...mediaRequestHeaders(uri),
                            ...widget.headers,
                          },
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                          loadingBuilder: (context, child, progress) =>
                              progress == null
                              ? child
                              : const Center(
                                  child: CircularProgressIndicator(),
                                ),
                          errorBuilder: (_, _, _) => Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.broken_image_outlined,
                                  size: 44,
                                ),
                                const SizedBox(height: 8),
                                const Text('图片加载失败'),
                                const SizedBox(height: 8),
                                FilledButton.tonalIcon(
                                  onPressed: () =>
                                      setState(() => _imageRevision++),
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('重新加载'),
                                ),
                              ],
                            ),
                          ),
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
