import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/local/disk_image_cache.dart';
import '../domain/media_kind.dart';

final Map<String, File> _recentCoverFiles = {};

typedef CoverImageHeadersLoader = Future<Map<String, String>> Function(
  String sourceKey,
  Uri uri,
);

/// Disk-cached cover art with a bounded decoded size for catalog scrolling.
class CachedCoverImage extends StatefulWidget {
  const CachedCoverImage({
    super.key,
    required this.url,
    this.cachedBytes,
    this.sourceKey,
    this.headers = const {},
    this.headersLoader,
    this.cache,
    this.onFileLoaded,
    this.fit = BoxFit.cover,
    this.decodeWidth = 512,
    this.fallbackAspectRatio = 1,
  });

  final String? url;
  final Uint8List? cachedBytes;
  final String? sourceKey;
  final Map<String, String> headers;
  final CoverImageHeadersLoader? headersLoader;
  final DiskImageCache? cache;
  final ValueChanged<File>? onFileLoaded;
  final BoxFit fit;
  final int decodeWidth;
  final double fallbackAspectRatio;

  @override
  State<CachedCoverImage> createState() => _CachedCoverImageState();
}

class _CachedCoverImageState extends State<CachedCoverImage> {
  Future<File?>? _file;
  File? _displayFile;
  String? _displayFileKey;
  String? _displayUrl;
  File? _reportedFile;
  var _cachedBytesFailed = false;
  var _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.cachedBytes != widget.cachedBytes ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.headersLoader != widget.headersLoader ||
        oldWidget.cache != widget.cache ||
        oldWidget.headers.toString() != widget.headers.toString()) {
      _reportedFile = null;
      _cachedBytesFailed = false;
      _load();
    }
  }

  void _load({bool ignoreCachedBytes = false}) {
    final generation = ++_loadGeneration;
    final raw = widget.url?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      _file = null;
      _displayFile = null;
      _displayFileKey = null;
      _displayUrl = null;
      return;
    }
    final hasCachedBytes =
        !ignoreCachedBytes &&
        !_cachedBytesFailed &&
        (widget.cachedBytes?.isNotEmpty ?? false);
    // Keep the last decoded frame while the same URL switches from a disk
    // request to hydrated bytes. Hydration may also replace a full-size URL
    // with a thumbnail URL; the supplied bytes are the authoritative next
    // frame, so keep the old frame underneath until they decode.
    if (_displayUrl != null && _displayUrl != raw && !hasCachedBytes) {
      _displayFile = null;
      _displayFileKey = null;
    }
    _displayUrl = raw;
    if (hasCachedBytes) {
      _file = null;
      return;
    }
    if (widget.headersLoader == null) {
      final requestHeaders = imageRequestHeaders(
        uri,
        sourceKey: widget.sourceKey,
        suppliedHeaders: widget.headers,
      );
      final key = _fileCacheKey(uri, requestHeaders);
      final retainedFile = _recentCoverFiles[key];
      if (retainedFile != null) {
        _displayFile = retainedFile;
        _displayFileKey = key;
        _displayUrl = raw;
        _file = null;
        return;
      }
      if (_displayFileKey != key) {
        _displayFile = null;
        _displayFileKey = null;
      }
    }
    _file = _loadFile(uri, generation: generation);
  }

  Future<File?> _loadFile(Uri uri, {required int generation}) async {
    // Capture request inputs before awaiting the header provider. The widget
    // may be rebuilt for another source while this request is in flight.
    final headersLoader = widget.headersLoader;
    final sourceKey = widget.sourceKey ?? '';
    final suppliedHeaders = Map<String, String>.from(widget.headers);
    final cache = widget.cache ?? DiskImageCache.instance;
    final extraHeaders =
        await headersLoader?.call(sourceKey, uri) ?? const <String, String>{};
    if (generation != _loadGeneration) return null;
    final headers = {...suppliedHeaders, ...extraHeaders};
    final requestHeaders = imageRequestHeaders(
      uri,
      sourceKey: sourceKey,
      suppliedHeaders: headers,
    );
    final key = _fileCacheKey(uri, requestHeaders, cache: cache);
    final retainedFile = _recentCoverFiles.remove(key);
    if (retainedFile != null) {
      _recentCoverFiles[key] = retainedFile;
      return retainedFile;
    }
    final file = await cache.getFile(
      uri,
      sourceKey: sourceKey,
      headers: headers,
    );
    if (generation != _loadGeneration) return null;
    _recentCoverFiles.remove(key);
    _recentCoverFiles[key] = file;
    if (_recentCoverFiles.length > 128) {
      _recentCoverFiles.remove(_recentCoverFiles.keys.first);
    }
    return file;
  }

  String _fileCacheKey(
    Uri uri,
    Map<String, String> requestHeaders, {
    DiskImageCache? cache,
  }) {
    final headers = requestHeaders.entries.toList()
      ..sort((first, second) => first.key.compareTo(second.key));
    return [
      identityHashCode(cache ?? widget.cache ?? DiskImageCache.instance),
      uri.toString(),
      for (final header in headers) '${header.key}:${header.value}',
    ].join('|');
  }

  @override
  Widget build(BuildContext context) {
    final future = _file;
    final loadGeneration = _loadGeneration;
    return AspectRatio(
      // Keep masonry geometry stable while the network image arrives.
      // The asset is only a visual fallback; the caller still owns the ratio.
      aspectRatio: widget.fallbackAspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _placeholder(context),
          if (widget.cachedBytes case final bytes?
              when bytes.isNotEmpty && !_cachedBytesFailed) ...[
            if (_displayFile != null) _fileImage(_displayFile!),
            Image.memory(
              bytes,
              fit: widget.fit,
              cacheWidth: widget.decodeWidth,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) {
                if (!_cachedBytesFailed) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _cachedBytesFailed) return;
                    setState(() {
                      _cachedBytesFailed = true;
                      _load(ignoreCachedBytes: true);
                    });
                  });
                }
                return const SizedBox.shrink();
              },
            ),
          ] else if (future != null)
            FutureBuilder<File?>(
              future: future,
              builder: (context, snapshot) {
                final file = snapshot.data;
                if (snapshot.connectionState == ConnectionState.done &&
                    file != null &&
                    !snapshot.hasError &&
                    identical(future, _file) &&
                    loadGeneration == _loadGeneration) {
                  _displayFile = file;
                  _displayUrl = widget.url?.trim();
                  final uri = Uri.tryParse(widget.url?.trim() ?? '');
                  if (uri != null && widget.headersLoader == null) {
                    _displayFileKey = _fileCacheKey(
                      uri,
                      imageRequestHeaders(
                        uri,
                        sourceKey: widget.sourceKey,
                        suppliedHeaders: widget.headers,
                      ),
                    );
                  }
                  _reportFile(file);
                  return _fileImage(file);
                }
                if (!identical(future, _file) ||
                    loadGeneration != _loadGeneration) {
                  final retainedFile = _displayFile;
                  return retainedFile == null
                      ? const SizedBox.shrink()
                      : _fileImage(retainedFile);
                }
                final retainedFile = _displayFile;
                if (retainedFile != null) return _fileImage(retainedFile);
                if (snapshot.hasError) {
                  return const SizedBox.shrink();
                }
                return const SizedBox.shrink();
              },
            ),
          if (future == null &&
              _displayFile != null &&
              ((widget.cachedBytes?.isEmpty ?? true) || _cachedBytesFailed))
            _fileImage(_displayFile!),
        ],
      ),
    );
  }

  Widget _fileImage(File file) {
    _reportFile(file);
    return Image.file(
      file,
      fit: widget.fit,
      cacheWidth: widget.decodeWidth,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  void _reportFile(File file) {
    if (identical(file, _reportedFile)) return;
    _reportedFile = file;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(file, _reportedFile) &&
          widget.onFileLoaded != null) {
        widget.onFileLoaded!(file);
      }
    });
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
