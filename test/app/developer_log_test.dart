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
}
