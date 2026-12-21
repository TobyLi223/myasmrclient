import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

enum DeveloperLogLevel { info, warning, error }

class DeveloperLogEntry {
  const DeveloperLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final DateTime timestamp;
  final DeveloperLogLevel level;
  final String message;

  Map<String, Object> toJson() => {
    'timestamp': timestamp.toIso8601String(),
    'level': level.name,
    'message': message,
  };

  factory DeveloperLogEntry.fromJson(Map<String, dynamic> json) {
    final levelName = json['level'];
    return DeveloperLogEntry(
      timestamp: DateTime.parse(json['timestamp'] as String),
      level: DeveloperLogLevel.values.firstWhere(
        (level) => level.name == levelName,
        orElse: () => DeveloperLogLevel.info,
      ),
      message: json['message'] as String,
    );
  }
}

class DeveloperLogService extends ChangeNotifier {
  DeveloperLogService({this.file, this.maxEntries = 500})
    : assert(maxEntries > 0);

  final File? file;
  final int maxEntries;
  final List<DeveloperLogEntry> _entries = [];
  bool _loaded = false;
  Future<void> _writeQueue = Future<void>.value();

  List<DeveloperLogEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final logFile = file;
    if (logFile == null || !await logFile.exists()) return;

    try {
      final lines = await logFile.readAsLines();
      for (final line in lines) {
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic>) {
            _entries.add(DeveloperLogEntry.fromJson(decoded));
          }
        } on Object {
          // Ignore incomplete records from interrupted writes.
        }
      }
      if (_entries.length > maxEntries) {
        _entries.removeRange(0, _entries.length - maxEntries);
      }
      _entries.setAll(0, _entries.reversed.toList());
    } on FileSystemException {
      // Logging remains available in memory if local storage is unavailable.
    }
  }

  Future<void> record(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
    Object? error,
    StackTrace? stackTrace,
  }) async {
    final details = [
      message,
      if (error != null) 'Error: $error',
      if (stackTrace != null) stackTrace.toString(),
    ].join('\n');
    final redacted = _redactSensitiveData(details);
    final boundedMessage = redacted.length <= 12000
        ? redacted
        : '${redacted.substring(0, 12000)}\n[truncated]';
    _entries.insert(
      0,
      DeveloperLogEntry(
        timestamp: DateTime.now(),
        level: level,
        message: boundedMessage,
      ),
    );
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    notifyListeners();
    await _persist();
  }

  Future<void> clear() async {
    _entries.clear();
    notifyListeners();
    await _persist();
  }

  String exportText() => _entries
      .map(
        (entry) =>
            '[${entry.timestamp.toLocal().toIso8601String()}] '
            '${entry.level.name.toUpperCase()}\n${entry.message}',
      )
      .join('\n\n');

  void installFlutterErrorHandler() {
    final previousFlutterHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      unawaited(
        record(
          details.exceptionAsString(),
          level: DeveloperLogLevel.error,
          stackTrace: details.stack,
        ),
      );
      if (previousFlutterHandler != null) {
        previousFlutterHandler(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final previousPlatformHandler = ui.PlatformDispatcher.instance.onError;
    ui.PlatformDispatcher.instance.onError = (error, stackTrace) {
      unawaited(
        record(
          '未处理的平台异常',
          level: DeveloperLogLevel.error,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return previousPlatformHandler?.call(error, stackTrace) ?? false;
    };
  }

  String _redactSensitiveData(String value) {
    var redacted = value.replaceAllMapped(
      RegExp(
        r'(authorization\s*[:=]\s*)(?:bearer\s+)?[^\s,;]+',
        caseSensitive: false,
      ),
      (match) => '${match[1]}[REDACTED]',
    );
    redacted = redacted.replaceAllMapped(
      RegExp(r'\bBearer\s+[A-Za-z0-9._~+/-]+=*', caseSensitive: false),
      (_) => 'Bearer [REDACTED]',
    );
    redacted = redacted.replaceAllMapped(
      RegExp(
        r'(["\x27]?(?:password|access_token|refresh_token|token)["\x27]?\s*[:=]\s*["\x27]?)[^"\x27,\s}&]+',
        caseSensitive: false,
      ),
      (match) => '${match[1]}[REDACTED]',
    );
    return redacted.replaceAllMapped(
      RegExp(
        r'([?&](?:password|access_token|refresh_token|token)=)[^&#\s]+',
        caseSensitive: false,
      ),
      (match) => '${match[1]}[REDACTED]',
    );
  }

  Future<void> _persist() async {
    final logFile = file;
    if (logFile == null) return;
    final content = _entries.reversed
        .map((entry) => jsonEncode(entry.toJson()))
        .join('\n');
    _writeQueue = _writeQueue.then((_) async {
      try {
        await logFile.parent.create(recursive: true);
        await logFile.writeAsString(
          content.isEmpty ? '' : '$content\n',
          flush: true,
        );
      } on FileSystemException {
        // Keep the in-memory log useful even when storage is read-only.
      }
    });
    await _writeQueue;
  }
}
