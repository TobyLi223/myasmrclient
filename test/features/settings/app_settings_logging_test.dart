import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('settings changes log the field without storing its value', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final logs = DeveloperLogService();
    final controller = AppSettingsController(
      AppSettingsRepository(database: database),
      developerLogs: logs,
    );

    await controller.setGlobalFilterText('private search phrase');

    expect(logs.entries, hasLength(1));
    expect(logs.entries.single.message, '设置变更 field=globalFilterText');
    expect(logs.exportText(), isNot(contains('private search phrase')));
    await database.close();
  });
}
