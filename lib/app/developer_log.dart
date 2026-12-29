import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

enum DeveloperLogLevel { info, warning, error }

/// Records an event without allowing logging failures to affect the feature
/// that is being observed.
Future<void> recordDeveloperLog(
  DeveloperLogService? logs,
  String message, {
  DeveloperLogLevel level = DeveloperLogLevel.info,
  Object? error,
  StackTrace? stackTrace,
}) async {
  if (logs == null) return;
  try {
    await logs.record(
      message,
      level: level,
      error: error,
      stackTrace: stackTrace,
    );
  } on Object {
    // Developer logging is best effort and must never break product flows.
  }
}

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
    final rawTimestamp = json['timestamp'];
    final timestamp = rawTimestamp is String
        ? DateTime.tryParse(rawTimestamp)
        : null;
    if (timestamp == null) {
      throw const FormatException('Invalid developer log timestamp');
    }
    final levelName = json['level'];
    return DeveloperLogEntry(
      timestamp: timestamp,
      level: DeveloperLogLevel.values.firstWhere(
        (level) => level.name == levelName,
        orElse: () => DeveloperLogLevel.info,
      ),
      message: json['message']?.toString() ?? '',
    );
  }
}

class DeveloperLogService extends ChangeNotifier {
  DeveloperLogService({
    this.file,
    this.maxEntries = 500,
    this.maxBytes = 128 * 1024,
  }) : assert(maxEntries > 0),
       assert(maxBytes > 0);

  final File? file;
  final int maxEntries;
  final int maxBytes;
  final List<DeveloperLogEntry> _entries = [];
  bool _loaded = false;
  Future<void>? _loadFuture;
  Future<void> _writeQueue = Future<void>.value();
  bool _handlersInstalled = false;

  List<DeveloperLogEntry> get entries => List.unmodifiable(_entries);
  int get currentSizeBytes => _encodedSize(_entries);

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    final pending = _loadFuture;
    if (pending != null) return pending;
    final future = _loadInternal();
    _loadFuture = future;
    return future.whenComplete(() => _loadFuture = null);
  }

  Future<void> _loadInternal() async {
    final logFile = file;
    if (logFile == null || !await logFile.exists()) {
      _loaded = true;
      return;
    }

    try {
      final fileLength = await logFile.length();
      final readFrom = fileLength > maxBytes ? fileLength - maxBytes : 0;
      final bytes = await logFile
          .openRead(readFrom)
          .fold<BytesBuilder>(
            BytesBuilder(copy: false),
            (builder, chunk) => builder..add(chunk),
          )
          .then((builder) => builder.takeBytes());
      var firstLineStart = 0;
      if (readFrom > 0) {
        final newline = bytes.indexOf(0x0a);
        firstLineStart = newline < 0 ? bytes.length : newline + 1;
      }
      final content = utf8.decode(
        bytes.sublist(firstLineStart),
        allowMalformed: true,
      );
      final lines = content.split('\n');
      for (final line in lines) {
        if (line.isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic>) {
            _entries.add(DeveloperLogEntry.fromJson(decoded));
          }
        } on Object {
          // Ignore incomplete records from interrupted writes.
        }
      }
      _entries.setAll(0, _entries.reversed.toList());
      _trimEntriesToLimits();
      if (fileLength > maxBytes) await _persist();
    } on FileSystemException {
      // Logging remains available in memory if local storage is unavailable.
      return;
    }
    _loaded = true;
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
    _trimEntriesToLimits();
    notifyListeners();
    try {
      await _persist();
    } on Object {
      // A failed disk write must not break callers or future log writes.
    }
  }

  Future<void> clear() async {
    _entries.clear();
    notifyListeners();
    try {
      await _persist();
    } on Object {
      // A failed disk write must not break callers or future log writes.
    }
  }

  String exportText() => _entries
      .map(
        (entry) =>
            '[${entry.timestamp.toLocal().toIso8601String()}] '
            '${entry.level.name.toUpperCase()}\n${entry.message}',
      )
      .join('\n\n');

  void installFlutterErrorHandler() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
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

  void _trimEntriesToLimits() {
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    while (_entries.isNotEmpty && _encodedSize(_entries) > maxBytes) {
      _entries.removeLast();
    }
  }

  int _encodedSize(Iterable<DeveloperLogEntry> entries) => entries.fold(
    0,
    (total, entry) =>
        total + utf8.encode(jsonEncode(entry.toJson())).length + 1,
  );

  Future<void> _persist() async {
    final logFile = file;
    if (logFile == null) return;
    final content = _entries.reversed
        .map((entry) => jsonEncode(entry.toJson()))
        .join('\n');
    _writeQueue = _writeQueue
        .catchError((_) {})
        .then((_) async {
          try {
            await logFile.parent.create(recursive: true);
            await logFile.writeAsString(
              content.isEmpty ? '' : '$content\n',
              flush: true,
            );
          } on FileSystemException {
            // Keep the in-memory log useful even when storage is read-only.
          }
        })
        .catchError((_) {});
    await _writeQueue;
  }
}
