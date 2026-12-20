import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../domain/media_kind.dart';

/// Disk-cached cover art with a bounded decoded size for catalog scrolling.
class CachedCoverImage extends StatefulWidget {
  const CachedCoverImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.decodeWidth = 512,
    this.fallbackAspectRatio = 1,
  });

  final String? url;
  final BoxFit fit;
  final int decodeWidth;
  final double fallbackAspectRatio;

  static final CacheManager _cache = CacheManager(
    Config(
      'asmr-client-cover-art',
      stalePeriod: const Duration(days: 30),
      maxNrOfCacheObjects: 400,
    ),
  );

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
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final raw = widget.url?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      _file = null;
      return;
    }
    _file = CachedCoverImage._cache.getSingleFile(
      uri.toString(),
      headers: mediaRequestHeaders(uri),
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
