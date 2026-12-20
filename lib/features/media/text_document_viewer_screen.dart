import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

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
  });

  final TrackNode track;
  final http.Client? client;
  final Map<String, String> headers;
  final PlaybackController? playback;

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
    final rawUrl = widget.track.streamUrl ?? widget.track.downloadUrl;
    if (rawUrl == null) throw const FormatException('没有可读取的文件地址');
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw const FormatException('文件地址无效');
    }
    final client = widget.client ?? http.Client();
    final ownsClient = widget.client == null;
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll({...mediaRequestHeaders(uri), ...widget.headers});
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('服务器返回 ${response.statusCode}');
      }
      const maxBytes = 8 * 1024 * 1024;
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
      final contentBytes =
          bytes.length >= 3 &&
              bytes[0] == 0xef &&
              bytes[1] == 0xbb &&
              bytes[2] == 0xbf
          ? bytes.sublist(3)
          : bytes;
      return utf8.decode(contentBytes, allowMalformed: true);
    } finally {
      if (ownsClient) client.close();
    }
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
                  Text('文档加载失败：${snapshot.error}', textAlign: TextAlign.center),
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
              32 + miniPlayerInset(widget.playback),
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
