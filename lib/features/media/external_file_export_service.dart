import 'dart:io';

import 'package:flutter/services.dart';

import '../../app/developer_log.dart';

/// Writes app-generated files to a user-authorized Android document folder.
class ExternalFileExportService {
  ExternalFileExportService({MethodChannel? channel, this.developerLogs})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'com.asmrclient.asmr_client/external_files';
  final MethodChannel _channel;
  final DeveloperLogService? developerLogs;
  static DeveloperLogService? globalDeveloperLogs;
  DeveloperLogService? get _logs => developerLogs ?? globalDeveloperLogs;

  Future<String?> get selectedDirectory async {
    try {
      final directory = await _channel.invokeMethod<String>('getDirectory');
      await recordDeveloperLog(
        _logs,
        '外部文件目录读取完成 selected=${directory?.isNotEmpty == true}',
      );
      return directory;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '外部文件目录读取失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> selectDirectory() async {
    try {
      final directory = await _channel.invokeMethod<String>('selectDirectory');
      await recordDeveloperLog(
        _logs,
        '外部文件目录选择完成 selected=${directory?.isNotEmpty == true}',
      );
      return directory;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '外部文件目录选择失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> writeBytes({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final directory = await _directoryForWrite();
    if (directory == null) return null;
    try {
      final result = await _channel.invokeMethod<String>('writeBytes', {
        'directoryUri': directory,
        'fileName': fileName,
        'mimeType': mimeType,
        'bytes': bytes,
      });
      await recordDeveloperLog(
        _logs,
        '外部文件写入完成 fileName=$fileName bytes=${bytes.length}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '外部文件写入失败 fileName=$fileName',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> copyFile(File file) async {
    final directory = await _directoryForWrite();
    if (directory == null) return null;
    final fileName = file.uri.pathSegments.isEmpty
        ? 'download'
        : file.uri.pathSegments.last;
    try {
      final result = await _channel.invokeMethod<String>('copyFile', {
        'directoryUri': directory,
        'filePath': file.path,
        'fileName': fileName,
        'mimeType': _mimeTypeFor(file.path),
      });
      await recordDeveloperLog(_logs, '外部文件复制完成 fileName=$fileName');
      return result;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '外部文件复制失败 fileName=$fileName',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> saveImageToGallery({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    try {
      final result = await _channel.invokeMethod<String>('saveImageToGallery', {
        'fileName': fileName,
        'mimeType': mimeType,
        'bytes': bytes,
      });
      await recordDeveloperLog(
        _logs,
        '图片保存到相册完成 fileName=$fileName bytes=${bytes.length}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '图片保存到相册失败 fileName=$fileName',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String?> _directoryForWrite() async {
    final current = await selectedDirectory;
    if (current != null && current.isNotEmpty) return current;
    final selected = await selectDirectory();
    if (selected == null || selected.isEmpty) {
      await recordDeveloperLog(_logs, '外部文件目录选择被取消');
    }
    return selected;
  }

  String _mimeTypeFor(String path) {
    final extension = path.split('.').last.toLowerCase();
    return switch (extension) {
      'txt' ||
      'log' ||
      'lrc' ||
      'srt' ||
      'ass' ||
      'vtt' ||
      'md' => 'text/plain',
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      'aac' => 'audio/aac',
      'flac' => 'audio/flac',
      'wav' => 'audio/wav',
      'ogg' || 'opus' => 'audio/ogg',
      'mp4' => 'video/mp4',
      'webm' => 'video/webm',
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'pdf' => 'application/pdf',
      _ => 'application/octet-stream',
    };
  }
}

final externalFileExportService = ExternalFileExportService();
