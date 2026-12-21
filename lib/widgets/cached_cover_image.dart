import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/local/disk_image_cache.dart';

/// Disk-cached cover art with a bounded decoded size for catalog scrolling.
class CachedCoverImage extends StatefulWidget {
  const CachedCoverImage({
    super.key,
    required this.url,
    this.sourceKey,
    this.headers = const {},
    this.fit = BoxFit.cover,
    this.decodeWidth = 512,
    this.fallbackAspectRatio = 1,
  });

  final String? url;
  final String? sourceKey;
  final Map<String, String> headers;
  final BoxFit fit;
  final int decodeWidth;
  final double fallbackAspectRatio;

  @override
  State<CachedCoverImage> createState() => _CachedCoverImageState();
}

class _CachedCoverImageState extends State<CachedCoverImage> {
  Future<File?>? _file;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.headers.toString() != widget.headers.toString()) {
      _load();
    }
  }

  void _load() {
    final raw = widget.url?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      _file = null;
      return;
    }
    _file = DiskImageCache.instance.getFile(
      uri,
      sourceKey: widget.sourceKey,
      headers: widget.headers,
    );
  }

  @override
  Widget build(BuildContext context) {
    final future = _file;
    return AspectRatio(
      // Keep masonry geometry stable while the network image arrives.
      // The asset is only a visual fallback; the caller still owns the ratio.
      aspectRatio: widget.fallbackAspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _placeholder(context),
          if (future != null)
            FutureBuilder<File?>(
              future: future,
              builder: (context, snapshot) {
                final file = snapshot.data;
                if (file == null || snapshot.hasError) {
                  return const SizedBox.shrink();
                }
                return Image.file(
                  file,
                  fit: widget.fit,
                  cacheWidth: widget.decodeWidth,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Image.asset(
        'assets/cover_placeholder_thumb.jpg',
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => Center(
          child: Icon(
            Icons.headphones_rounded,
            size: 36,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
