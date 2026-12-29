import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/remote/app_http_client.dart';
import '../../data/remote/api_http_client.dart';
import '../../domain/media_kind.dart';
import '../../domain/track_node.dart';

typedef MediaHeadersLoader = Future<Map<String, String>> Function(
  String sourceKey,
  Uri uri,
);

bool isTextDocumentTrack(TrackNode track) {
  final mime = (track.mimeType ?? '').toLowerCase().split(';').first.trim();
  if (mime.startsWith('text/')) return true;
  final uri = Uri.tryParse(track.downloadUrl ?? track.streamUrl ?? '');
  final path = uri?.path.toLowerCase() ?? '';
  return const [
    '.txt',
    '.md',
    '.lrc',
    '.srt',
    '.ass',
    '.vtt',
    '.nfo',
    '.log',
  ].any(path.endsWith);
}

/// Downloads a track into the app's persistent external-files directory.
/// Android keeps this under `Android/data/<package>/files/ASMR_Client_Downloads`.
Future<File> downloadMediaFile(
  TrackNode track, {
  String? sourceKey,
  Map<String, String> headers = const {},
  http.Client? client,
}) async {
  final rawUrl = track.downloadUrl ?? track.streamUrl;
  if (rawUrl == null || rawUrl.trim().isEmpty) {
    throw const FormatException('没有可下载的文件地址');
  }
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
    throw const FormatException('文件地址无效');
  }

  final ownsClient = client == null;
  final timeoutClient = ApiTimeoutClient(client ?? createAppHttpClient());
  final request = http.Request('GET', uri)
    ..headers.addAll({
      ...mediaRequestHeaders(uri, sourceKey: sourceKey),
      ...headers,
    });
  try {
    final response = await timeoutClient.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('服务器返回 ${response.statusCode}', uri: uri);
    }

    final root =
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}ASMR_Client_Downloads',
    );
    await directory.create(recursive: true);
    final filename = _safeFilename(track.title, track.trackKey, uri);
    final file = File('${directory.path}${Platform.pathSeparator}$filename');
    final sink = file.openWrite();
    try {
      await sink.addStream(response.stream);
      await sink.flush();
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
    await sink.close();
    return file;
  } finally {
    if (ownsClient) timeoutClient.close();
  }
}

String _safeFilename(String title, String trackKey, Uri uri) {
  final leaf = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
  final extension = _extension(leaf);
  final base = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final safeBase = base.isEmpty ? 'media' : base;
  final safeKey = trackKey
      .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
      .replaceAll(RegExp(r'_+'), '_');
  final compactKey = safeKey.length > 32 ? safeKey.substring(0, 32) : safeKey;
  final suffix = compactKey.isEmpty ? '' : '_$compactKey';
  final stem = safeBase.toLowerCase().endsWith(extension)
      ? safeBase.substring(0, safeBase.length - extension.length)
      : safeBase;
  final maxStemLength = 180 - suffix.length - extension.length;
  final clippedStem = stem.length > maxStemLength
      ? stem.substring(0, maxStemLength)
      : stem;
  return '$clippedStem$suffix$extension';
}

String _extension(String name) {
  final index = name.lastIndexOf('.');
  if (index <= 0 || name.length - index > 12) return '';
  return name.substring(index).replaceAll(RegExp(r'[^.a-zA-Z0-9]'), '');
}
