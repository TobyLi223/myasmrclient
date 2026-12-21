import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../data/remote/api_http_client.dart';
import '../../domain/text_content.dart';
import '../../domain/media_kind.dart';
import '../../domain/track_node.dart';
import 'media_file_service.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';

class TextDocumentViewerScreen extends StatefulWidget {
  const TextDocumentViewerScreen({
    super.key,
    required this.track,
    this.client,
    this.headers = const {},
    this.playback,
    this.connectSendTimeout = defaultApiConnectSendTimeout,
    this.receiveTimeout = defaultApiReceiveTimeout,
  });

  final TrackNode track;
  final http.Client? client;
  final Map<String, String> headers;
  final PlaybackController? playback;
  final Duration connectSendTimeout;
  final Duration receiveTimeout;

  @override
  State<TextDocumentViewerScreen> createState() =>
      _TextDocumentViewerScreenState();
}

class _TextDocumentViewerScreenState extends State<TextDocumentViewerScreen> {
  late Future<String> _content;

  @override
  void initState() {
    super.initState();
    _content = _load();
  }

  Future<String> _load() async {
    const maxBytes = 8 * 1024 * 1024;
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    if (rawUrl == null) throw const FormatException('没有可读取的文件地址');
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('文件地址无效');
    }
    if (uri.scheme.toLowerCase() == 'file') {
      final bytes = await File.fromUri(uri).readAsBytes();
      if (bytes.length > maxBytes) {
        throw const FormatException('文档超过 8 MB，暂不支持直接预览');
      }
      return _decodeContent(
        bytes,
        fileName: uri.pathSegments.isEmpty ? null : uri.pathSegments.last,
      );
    }
    if (!uri.hasAuthority ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      throw const FormatException('文件地址无效');
    }
    final client = widget.client ?? http.Client();
    final ownsClient = widget.client == null;
    final timeoutClient = ApiTimeoutClient(
      client,
      connectSendTimeout: widget.connectSendTimeout,
      receiveTimeout: widget.receiveTimeout,
    );
    try {
      return await _loadRemoteDocument(
        timeoutClient,
        uri,
        maxBytes,
      ).timeout(widget.connectSendTimeout + widget.receiveTimeout);
    } finally {
      if (ownsClient) timeoutClient.close();
    }
  }

  Future<String> _loadRemoteDocument(
    http.Client client,
    Uri originalUri,
    int maxBytes,
  ) async {
    var uri = originalUri;
    var headers = {...mediaRequestHeaders(uri), ...widget.headers};
    late http.StreamedResponse response;
    for (var redirectCount = 0; redirectCount <= 5; redirectCount++) {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers.addAll(headers);
      response = await client.send(request);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        break;
      }
      final location = response.headers['location'];
      await response.stream.drain<void>();
      if (location == null || redirectCount == 5) {
        throw const HttpException('文档重定向无效或次数过多');
      }
      final redirectedUri = uri.resolve(location);
      if (!redirectedUri.hasAuthority ||
          (redirectedUri.scheme.toLowerCase() != 'http' &&
              redirectedUri.scheme.toLowerCase() != 'https')) {
        throw const HttpException('文档重定向目标无效');
      }
      if (!_sameOrigin(uri, redirectedUri)) {
        headers = {
          for (final entry in headers.entries)
            if (!_isCredentialHeader(entry.key)) entry.key: entry.value,
        };
      }
      uri = redirectedUri;
      headers.addAll(mediaRequestHeaders(uri));
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('服务器返回 ${response.statusCode}');
    }
    if ((response.contentLength ?? 0) > maxBytes) {
      throw const FormatException('文档超过 8 MB，暂不支持直接预览');
    }
    final builder = BytesBuilder(copy: false);
    var byteCount = 0;
    await for (final chunk in response.stream) {
      byteCount += chunk.length;
      if (byteCount > maxBytes) {
        throw const FormatException('文档超过 8 MB，暂不支持直接预览');
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    return _decodeContent(
      bytes,
      contentType: response.headers['content-type'],
      fileName: uri.pathSegments.isEmpty ? null : uri.pathSegments.last,
    );
  }

  bool _sameOrigin(Uri first, Uri second) =>
      first.scheme.toLowerCase() == second.scheme.toLowerCase() &&
      first.host.toLowerCase() == second.host.toLowerCase() &&
      first.port == second.port;

  bool _isCredentialHeader(String name) => const {
    'authorization',
    'cookie',
    'cookie2',
    'set-cookie',
    'proxy-authorization',
  }.contains(name.toLowerCase());

  String _decodeContent(
    List<int> bytes, {
    String? contentType,
    String? fileName,
  }) {
    final decoded = decodeTextBytes(
      bytes,
      contentType: contentType ?? widget.track.mimeType,
      fileName: fileName,
    );
    return isHtmlText(
          contentType: contentType ?? widget.track.mimeType,
          fileName: fileName,
        )
        ? sanitizeHtmlToText(decoded)
        : decoded;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        IconButton(
          tooltip: '复制全文',
          icon: const Icon(Icons.copy_all_outlined),
          onPressed: _copyAll,
        ),
        IconButton(
          tooltip: '下载',
          icon: const Icon(Icons.download_outlined),
          onPressed: _download,
        ),
      ],
    ),
    body: FutureBuilder<String>(
      future: _content,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _loadErrorText(snapshot.error!),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh),
                    label: const Text('重新加载'),
                  ),
                ],
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return SelectionArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              32 +
                  miniPlayerInset(widget.playback) +
                  MediaQuery.paddingOf(context).bottom,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                snapshot.data!,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontFamily: 'monospace', height: 1.45),
              ),
            ),
          ),
        );
      },
    ),
  );

  Future<void> _download() async {
    try {
      final file = await downloadMediaFile(
        widget.track,
        headers: widget.headers,
      );
      if (!mounted) return;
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
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('下载失败：$error')));
    }
  }

  void _reload() {
    setState(() {
      _content = _load();
    });
  }

  String _loadErrorText(Object error) {
    if (error is TimeoutException) return '文档加载超时，请检查网络后重试';
    if (error is FormatException) return '文档无法解码或超过 8 MB';
    if (error is HttpException) return error.message;
    return '文档加载失败，请稍后重试';
  }

  Future<void> _copyAll() async {
    try {
      final content = await _content;
      await Clipboard.setData(ClipboardData(text: content));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('全文已复制')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('复制失败：$error')));
    }
  }
}
