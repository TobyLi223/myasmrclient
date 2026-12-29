import 'dart:async';

import 'package:asmr_client/app/main_shell.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/app/startup_sequence.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/main.dart' show AsmrStartupError;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'startup does not wait for a system UI platform acknowledgement',
    () async {
      final systemUiCall = Completer<void>();
      var playerInitialized = false;
      var dependenciesLoaded = false;

      final result = await runStartupSequence<String>(
        initializeSystemUi: () => systemUiCall.future,
        initializePlayerService: () async {
          playerInitialized = true;
        },
        loadDependencies: () async {
          dependenciesLoaded = true;
          return 'ready';
        },
        onSystemUiError: (error, stackTrace) => fail('$error\n$stackTrace'),
      );

      expect(result, 'ready');
      expect(playerInitialized, isTrue);
      expect(dependenciesLoaded, isTrue);

      systemUiCall.complete();
    },
  );

  testWidgets('startup retry can mount the app settings scope', (tester) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    );

    await tester.pumpWidget(
      AsmrStartupError(
        error: StateError('startup failed'),
        stage: '读取本地数据库',
        onRetry: () async => runApp(
          MaterialApp(
            home: AppSettingsScope(
              controller: settings,
              child: MainShell(settingsController: settings),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('main-shell-pages')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(database.close);
  });

  testWidgets('startup retry failure leaves the retry action usable', (
    tester,
  ) async {
    final logs = DeveloperLogService();
    await tester.pumpWidget(
      AsmrStartupError(
        error: StateError('startup failed'),
        stage: '读取本地数据库',
        logs: logs,
        onRetry: () async => throw StateError('retry failed'),
      ),
    );

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('重试'), findsOneWidget);
    expect(
      logs.entries.any((entry) => entry.message.startsWith('启动重试失败')),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
