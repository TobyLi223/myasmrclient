import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../app/developer_log.dart';
import '../../data/remote/app_http_client.dart';
import '../../data/remote/api_http_client.dart';
import '../../domain/text_content.dart';
import '../../domain/media_kind.dart';
import '../../domain/track_node.dart';
import 'external_file_export_service.dart';
import 'media_file_service.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/translation_service_scope.dart';

class TextDocumentViewerScreen extends StatefulWidget {
  const TextDocumentViewerScreen({
    super.key,
    required this.track,
    this.client,
    this.sourceKey,
    this.headers = const {},
    this.playback,
    this.developerLogs,
    this.connectSendTimeout = defaultApiConnectSendTimeout,
    this.receiveTimeout = defaultApiReceiveTimeout,
  });

  final TrackNode track;
  final http.Client? client;
  final String? sourceKey;
  final Map<String, String> headers;
  final PlaybackController? playback;
  final DeveloperLogService? developerLogs;
  final Duration connectSendTimeout;
  final Duration receiveTimeout;

  @override
  State<TextDocumentViewerScreen> createState() =>
      _TextDocumentViewerScreenState();
}

class _TextDocumentViewerScreenState extends State<TextDocumentViewerScreen> {
  late Future<String> _content;
  String? _translatedContent;
  bool _showTranslatedContent = false;
  bool _translationInProgress = false;

  @override
  void initState() {
    super.initState();
    _content = _load();
  }

