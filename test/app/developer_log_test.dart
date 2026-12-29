import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'developer logs retain only the newest entries across restarts',
    () async {
      final directory = await Directory.systemTemp.createTemp('asmr-logs-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(
        '${directory.path}${Platform.pathSeparator}developer.log',
      );
      final logs = DeveloperLogService(file: file, maxEntries: 2);

      await logs.load();
      await logs.record('first event');
      await logs.record('second event', level: DeveloperLogLevel.warning);
      await logs.record(
        'third event',
        level: DeveloperLogLevel.error,
        error: StateError('audio failed'),
      );

      final restored = DeveloperLogService(file: file, maxEntries: 2);
      await restored.load();

      expect(restored.entries, hasLength(2));
      expect(restored.entries.first.message, contains('third event'));
      expect(restored.entries.first.message, contains('audio failed'));
      expect(restored.entries.last.message, 'second event');
    },
  );

  test(
    'clearing developer logs removes persisted and visible entries',
    () async {
      final directory = await Directory.systemTemp.createTemp('asmr-logs-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(
        '${directory.path}${Platform.pathSeparator}developer.log',
      );
      final logs = DeveloperLogService(file: file);

      await logs.load();
      await logs.record('an event');
      await logs.clear();

      final restored = DeveloperLogService(file: file);
      await restored.load();
      expect(logs.entries, isEmpty);
      expect(restored.entries, isEmpty);
    },
  );

  test('developer logs redact credentials and auth query values', () async {
    final logs = DeveloperLogService();

    await logs.record(
      'Authorization: Bearer auth-secret password="pass-secret" '
      'GET https://api.test/items?access_token=query-secret',
    );

    final message = logs.entries.single.message;
    expect(message, isNot(contains('auth-secret')));
    expect(message, isNot(contains('pass-secret')));
    expect(message, isNot(contains('query-secret')));
    expect(message, contains('[REDACTED]'));
  });

  test('developer logs skip corrupt records without losing valid records', () async {
    final directory = await Directory.systemTemp.createTemp('asmr-logs-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}developer.log',
    );
    await file.writeAsString(
      '${jsonEncode({'timestamp': 'not-a-timestamp', 'level': 'error', 'message': 'corrupt'})}\n'
      '${jsonEncode({'timestamp': DateTime.utc(2026, 1, 2).toIso8601String(), 'level': 'warning', 'message': 42})}\n',
    );

    final logs = DeveloperLogService(file: file);
    await logs.load();

    expect(logs.entries, hasLength(1));
    expect(logs.entries.single.level, DeveloperLogLevel.warning);
    expect(logs.entries.single.message, '42');
  });

  test('developer logs stay within the configured byte limit', () async {
    final directory = await Directory.systemTemp.createTemp('asmr-log-size-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}developer.log',
    );
    final logs = DeveloperLogService(file: file, maxBytes: 1024);

    for (var index = 0; index < 20; index++) {
      await logs.record('event-$index ${'x' * 180}');
    }

    expect(await file.length(), lessThanOrEqualTo(1024));
    expect(logs.currentSizeBytes, lessThanOrEqualTo(1024));
    expect(logs.entries.first.message, contains('event-19'));
    expect(logs.entries.last.message, isNot(contains('event-0 ')));

    final restored = DeveloperLogService(file: file, maxBytes: 1024);
    await restored.load();
    expect(restored.currentSizeBytes, lessThanOrEqualTo(1024));
    expect(restored.entries.first.message, contains('event-19'));
  });

  test('recordDeveloperLog never propagates logger failures', () async {
    final logs = _ThrowingDeveloperLogService();

    await recordDeveloperLog(logs, 'event');

    expect(logs.attempts, 1);
  });
}

class _ThrowingDeveloperLogService extends DeveloperLogService {
  int attempts = 0;

  @override
  Future<void> record(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
    Object? error,
    StackTrace? stackTrace,
  }) {
    attempts++;
    return Future<void>.error(StateError('logger unavailable'));
  }
}
