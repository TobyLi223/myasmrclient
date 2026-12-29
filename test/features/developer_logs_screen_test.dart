import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/features/settings/developer_logs_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

void main() {
  testWidgets('developer logs show recorded errors and can be cleared', (
    tester,
  ) async {
    final logs = DeveloperLogService();
    addTearDown(logs.dispose);
    await logs.load();
    await logs.record(
      'Playback failed',
      error: StateError('source unavailable'),
    );

    await tester.pumpWidget(MaterialApp(home: DeveloperLogsScreen(logs: logs)));
    await tester.pumpAndSettle();

    expect(find.text('开发者日志'), findsOneWidget);
    final message = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(message.data, contains('Playback failed'));
    expect(message.data, contains('source unavailable'));

    await tester.tap(find.byKey(const ValueKey('developer-logs-clear')));
    await tester.pumpAndSettle();
    expect(find.text('暂无日志'), findsOneWidget);
    expect(logs.entries, isEmpty);
  });

  testWidgets('developer logs can be exported through the authorized folder', (
    tester,
  ) async {
    const channel = MethodChannel('com.asmrclient.asmr_client/external_files');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getDirectory' => 'content://tree/export-folder',
        'writeBytes' => 'content://document/log',
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final logs = DeveloperLogService();
    addTearDown(logs.dispose);
    await logs.load();
    await logs.record('export this event');

    await tester.pumpWidget(MaterialApp(home: DeveloperLogsScreen(logs: logs)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('developer-logs-export')));
    await tester.pumpAndSettle();

    expect(calls.map((call) => call.method), ['getDirectory', 'writeBytes']);
    final arguments = calls.last.arguments as Map<Object?, Object?>;
    expect(arguments['fileName'], startsWith('developer-logs-'));
    expect(arguments['mimeType'], 'text/plain');
    expect(
      String.fromCharCodes(arguments['bytes'] as List<int>),
      contains('export this event'),
    );
    expect(find.text('日志已导出'), findsOneWidget);
  });
}
