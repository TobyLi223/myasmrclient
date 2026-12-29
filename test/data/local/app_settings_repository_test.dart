import 'dart:async';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/price_tag_color_scheme.dart';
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

    expect(const AppSettings().forwardSkipSeconds, 15);
    expect(const AppSettings().rewindSkipSeconds, 15);
    expect(settings.forwardSkipSeconds, 15);
    expect(settings.rewindSkipSeconds, 15);
    expect(settings.contentLanguage, 'all');
    expect(settings.defaultCloudPlaylistId, isNull);
    expect(settings.showWeeklyPopular, isTrue);
    expect(settings.showPersonalizedRecommendations, isTrue);
    expect(settings.showSimilarWorks, isTrue);
    expect(settings.playbackQuality, 'quality');
    expect(settings.playbackSpeed, 1.0);
    expect(settings.volumeMultiplier, 1.0);
    expect(settings.reverseChannels, isFalse);
    expect(settings.mergeChannels, isFalse);
    expect(settings.globalFilterText, isEmpty);
    expect(settings.recentSearches, isEmpty);
    expect(settings.sourceServer, 'api.asmr.one');
    expect(settings.preferEffectsFolder, isFalse);
    expect(settings.preferredAudioType, 'all');
    expect(settings.keepScreenOnWhilePlaying, isFalse);
    expect(settings.ignoreAudioFocus, isFalse);
    expect(settings.priceTagColorScheme, PriceTagColorScheme.fiveAnchors);

    await database.close();
  });

  test('persists selectable cache and database maintenance limits', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);
    final repository = AppSettingsRepository(database: database);
    final controller = AppSettingsController(repository);

    await controller.load();
    final selected = controller.settings.cacheManagement.copyWith(
      imageCacheMegabytes: 128,
      databaseCoverMegabytes: 32,
      japanesePageEntries: 48,
      japaneseDetailEntries: 96,
      japanesePageMegabytes: 8,
      japaneseDetailMegabytes: 12,
      japaneseDirectoryMegabytes: 2,
      japaneseObservationEntries: 4096,
      japaneseObservationKilobytes: 1024,
      syncRunsPerSource: 50,
      audioIdleMinutes: 60,
    );
    await controller.setCacheManagement(selected);

    expect(controller.settings.cacheManagement, selected);
    expect((await repository.load()).cacheManagement, selected);
    controller.dispose();
  });

  test('normalizes unsupported cache limits to defaults', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);
    await database.database.insert('app_settings', {
      'key': 'cacheManagement',
      'value':
          '{"imageCacheMegabytes":999,"databaseCoverMegabytes":0,'
          '"japanesePageEntries":7,"japaneseDetailEntries":999,'
          '"japanesePageMegabytes":-1,"japaneseDetailMegabytes":999,'
          '"japaneseDirectoryMegabytes":0,"japaneseObservationEntries":9,'
          '"japaneseObservationKilobytes":99999,"syncRunsPerSource":0,'
          '"audioIdleMinutes":999}',
    });

    final settings = await AppSettingsRepository(database: database).load();

    expect(settings.cacheManagement, const CacheManagementSettings());
  });

  test('retains saved custom skip durations after loading', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    await repository.setForwardSkipSeconds(45);
    await repository.setRewindSkipSeconds(10);

    final settings = await repository.load();

    expect(settings.forwardSkipSeconds, 45);
    expect(settings.rewindSkipSeconds, 10);
    await database.close();
  });

  test('restores Japanese ASMR as the default without changing the ASMR.ONE server', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);
    final repository = AppSettingsRepository(database: database);
    await repository.setSourceServer('api.asmr-200.com');
    await repository.setDefaultSource('japanese-asmr');

    final restored = await AppSettingsRepository(database: database).load();
    expect(restored.defaultSource, 'japanese-asmr');
    expect(restored.sourceServer, 'api.asmr-200.com');
  });

  test('persists recent search history', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    await repository.setRecentSearches(const [r'$age:general$', 'ASMR']);

    expect((await repository.load()).recentSearches, [
      r'$age:general$',
      'ASMR',
    ]);
    await database.close();
  });

  test('uses 15 seconds for malformed stored skip durations', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    for (final entry in const {
      'forwardSkipSeconds': 'invalid',
      'rewindSkipSeconds': '999',
    }.entries) {
      await database.database.insert('app_settings', {
        'key': entry.key,
        'value': entry.value,
      });
    }

    final settings = await AppSettingsRepository(database: database).load();

    expect(settings.forwardSkipSeconds, 15);
    expect(settings.rewindSkipSeconds, 15);
    await database.close();
  });

  test('uses 15 seconds for invalid skip duration updates', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);
    await repository.setForwardSkipSeconds(1);
    await repository.setRewindSkipSeconds(90);
    final stored = await repository.load();
    expect(stored.forwardSkipSeconds, 15);
    expect(stored.rewindSkipSeconds, 15);

    final controller = AppSettingsController(repository);
    await controller.load();
    await controller.setForwardSkipSeconds(1);
    await controller.setRewindSkipSeconds(90);
    expect(controller.settings.forwardSkipSeconds, 15);
    expect(controller.settings.rewindSkipSeconds, 15);
    final restored = await repository.load();
    expect(restored.forwardSkipSeconds, 15);
    expect(restored.rewindSkipSeconds, 15);

    controller.dispose();
    await database.close();
  });

  test('persists the selected price tag color scheme', () async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    final repository = AppSettingsRepository(database: database);

    await repository.setPriceTagColorScheme(PriceTagColorScheme.lowNoise);
    expect(
      (await repository.load()).priceTagColorScheme,
      PriceTagColorScheme.lowNoise,
    );

    await repository.setPriceTagColorScheme(PriceTagColorScheme.marketBands);
    expect(
      (await repository.load()).priceTagColorScheme,
      PriceTagColorScheme.marketBands,
    );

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

  test(
    'removes the retired subtitle setting from persisted preferences',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      await database.database.insert('app_settings', {
        'key': 'showSubtitles',
        'value': 'false',
      });

      await AppSettingsRepository(database: database).load();

      final rows = await database.database.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['showSubtitles'],
      );
      expect(rows, isEmpty);
      await database.close();
    },
  );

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
    await repository.setPlaybackSpeed(1.37);
    await repository.setVolumeMultiplier(2.4);
    await repository.setReverseChannels(true);
    await repository.setMergeChannels(true);
    await repository.setGlobalFilterText('催眠 -sample');
    await repository.setSourceServer('api.asmr-200.com');
    await repository.setPreferEffectsFolder(true);
    await repository.setPreferredAudioType('flac');
    await repository.setIgnoreAudioFocus(true);

    final restored = await repository.load();
    expect(restored.contentLanguage, 'zh-TW');
    expect(restored.defaultCloudPlaylistId, 'playlist-42');
    expect(restored.showWeeklyPopular, isFalse);
    expect(restored.showPersonalizedRecommendations, isFalse);
    expect(restored.showSimilarWorks, isFalse);
    expect(restored.playbackQuality, 'data-saving');
    expect(restored.playbackSpeed, 1.37);
    expect(restored.volumeMultiplier, 2.4);
    expect(restored.reverseChannels, isTrue);
    expect(restored.mergeChannels, isTrue);
    expect(restored.globalFilterText, '催眠 -sample');
    expect(restored.sourceServer, 'api.asmr-200.com');
    expect(restored.preferEffectsFolder, isTrue);
    expect(restored.preferredAudioType, 'flac');
    expect(restored.ignoreAudioFocus, isTrue);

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
      'recommenderUuid': 'not-a-uuid',
      'priceTagColorScheme': 'rainbow',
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
    expect(settings.sourceServer, 'api.asmr.one');
    expect(settings.preferEffectsFolder, isFalse);
    expect(settings.preferredAudioType, 'all');
    expect(settings.priceTagColorScheme, PriceTagColorScheme.fiveAnchors);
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
      await controller.setGlobalFilterText(' filter ');
      await controller.setSourceServer('api.asmr-300.com');
      await controller.setPreferEffectsFolder(true);
      await controller.setPreferredAudioType('wav');
      await controller.setPlaybackSpeed(1.234);
      await controller.setVolumeMultiplier(2.49);
      await controller.setReverseChannels(true);
      await controller.setMergeChannels(true);
      await controller.setPriceTagColorScheme(PriceTagColorScheme.marketBands);

      expect(controller.settings.contentLanguage, 'all');
      expect(controller.settings.defaultCloudPlaylistId, 'playlist-7');
      expect(controller.settings.showWeeklyPopular, isFalse);
      expect(controller.settings.showPersonalizedRecommendations, isFalse);
      expect(controller.settings.showSimilarWorks, isFalse);
      expect(controller.settings.playbackQuality, 'quality');
      expect(controller.settings.globalFilterText, ' filter ');
      expect(controller.settings.sourceServer, 'api.asmr-300.com');
      expect(controller.settings.preferEffectsFolder, isTrue);
      expect(controller.settings.preferredAudioType, 'wav');
      expect(controller.settings.playbackSpeed, 1.23);
      expect(controller.settings.volumeMultiplier, 2.5);
      expect(controller.settings.reverseChannels, isTrue);
      expect(controller.settings.mergeChannels, isTrue);
      expect(
        controller.settings.priceTagColorScheme,
        PriceTagColorScheme.marketBands,
      );
      expect(controller.settings.recommenderUuid, recommenderUuid);
      final restored = await repository.load();
      expect(restored.contentLanguage, 'all');
      expect(restored.defaultCloudPlaylistId, 'playlist-7');
      expect(restored.playbackQuality, 'quality');
      expect(restored.playbackSpeed, 1.23);
      expect(restored.volumeMultiplier, 2.5);
      expect(restored.reverseChannels, isTrue);
      expect(restored.mergeChannels, isTrue);
      expect(restored.priceTagColorScheme, PriceTagColorScheme.marketBands);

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
    'falls back to Google for the retired Bing translation setting',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      await database.database.insert('app_settings', {
        'key': 'translationProvider',
        'value': 'bing',
      });

      final settings = await AppSettingsRepository(database: database).load();

      expect(settings.translationProvider, 'google');
      await database.close();
    },
  );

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

  test(
    'does not publish settings after disposal during an in-flight load',
    () async {
      final database = await AppDatabase.openInMemory(
        factory: databaseFactoryFfi,
      );
      final pendingSettings = Completer<AppSettings>();
      final controller = AppSettingsController(
        _PendingAppSettingsRepository(
          database: database,
          pendingSettings: pendingSettings,
        ),
      );

      final loading = controller.load();
      controller.dispose();
      pendingSettings.complete(const AppSettings());

      await expectLater(loading, completes);
      await database.close();
    },
  );
}

class _PendingAppSettingsRepository extends AppSettingsRepository {
  _PendingAppSettingsRepository({
    required super.database,
    required this.pendingSettings,
  });

  final Completer<AppSettings> pendingSettings;

  @override
  Future<AppSettings> load() => pendingSettings.future;
}
