import 'dart:io';

import 'package:flutter/services.dart';

import '../../app/developer_log.dart';

/// Access to the optional, on-device Japanese ONNX OCR models on Android.
class ImageOcrService {
  ImageOcrService({MethodChannel? channel, this.developerLogs})
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'com.asmrclient.asmr_client/image_ocr';
  final MethodChannel _channel;
  DeveloperLogService? developerLogs;

  Future<ImageOcrStatus> status() async {
    final stopwatch = Stopwatch()..start();
    await recordDeveloperLog(developerLogs, 'OCR 状态查询开始');
    try {
      final response = await _channel.invokeMapMethod<String, Object?>(
        'status',
      );
      if (response == null) {
        throw const FormatException('OCR status response is empty');
      }
      final result = ImageOcrStatus.fromMap(response);
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 状态查询完成 supported=${result.supported} '
        'available=${result.available} elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 状态查询失败 elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Explicitly downloads missing OCR model archives from GitHub.
  ///
  /// This does not download or upload the image being recognized.
  Future<void> download() async {
    final stopwatch = Stopwatch()..start();
    await recordDeveloperLog(developerLogs, 'OCR 模型下载开始');
    try {
      await _channel.invokeMethod<void>('download');
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 模型下载完成 elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 模型下载失败 elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Recognizes Japanese text and returns line boxes in source-image pixels.
  Future<List<ImageOcrBlock>> recognize(File image) async {
    final stopwatch = Stopwatch()..start();
    final fileName = image.uri.pathSegments.isEmpty
        ? 'unknown'
        : image.uri.pathSegments.last;
    await recordDeveloperLog(developerLogs, 'OCR 识别开始 fileName=$fileName');
    try {
      final response = await _channel.invokeListMethod<Object?>('recognize', {
        'filePath': image.path,
      });
      if (response == null) {
        throw const FormatException('OCR response is empty');
      }
      final result = response
          .map((raw) {
            if (raw is! Map) {
              throw const FormatException('Invalid OCR block');
            }
            return ImageOcrBlock.fromMap(Map<String, Object?>.from(raw));
          })
          .toList(growable: false);
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 识别完成 blockCount=${result.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        'OCR 识别失败 elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}

class ImageOcrStatus {
  const ImageOcrStatus({required this.supported, required this.available});

  final bool supported;
  final bool available;

  factory ImageOcrStatus.fromMap(Map<String, Object?> map) {
    final supported = map['supported'];
    final available = map['available'];
    if (supported is! bool || available is! bool) {
      throw const FormatException('Invalid OCR status');
    }
    return ImageOcrStatus(supported: supported, available: available);
  }
}

/// A recognized text line and its rectangle in the original image.
class ImageOcrBlock {
  const ImageOcrBlock({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  factory ImageOcrBlock.fromMap(Map<String, Object?> map) {
    final text = map['text'];
    final left = _number(map['left']);
    final top = _number(map['top']);
    final right = _number(map['right']);
    final bottom = _number(map['bottom']);
    if (text is! String ||
        text.trim().isEmpty ||
        left == null ||
        top == null ||
        right == null ||
        bottom == null ||
        right < left ||
        bottom < top) {
      throw const FormatException('Invalid OCR block');
    }
    return ImageOcrBlock(
      text: text,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );
  }

  static double? _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}

final imageOcrService = ImageOcrService();