  Future<String> _load() async {
    final stopwatch = Stopwatch()..start();
    _recordLog('文档预览加载开始');
    try {
      final content = await _loadContent();
      _recordLog(
        '文档预览加载完成 characters=${content.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return content;
    } catch (error, stackTrace) {
      _recordLog(
        '文档预览加载失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String> _loadContent() async {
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
    final client = widget.client ?? createAppHttpClient();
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
    var headers = {
      ...mediaRequestHeaders(uri, sourceKey: widget.sourceKey),
      ...widget.headers,
    };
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
            if (!_isSensitiveRedirectHeader(entry.key)) entry.key: entry.value,
        };
      }
      uri = redirectedUri;
      headers.addAll(mediaRequestHeaders(uri, sourceKey: widget.sourceKey));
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

  bool _isSensitiveRedirectHeader(String name) => const {
    'authorization',
    'cookie',
    'cookie2',
    'set-cookie',
    'proxy-authorization',
    'referer',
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
        _translationAction(),
        IconButton(
          tooltip: '复制全文',
          icon: const Icon(Icons.copy_all_outlined),
          onPressed: _copyAll,
        ),
        PopupMenuButton<String>(
          key: const ValueKey('text-export-menu'),
          tooltip: '导出文本',
          onSelected: (value) {
            switch (value) {
              case 'original':
                unawaited(_download());
              case 'visible':
                unawaited(_exportVisibleText());
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem<String>(value: 'original', child: Text('导出原文件')),
            PopupMenuItem<String>(value: 'visible', child: Text('导出当前文本')),
          ],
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
        final originalContent = snapshot.data!;
        final visibleContent = _showTranslatedContent
            ? _translatedContent ?? originalContent
            : originalContent;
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
                visibleContent,
                key: const ValueKey('text-document-content'),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontFamily: 'monospace', height: 1.45),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _translationAction() {
    final service = TranslationServiceScope.maybeOf(context);
    final hasTranslation = _translatedContent != null;
    final tooltip = _translationInProgress
        ? '正在翻译'
        : hasTranslation
        ? (_showTranslatedContent ? '显示原文' : '显示译文')
        : '翻译文本';
    return IconButton(
      key: const ValueKey('text-document-translate'),
      tooltip: tooltip,
      onPressed: _translationInProgress
          ? null
          : hasTranslation
          ? () =>
                setState(() => _showTranslatedContent = !_showTranslatedContent)
          : service == null
          ? null
          : _translateContent,
      icon: _translationInProgress
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(hasTranslation ? Icons.translate : Icons.g_translate_outlined),
    );
  }

  Future<void> _translateContent() async {
    final service = TranslationServiceScope.maybeOf(context);
    if (service == null || _translationInProgress) return;
    setState(() => _translationInProgress = true);
    try {
      final originalContent = await _content;
      final translated = await service.translateLongText(
        originalContent,
        sourceLanguage: 'ja',
      );
      if (!mounted) return;
      setState(() {
        _translatedContent = translated;
        _showTranslatedContent = true;
      });
    } catch (error) {
      _recordLog(
        '文档翻译失败 errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('翻译失败：$error')));
    } finally {
      if (mounted) setState(() => _translationInProgress = false);
    }
  }

  Future<void> _download() async {
    final stopwatch = Stopwatch()..start();
    _recordLog('文档下载开始');
    try {
      final file = await downloadMediaFile(
        widget.track,
        sourceKey: widget.sourceKey,
        headers: widget.headers,
      );
      String? externalUri;
      try {
        externalUri = await externalFileExportService.copyFile(file);
      } on Object catch (error) {
        _recordLog(
          '文档外部保存失败 errorType=${error.runtimeType}',
          level: DeveloperLogLevel.warning,
        );
      }
      _recordLog(
        '文档下载完成 bytes=${await file.length()} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(externalUri == null ? '已保存到应用目录' : '已保存到所选外部目录'),
          action: SnackBarAction(
            label: externalUri == null ? '复制路径' : '复制位置',
            onPressed: () => Clipboard.setData(
              ClipboardData(text: externalUri ?? file.path),
            ),
          ),
        ),
      );
    } catch (error) {
      _recordLog(
        '文档下载失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('下载失败：$error')));
    }
  }

  Future<void> _exportVisibleText() async {
    final stopwatch = Stopwatch()..start();
    _recordLog('当前文本导出开始');
    try {
      final originalContent = await _content;
      final content = _showTranslatedContent
          ? _translatedContent ?? originalContent
          : originalContent;
      final fileName = _exportFileName();
      final uri = await externalFileExportService.writeBytes(
        fileName: fileName,
        mimeType: _mimeTypeFor(fileName),
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      _recordLog(
        '当前文本导出完成 fileName=$fileName '
        'characters=${content.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(uri == null ? '未导出文本' : '文本已导出到指定目录')),
      );
    } catch (error, stackTrace) {
      _recordLog(
        '当前文本导出失败 errorType=${error.runtimeType} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出文本失败：$error')));
    }
  }

  String _exportFileName() {
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    final uri = Uri.tryParse(rawUrl ?? '');
    final urlName = uri?.pathSegments.isNotEmpty == true
        ? uri!.pathSegments.last
        : '';
    final candidate = urlName.trim().isEmpty
        ? widget.track.title.trim()
        : urlName;
    if (candidate.contains('.')) return candidate;
    return candidate.isEmpty ? 'document.txt' : '$candidate.txt';
  }

  String _mimeTypeFor(String fileName) {
    final extension = fileName.split('.').last.toLowerCase();
    return switch (extension) {
      'md' => 'text/markdown',
      'lrc' => 'text/plain',
      'srt' => 'application/x-subrip',
      'ass' => 'text/plain',
      'vtt' => 'text/vtt',
      'html' || 'htm' => 'text/html',
      _ => 'text/plain',
    };
  }

  void _reload() {
    setState(() {
      _content = _load();
      _translatedContent = null;
      _showTranslatedContent = false;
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
      _recordLog(
        '文档复制失败 errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('复制失败：$error')));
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
            '媒体文档 source=${widget.sourceKey ?? 'unknown'} '
            'track=${widget.track.trackKey} $message',
            level: level,
            error: error,
            stackTrace: stackTrace,
          )
          .catchError((_) {}),
    );
  }
}
