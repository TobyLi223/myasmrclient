import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/features/settings/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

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

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            defaultDiscoverySource: 'eara',
            developerLogs: logs,
          ),
        ),
      ),
    );
    final entry = find.byKey(const ValueKey('settings-developer-logs'));
    await tester.scrollUntilVisible(
      entry,
      240,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('settings-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('开发者日志'), findsOneWidget);
    expect(find.textContaining('Playback failed'), findsOneWidget);
    expect(find.textContaining('source unavailable'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('developer-logs-clear')));
    await tester.pumpAndSettle();
    expect(find.text('暂无日志'), findsOneWidget);
    expect(logs.entries, isEmpty);
  });
}
