import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  test('loads defaults for persisted ASMR.ONE settings', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final settings = await AppSettingsRepository(database: database).load();

    expect(settings.contentLanguage, 'all');
    expect(settings.defaultCloudPlaylistId, isNull);
    expect(settings.showWeeklyPopular, isTrue);
    expect(settings.showPersonalizedRecommendations, isTrue);
    expect(settings.showSimilarWorks, isTrue);
    expect(settings.playbackQuality, 'quality');
    expect(settings.playerStyle, 'new');
    expect(settings.globalFilterText, isEmpty);
    expect(settings.subtitleBodySearchEnabled, isFalse);
    expect(settings.sourceServer, 'api.asmr.one');
    expect(settings.preferEffectsFolder, isFalse);
    expect(settings.preferredAudioType, 'all');
    expect(settings.burnInProtection, isTrue);
    expect(settings.keepScreenOnWhilePlaying, isFalse);
    expect(settings.showSubtitles, isFalse);

    await database.close();
  });

  test('creates and reuses a persisted recommender UUID', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);

    final first = await repository.load();
    final storedRows = await database.database.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['recommenderUuid'],
    );
    final second = await repository.load();

    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(first.recommenderUuid),
      isTrue,
    );
    expect(storedRows.single['value'], first.recommenderUuid);
    expect(second.recommenderUuid, first.recommenderUuid);

    await database.close();
  });

  test('concurrent first loads share the same recommender UUID', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);

    final loaded = await Future.wait(
      List.generate(6, (_) => repository.load()),
    );

    expect(
      loaded.map((settings) => settings.recommenderUuid).toSet(),
      hasLength(1),
    );
    await database.close();
  });

  test('persists supported ASMR.ONE setting values across reloads', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    await repository.setContentLanguage('zh-TW');
    await repository.setDefaultCloudPlaylistId('playlist-42');
    await repository.setShowWeeklyPopular(false);
    await repository.setShowPersonalizedRecommendations(false);
    await repository.setShowSimilarWorks(false);
    await repository.setPlaybackQuality('data-saving');
    await repository.setPlayerStyle('compact');
    await repository.setGlobalFilterText('催眠 -sample');
    await repository.setSubtitleBodySearchEnabled(true);
    await repository.setSourceServer('api.asmr-200.com');
    await repository.setPreferEffectsFolder(true);
    await repository.setPreferredAudioType('flac');
    await repository.setBurnInProtection(false);

    final restored = await repository.load();
    expect(restored.contentLanguage, 'zh-TW');
    expect(restored.defaultCloudPlaylistId, 'playlist-42');
    expect(restored.showWeeklyPopular, isFalse);
    expect(restored.showPersonalizedRecommendations, isFalse);
    expect(restored.showSimilarWorks, isFalse);
    expect(restored.playbackQuality, 'data-saving');
    expect(restored.playerStyle, 'compact');
    expect(restored.globalFilterText, '催眠 -sample');
    expect(restored.subtitleBodySearchEnabled, isTrue);
    expect(restored.sourceServer, 'api.asmr-200.com');
    expect(restored.preferEffectsFolder, isTrue);
    expect(restored.preferredAudioType, 'flac');
    expect(restored.burnInProtection, isFalse);

    await repository.setDefaultCloudPlaylistId(null);
    expect((await repository.load()).defaultCloudPlaylistId, isNull);
    await database.close();
  });

  test('falls back from malformed ASMR.ONE setting values', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    for (final entry in const {
      'contentLanguage': 'fr',
      'defaultCloudPlaylistId': '   ',
      'showWeeklyPopular': 'sometimes',
      'showPersonalizedRecommendations': 'sometimes',
      'showSimilarWorks': 'sometimes',
      'playbackQuality': 'ultra',
      'playerStyle': 'classic',
      'subtitleBodySearchEnabled': 'sometimes',
      'sourceServer': 'not-a-server',
      'preferEffectsFolder': 'sometimes',
      'preferredAudioType': '',
      'burnInProtection': 'sometimes',
      'recommenderUuid': 'not-a-uuid',
    }.entries) {
      await database.database.insert('app_settings', {
        'key': entry.key,
        'value': entry.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    final settings = await repository.load();
    expect(settings.contentLanguage, 'all');
    expect(settings.defaultCloudPlaylistId, isNull);
    expect(settings.showWeeklyPopular, isTrue);
    expect(settings.showPersonalizedRecommendations, isTrue);
    expect(settings.showSimilarWorks, isTrue);
    expect(settings.playbackQuality, 'quality');
    expect(settings.playerStyle, 'new');
    expect(settings.subtitleBodySearchEnabled, isFalse);
    expect(settings.sourceServer, 'api.asmr.one');
    expect(settings.preferEffectsFolder, isFalse);
    expect(settings.preferredAudioType, 'all');
    expect(settings.burnInProtection, isTrue);
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(settings.recommenderUuid),
      isTrue,
    );

    await database.close();
  });

  test(
    'controller normalizes invalid values before publishing and persisting',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      final repository = AppSettingsRepository(database: database);
      final controller = AppSettingsController(repository);

      await controller.load();
      final recommenderUuid = controller.settings.recommenderUuid;
      await controller.setContentLanguage('fr');
      await controller.setDefaultCloudPlaylistId(' playlist-7 ');
      await controller.setShowWeeklyPopular(false);
      await controller.setShowPersonalizedRecommendations(false);
      await controller.setShowSimilarWorks(false);
      await controller.setPlaybackQuality('ultra');
      await controller.setPlayerStyle('classic');
      await controller.setGlobalFilterText(' filter ');
      await controller.setSubtitleBodySearchEnabled(true);
      await controller.setSourceServer('api.asmr-300.com');
      await controller.setPreferEffectsFolder(true);
      await controller.setPreferredAudioType('wav');
      await controller.setBurnInProtection(false);

      expect(controller.settings.contentLanguage, 'all');
      expect(controller.settings.defaultCloudPlaylistId, 'playlist-7');
      expect(controller.settings.showWeeklyPopular, isFalse);
      expect(controller.settings.showPersonalizedRecommendations, isFalse);
      expect(controller.settings.showSimilarWorks, isFalse);
      expect(controller.settings.playbackQuality, 'quality');
      expect(controller.settings.playerStyle, 'new');
      expect(controller.settings.globalFilterText, ' filter ');
      expect(controller.settings.subtitleBodySearchEnabled, isTrue);
      expect(controller.settings.sourceServer, 'api.asmr-300.com');
      expect(controller.settings.preferEffectsFolder, isTrue);
      expect(controller.settings.preferredAudioType, 'wav');
      expect(controller.settings.burnInProtection, isFalse);
      expect(controller.settings.recommenderUuid, recommenderUuid);
      final restored = await repository.load();
      expect(restored.contentLanguage, 'all');
      expect(restored.defaultCloudPlaylistId, 'playlist-7');
      expect(restored.playbackQuality, 'quality');
      expect(restored.playerStyle, 'new');

      await database.close();
    },
  );

  test('controller clears an unset default cloud playlist', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    final controller = AppSettingsController(repository);

    await controller.setDefaultCloudPlaylistId('playlist-42');
    await controller.setDefaultCloudPlaylistId(null);

    expect(controller.settings.defaultCloudPlaylistId, isNull);
    expect((await repository.load()).defaultCloudPlaylistId, isNull);
    await database.close();
  });

  test(
    'persists discovery source, theme, and automatic next preference',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      final settings = AppSettingsRepository(database: database);
      await settings.setDefaultSource('asmr-one');
      await settings.setThemeMode('dark');
      await settings.setAutoNext(false);
      await settings.setCardTagOrder([
        CardTagCategory.voiceActors,
        CardTagCategory.circle,
        CardTagCategory.tags,
      ]);
      await settings.setVisibleCardTags({
        CardTagCategory.voiceActors,
        CardTagCategory.tags,
      });
      await settings.setCardTagColors({
        CardTagCategory.age: 'error',
        CardTagCategory.subtitle: 'tertiary',
      });
      await settings.setCardValueColors({'ASMR': 'primary', '特殊标签': 'error'});
      await settings.setCardMinWidth(185);
      await settings.setColorCardsByAge(true);
      final restored = await settings.load();
      expect(restored.defaultSource, 'asmr-one');
      expect(restored.themeMode, 'dark');
      expect(restored.autoNext, isFalse);
      expect(restored.cardTagOrder, [
        CardTagCategory.voiceActors,
        CardTagCategory.circle,
        CardTagCategory.tags,
        ...CardTagCategory.defaults.where(
          (category) => !{
            CardTagCategory.voiceActors,
            CardTagCategory.circle,
            CardTagCategory.tags,
          }.contains(category),
        ),
      ]);
      expect(restored.visibleCardTags, {
        CardTagCategory.voiceActors,
        CardTagCategory.tags,
      });
      expect(restored.cardTagColors, {
        CardTagCategory.age: 'error',
        CardTagCategory.subtitle: 'tertiary',
      });
      expect(restored.cardValueColors, {'ASMR': 'primary', '特殊标签': 'error'});
      expect(restored.cardMinWidth, 185);
      expect(restored.colorCardsByAge, isTrue);
      await database.close();
    },
  );

  test('restores the legacy jp-asmr default as the Eara source', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final settings = AppSettingsRepository(database: database);
    await database.database.insert('app_settings', {
      'key': 'defaultSource',
      'value': 'jp-asmr',
    });

    expect((await settings.load()).defaultSource, 'eara');
    await database.close();
  });

  test(
    'adds newly supported circle visibility to legacy card settings',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      final settings = AppSettingsRepository(database: database);
      final legacyVisible = CardTagCategory.defaults
          .where((category) => category != CardTagCategory.circle)
          .map((category) => category.key)
          .join(',');
      await database.database.insert('app_settings', {
        'key': 'visibleCardTags',
        'value': legacyVisible,
      });

      final migrated = await settings.load();
      expect(migrated.visibleCardTags, contains(CardTagCategory.circle));

      await settings.setVisibleCardTags(
        migrated.visibleCardTags..remove(CardTagCategory.circle),
      );
      final restored = await settings.load();
      expect(restored.visibleCardTags, isNot(contains(CardTagCategory.circle)));
      await database.close();
    },
  );
}
