import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../domain/card_tag_category.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/price_tag_color_scheme.dart';
import 'app_database.dart';

class AppSettings {
  const AppSettings({
    this.cacheManagement = const CacheManagementSettings(),
    this.defaultSource = 'eara',
    this.themeMode = 'system',
    this.useDynamicColor = true,
    this.autoNext = true,
    this.forwardSkipSeconds = 15,
    this.rewindSkipSeconds = 15,
    this.playbackSpeed = 1.0,
    this.volumeMultiplier = 1.0,
    this.reverseChannels = false,
    this.mergeChannels = false,
    this.keepScreenOnWhilePlaying = false,
    this.ignoreAudioFocus = false,
    this.contentLanguage = 'all',
    this.defaultCloudPlaylistId,
    this.showWeeklyPopular = true,
    this.showPersonalizedRecommendations = true,
    this.showSimilarWorks = true,
    this.playbackQuality = 'quality',
    this.globalFilterText = '',
    this.sourceServer = 'api.asmr.one',
    this.preferEffectsFolder = false,
    this.preferredAudioType = 'all',
    this.recommenderUuid = '',
    this.cardTagOrder = CardTagCategory.defaults,
    this.cardTagColors = const {},
    this.cardValueColors = const {},
    this.cardMinWidth = 170,
    this.cardMinWidthLandscape = 360,
    this.showPopularShelf = true,
    this.colorCardsByAge = false,
    this.priceTagColorScheme = PriceTagColorScheme.fiveAnchors,
    this.autoTranslateCardTitles = false,
    this.translationProvider = 'google',
    this.translationTargetLanguage = 'zh-CN',
    this.translationBingRegion = 'global',
    this.translationLlmEndpoint = '',
    this.translationLlmModel = '',
    this.recentSearches = const [],
    this.visibleCardTags = const {
      CardTagCategory.tags,
      CardTagCategory.classification,
      CardTagCategory.subtitle,
      CardTagCategory.age,
      CardTagCategory.releaseDate,
      CardTagCategory.multilingual,
      CardTagCategory.duration,
      CardTagCategory.circle,
      CardTagCategory.voiceActors,
      CardTagCategory.price,
      CardTagCategory.downloads,
      CardTagCategory.averageRating,
      CardTagCategory.reviewCount,
      CardTagCategory.userRating,
    },
  });
  final CacheManagementSettings cacheManagement;
  final String defaultSource, themeMode;
  final bool useDynamicColor;
  final bool autoNext;
  final int forwardSkipSeconds;
  final int rewindSkipSeconds;
  final double playbackSpeed;
  final double volumeMultiplier;
  final bool reverseChannels;
  final bool mergeChannels;
  final bool keepScreenOnWhilePlaying;
  final bool ignoreAudioFocus;
  final String contentLanguage;
  final String? defaultCloudPlaylistId;
  final bool showWeeklyPopular;
  final bool showPersonalizedRecommendations;
  final bool showSimilarWorks;
  final String playbackQuality;
  final String globalFilterText;
  final String sourceServer;
  final bool preferEffectsFolder;
  final String preferredAudioType;
  final String recommenderUuid;
  final List<CardTagCategory> cardTagOrder;
  final Set<CardTagCategory> visibleCardTags;
  final Map<CardTagCategory, String> cardTagColors;
  final Map<String, String> cardValueColors;
  final int cardMinWidth;
  final int cardMinWidthLandscape;
  final bool showPopularShelf;
  final bool colorCardsByAge;
  final PriceTagColorScheme priceTagColorScheme;
  final bool autoTranslateCardTitles;
  final String translationProvider;
  final String translationTargetLanguage;
  final String translationBingRegion;
  final String translationLlmEndpoint;
  final String translationLlmModel;
  final List<String> recentSearches;
}

class CacheManagementSettings {
  const CacheManagementSettings({
    this.imageCacheMegabytes = 64,
    this.databaseCoverMegabytes = 16,
    this.japanesePageEntries = 24,
    this.japaneseDetailEntries = 48,
    this.japanesePageMegabytes = 4,
    this.japaneseDetailMegabytes = 6,
    this.japaneseDirectoryMegabytes = 1,
    this.japaneseObservationEntries = 2048,
    this.japaneseObservationKilobytes = 512,
    this.syncRunsPerSource = 24,
    this.audioIdleMinutes = 20,
  });

  final int imageCacheMegabytes;
  final int databaseCoverMegabytes;
  final int japanesePageEntries;
  final int japaneseDetailEntries;
  final int japanesePageMegabytes;
  final int japaneseDetailMegabytes;
  final int japaneseDirectoryMegabytes;
  final int japaneseObservationEntries;
  final int japaneseObservationKilobytes;
  final int syncRunsPerSource;
  final int audioIdleMinutes;

  static const imageCacheChoices = [32, 64, 128, 256];
  static const databaseCoverChoices = [8, 16, 32, 64];
  static const japanesePageEntryChoices = [12, 24, 48, 96];
  static const japaneseDetailEntryChoices = [24, 48, 96, 192];
  static const japanesePageMegabyteChoices = [2, 4, 8, 16];
  static const japaneseDetailMegabyteChoices = [3, 6, 12, 24];
  static const japaneseDirectoryMegabyteChoices = [1, 2, 4];
  static const japaneseObservationEntryChoices = [512, 1024, 2048, 4096];
  static const japaneseObservationKilobyteChoices = [128, 256, 512, 1024];
  static const syncRunChoices = [10, 24, 50, 100];
  static const audioIdleMinuteChoices = [5, 20, 60];

  CacheManagementSettings copyWith({
    int? imageCacheMegabytes,
    int? databaseCoverMegabytes,
    int? japanesePageEntries,
    int? japaneseDetailEntries,
    int? japanesePageMegabytes,
    int? japaneseDetailMegabytes,
    int? japaneseDirectoryMegabytes,
    int? japaneseObservationEntries,
    int? japaneseObservationKilobytes,
    int? syncRunsPerSource,
    int? audioIdleMinutes,
  }) => CacheManagementSettings(
    imageCacheMegabytes: imageCacheMegabytes ?? this.imageCacheMegabytes,
    databaseCoverMegabytes:
        databaseCoverMegabytes ?? this.databaseCoverMegabytes,
    japanesePageEntries: japanesePageEntries ?? this.japanesePageEntries,
    japaneseDetailEntries: japaneseDetailEntries ?? this.japaneseDetailEntries,
    japanesePageMegabytes: japanesePageMegabytes ?? this.japanesePageMegabytes,
    japaneseDetailMegabytes:
        japaneseDetailMegabytes ?? this.japaneseDetailMegabytes,
    japaneseDirectoryMegabytes:
        japaneseDirectoryMegabytes ?? this.japaneseDirectoryMegabytes,
    japaneseObservationEntries:
        japaneseObservationEntries ?? this.japaneseObservationEntries,
    japaneseObservationKilobytes:
        japaneseObservationKilobytes ?? this.japaneseObservationKilobytes,
    syncRunsPerSource: syncRunsPerSource ?? this.syncRunsPerSource,
    audioIdleMinutes: audioIdleMinutes ?? this.audioIdleMinutes,
  );

  Map<String, Object> toJson() => {
    'imageCacheMegabytes': imageCacheMegabytes,
    'databaseCoverMegabytes': databaseCoverMegabytes,
    'japanesePageEntries': japanesePageEntries,
    'japaneseDetailEntries': japaneseDetailEntries,
    'japanesePageMegabytes': japanesePageMegabytes,
    'japaneseDetailMegabytes': japaneseDetailMegabytes,
    'japaneseDirectoryMegabytes': japaneseDirectoryMegabytes,
    'japaneseObservationEntries': japaneseObservationEntries,
    'japaneseObservationKilobytes': japaneseObservationKilobytes,
    'syncRunsPerSource': syncRunsPerSource,
    'audioIdleMinutes': audioIdleMinutes,
  };

  factory CacheManagementSettings.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return const CacheManagementSettings();
    const defaults = CacheManagementSettings();
    int pick(String key, List<int> choices, int fallback) {
      final candidate = value[key];
      return candidate is int && choices.contains(candidate)
          ? candidate
          : fallback;
    }

    return CacheManagementSettings(
      imageCacheMegabytes: pick(
        'imageCacheMegabytes',
        imageCacheChoices,
        defaults.imageCacheMegabytes,
      ),
      databaseCoverMegabytes: pick(
        'databaseCoverMegabytes',
        databaseCoverChoices,
        defaults.databaseCoverMegabytes,
      ),
      japanesePageEntries: pick(
        'japanesePageEntries',
        japanesePageEntryChoices,
        defaults.japanesePageEntries,
      ),
      japaneseDetailEntries: pick(
        'japaneseDetailEntries',
        japaneseDetailEntryChoices,
        defaults.japaneseDetailEntries,
      ),
      japanesePageMegabytes: pick(
        'japanesePageMegabytes',
        japanesePageMegabyteChoices,
        defaults.japanesePageMegabytes,
      ),
      japaneseDetailMegabytes: pick(
        'japaneseDetailMegabytes',
        japaneseDetailMegabyteChoices,
        defaults.japaneseDetailMegabytes,
      ),
      japaneseDirectoryMegabytes: pick(
        'japaneseDirectoryMegabytes',
        japaneseDirectoryMegabyteChoices,
        defaults.japaneseDirectoryMegabytes,
      ),
      japaneseObservationEntries: pick(
        'japaneseObservationEntries',
        japaneseObservationEntryChoices,
        defaults.japaneseObservationEntries,
      ),
      japaneseObservationKilobytes: pick(
        'japaneseObservationKilobytes',
        japaneseObservationKilobyteChoices,
        defaults.japaneseObservationKilobytes,
      ),
      syncRunsPerSource: pick(
        'syncRunsPerSource',
        syncRunChoices,
        defaults.syncRunsPerSource,
      ),
      audioIdleMinutes: pick(
        'audioIdleMinutes',
        audioIdleMinuteChoices,
        defaults.audioIdleMinutes,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CacheManagementSettings &&
      imageCacheMegabytes == other.imageCacheMegabytes &&
      databaseCoverMegabytes == other.databaseCoverMegabytes &&
      japanesePageEntries == other.japanesePageEntries &&
      japaneseDetailEntries == other.japaneseDetailEntries &&
      japanesePageMegabytes == other.japanesePageMegabytes &&
      japaneseDetailMegabytes == other.japaneseDetailMegabytes &&
      japaneseDirectoryMegabytes == other.japaneseDirectoryMegabytes &&
      japaneseObservationEntries == other.japaneseObservationEntries &&
      japaneseObservationKilobytes == other.japaneseObservationKilobytes &&
      syncRunsPerSource == other.syncRunsPerSource &&
      audioIdleMinutes == other.audioIdleMinutes;

  @override
  int get hashCode => Object.hash(
    imageCacheMegabytes,
    databaseCoverMegabytes,
    japanesePageEntries,
    japaneseDetailEntries,
    japanesePageMegabytes,
    japaneseDetailMegabytes,
    japaneseDirectoryMegabytes,
    japaneseObservationEntries,
    japaneseObservationKilobytes,
    syncRunsPerSource,
    audioIdleMinutes,
  );
}

class AppSettingsRepository {
  AppSettingsRepository({required AppDatabase database})
    : _db = database.database;
  final Database _db;
  Future<AppSettings> load() async {
    final rows = await _db.query('app_settings');
    final values = {
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
    if (values.containsKey('showSubtitles')) {
      await _db.delete(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['showSubtitles'],
      );
    }
    final order = _parseCategories(values['cardTagOrder']);
    final visible = _parseCategories(values['visibleCardTags']);
    if (values.containsKey('visibleCardTags') &&
        (int.tryParse(values['cardTagVisibilityVersion'] ?? '') ?? 0) < 1) {
      // Older settings stored the categories that existed at the time. Keep
      // those choices and reveal fields added by the newer metadata model.
      visible
        ..add(CardTagCategory.circle)
        ..add(CardTagCategory.classification);
      final visibleValue = visible.map((category) => category.key).join(',');
      await _db.transaction((txn) async {
        await txn.insert('app_settings', {
          'key': 'visibleCardTags',
          'value': visibleValue,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('app_settings', {
          'key': 'cardTagVisibilityVersion',
          'value': '1',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
    }
    final colors = _parseCardTagColors(values['cardTagColors']);
    final valueColors = _parseCardValueColors(values['cardValueColors']);
    CacheManagementSettings cacheManagement;
    try {
      cacheManagement = CacheManagementSettings.fromJson(
        jsonDecode(values['cacheManagement'] ?? ''),
      );
    } on FormatException {
      cacheManagement = const CacheManagementSettings();
    }
    final recommenderUuid = await _loadOrCreateRecommenderUuid(
      values['recommenderUuid'],
    );
    return AppSettings(
      cacheManagement: cacheManagement,
      defaultSource: _parseChoice(values['defaultSource'], const {
        'eara',
        'asmr-one',
        japaneseAsmrSourceKey,
      }, fallback: 'eara'),
      themeMode: ['system', 'light', 'dark'].contains(values['themeMode'])
          ? values['themeMode']!
          : 'system',
      useDynamicColor: values['useDynamicColor'] != 'false',
      autoNext: values['autoNext'] != 'false',
      forwardSkipSeconds: _parseSkipSeconds(
        values['forwardSkipSeconds'],
        fallback: 15,
      ),
      rewindSkipSeconds: _parseSkipSeconds(
        values['rewindSkipSeconds'],
        fallback: 15,
      ),
      playbackSpeed: _parsePlaybackSpeed(values['playbackSpeed']),
      volumeMultiplier: _parseVolumeMultiplier(values['volumeMultiplier']),
      reverseChannels: _parseBool(values['reverseChannels'], fallback: false),
      mergeChannels: _parseBool(values['mergeChannels'], fallback: false),
      keepScreenOnWhilePlaying: values['keepScreenOnWhilePlaying'] == 'true',
      ignoreAudioFocus: _parseBool(values['ignoreAudioFocus'], fallback: false),
      contentLanguage: _parseChoice(
        values['contentLanguage'],
        _contentLanguages,
        fallback: 'all',
      ),
      defaultCloudPlaylistId: _parseOptionalId(
        values['defaultCloudPlaylistId'],
      ),
      showWeeklyPopular: _parseBool(
        values['showWeeklyPopular'],
        fallback: true,
      ),
      showPersonalizedRecommendations: _parseBool(
        values['showPersonalizedRecommendations'],
        fallback: true,
      ),
      showSimilarWorks: _parseBool(values['showSimilarWorks'], fallback: true),
      playbackQuality: _parseChoice(
        values['playbackQuality'],
        _playbackQualities,
        fallback: 'quality',
      ),
      globalFilterText: values['globalFilterText'] ?? '',
      sourceServer: _parseChoice(
        values['sourceServer'],
        _sourceServers,
        fallback: 'api.asmr.one',
      ),
      preferEffectsFolder: _parseBool(
        values['preferEffectsFolder'],
        fallback: false,
      ),
      preferredAudioType: _parseChoice(
        values['preferredAudioType'],
        _preferredAudioTypes,
        fallback: 'all',
      ),
      recommenderUuid: recommenderUuid,
      cardTagOrder: [
        ...order,
        ...CardTagCategory.defaults.where(
          (category) => !order.contains(category),
        ),
      ],
      visibleCardTags: values.containsKey('visibleCardTags')
          ? visible.toSet()
          : CardTagCategory.defaults.toSet(),
      cardTagColors: colors,
      cardValueColors: valueColors,
      cardMinWidth: _parseCardMinWidth(values['cardMinWidth']),
      cardMinWidthLandscape: _parseCardMinWidthLandscape(
        values['cardMinWidthLandscape'],
      ),
      showPopularShelf: values['showPopularShelf'] != 'false',
      colorCardsByAge: values['colorCardsByAge'] == 'true',
      priceTagColorScheme: PriceTagColorScheme.fromStorageKey(
        values['priceTagColorScheme'],
      ),
      autoTranslateCardTitles: values['autoTranslateCardTitles'] == 'true',
      translationProvider: _parseChoice(
        values['translationProvider'],
        _translationProviders,
        fallback: 'google',
      ),
      translationTargetLanguage: _parseChoice(
        values['translationTargetLanguage'],
        _translationTargetLanguages,
        fallback: 'zh-CN',
      ),
      translationBingRegion:
          values['translationBingRegion']?.trim().isNotEmpty == true
          ? values['translationBingRegion']!.trim()
          : 'global',
      translationLlmEndpoint: values['translationLlmEndpoint']?.trim() ?? '',
      translationLlmModel: values['translationLlmModel']?.trim() ?? '',
      recentSearches: _parseRecentSearches(values['recentSearches']),
    );
  }

  Future<void> setDefaultSource(String value) => _set('defaultSource', value);
  Future<void> setCacheManagement(CacheManagementSettings value) =>
      _set('cacheManagement', jsonEncode(value.toJson()));
  Future<void> setThemeMode(String value) => _set('themeMode', value);
  Future<void> setUseDynamicColor(bool value) =>
      _set('useDynamicColor', '$value');
  Future<void> setAutoNext(bool value) => _set('autoNext', '$value');
  Future<void> setForwardSkipSeconds(int value) => _set(
    'forwardSkipSeconds',
    _validSkipSeconds.contains(value) ? '$value' : '15',
  );
  Future<void> setRewindSkipSeconds(int value) => _set(
    'rewindSkipSeconds',
    _validSkipSeconds.contains(value) ? '$value' : '15',
  );
  Future<void> setPlaybackSpeed(double value) =>
      _set('playbackSpeed', _formatPlaybackSpeed(value));
  Future<void> setVolumeMultiplier(double value) =>
      _set('volumeMultiplier', _formatVolumeMultiplier(value));
  Future<void> setReverseChannels(bool value) =>
      _set('reverseChannels', '$value');
  Future<void> setMergeChannels(bool value) => _set('mergeChannels', '$value');
  Future<void> setKeepScreenOnWhilePlaying(bool value) =>
      _set('keepScreenOnWhilePlaying', '$value');
  Future<void> setIgnoreAudioFocus(bool value) =>
      _set('ignoreAudioFocus', '$value');
  Future<void> setContentLanguage(String value) => _set(
    'contentLanguage',
    _normalizeChoice(value, _contentLanguages, fallback: 'all'),
  );
  Future<void> setDefaultCloudPlaylistId(String? value) =>
      _set('defaultCloudPlaylistId', _normalizeOptionalId(value) ?? '');
  Future<void> setShowWeeklyPopular(bool value) =>
      _set('showWeeklyPopular', '$value');
  Future<void> setShowPersonalizedRecommendations(bool value) =>
      _set('showPersonalizedRecommendations', '$value');
  Future<void> setShowSimilarWorks(bool value) =>
      _set('showSimilarWorks', '$value');
  Future<void> setPlaybackQuality(String value) => _set(
    'playbackQuality',
    _normalizeChoice(value, _playbackQualities, fallback: 'quality'),
  );
  Future<void> setGlobalFilterText(String value) =>
      _set('globalFilterText', value);
  Future<void> setRecentSearches(List<String> value) =>
      _set('recentSearches', jsonEncode(value));
  Future<void> setSourceServer(String value) => _set(
    'sourceServer',
    _normalizeChoice(value, _sourceServers, fallback: 'api.asmr.one'),
  );
  Future<void> setPreferEffectsFolder(bool value) =>
      _set('preferEffectsFolder', '$value');
  Future<void> setPreferredAudioType(String value) => _set(
    'preferredAudioType',
    _normalizeChoice(value, _preferredAudioTypes, fallback: 'all'),
  );
  Future<void> setCardTagOrder(List<CardTagCategory> value) =>
      _set('cardTagOrder', value.map((category) => category.key).join(','));
  Future<void> setVisibleCardTags(Set<CardTagCategory> value) =>
      _db.transaction((txn) async {
        await txn.insert('app_settings', {
          'key': 'visibleCardTags',
          'value': value.map((category) => category.key).join(','),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('app_settings', {
          'key': 'cardTagVisibilityVersion',
          'value': '1',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
  Future<void> setCardTagColors(Map<CardTagCategory, String> value) => _set(
    'cardTagColors',
    jsonEncode({
      for (final entry in value.entries)
        if (_validColorRole(entry.value)) entry.key.key: entry.value,
    }),
  );
  Future<void> setCardValueColors(Map<String, String> value) => _set(
    'cardValueColors',
    jsonEncode({
      for (final entry in value.entries)
        if (entry.key.trim().isNotEmpty && _validColorRole(entry.value))
          entry.key: entry.value,
    }),
  );
  Future<void> setCardMinWidth(int value) =>
      _set('cardMinWidth', value.clamp(100, 250).toString());
  Future<void> setCardMinWidthLandscape(int value) =>
      _set('cardMinWidthLandscape', value.clamp(150, 500).toString());
  Future<void> setShowPopularShelf(bool value) =>
      _set('showPopularShelf', '$value');
  Future<void> setColorCardsByAge(bool value) =>
      _set('colorCardsByAge', '$value');
  Future<void> setPriceTagColorScheme(PriceTagColorScheme value) =>
      _set('priceTagColorScheme', value.key);
  Future<void> setAutoTranslateCardTitles(bool value) =>
      _set('autoTranslateCardTitles', '$value');
  Future<void> setTranslationProvider(String value) => _set(
    'translationProvider',
    _normalizeChoice(value, _translationProviders, fallback: 'google'),
  );
  Future<void> setTranslationTargetLanguage(String value) => _set(
    'translationTargetLanguage',
    _normalizeChoice(value, _translationTargetLanguages, fallback: 'zh-CN'),
  );
  Future<void> setTranslationBingRegion(String value) => _set(
    'translationBingRegion',
    value.trim().isEmpty ? 'global' : value.trim(),
  );
  Future<void> setTranslationLlmEndpoint(String value) =>
      _set('translationLlmEndpoint', value.trim());
  Future<void> setTranslationLlmModel(String value) =>
      _set('translationLlmModel', value.trim());

  int _parseCardMinWidth(String? value) =>
      (int.tryParse(value ?? '') ?? 170).clamp(100, 250);
  int _parseCardMinWidthLandscape(String? value) =>
      (int.tryParse(value ?? '') ?? 360).clamp(150, 500);
  static const _validSkipSeconds = {5, 10, 15, 30, 45, 60};
  static const _contentLanguages = {'all', 'ja', 'zh-CN', 'zh-TW', 'en'};
  static const _playbackQualities = {'quality', 'data-saving'};
  static const _sourceServers = {
    'api.asmr.one',
    'api.asmr-100.com',
    'api.asmr-200.com',
    'api.asmr-300.com',
  };
  static const _preferredAudioTypes = {
    'all',
    'mp3',
    'flac',
    'wav',
    'opus',
    'm4a',
    'aac',
  };
  static const _translationProviders = {
    'google',
    'caiyun',
    'openai-compatible',
  };
  static const _translationTargetLanguages = {'zh-CN', 'zh-TW', 'en'};
  static final _recommenderUuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  String _parseChoice(
    String? value,
    Set<String> choices, {
    required String fallback,
  }) => _normalizeChoice(value ?? '', choices, fallback: fallback);

  String _normalizeChoice(
    String value,
    Set<String> choices, {
    required String fallback,
  }) => choices.contains(value.trim()) ? value.trim() : fallback;

  bool _parseBool(String? value, {required bool fallback}) => switch (value) {
    'true' => true,
    'false' => false,
    _ => fallback,
  };

  String? _parseOptionalId(String? value) => _normalizeOptionalId(value);

  List<String> _parseRecentSearches(String? value) {
    if (value == null || value.isEmpty) return const [];
    try {
      final decoded = jsonDecode(value);
      if (decoded is! List) return const [];
      return decoded
          .whereType<String>()
          .map((entry) => entry.trim())
          .where((entry) => entry.isNotEmpty)
          .take(12)
          .toList(growable: false);
    } on FormatException {
      return const [];
    }
  }

  String? _normalizeOptionalId(String? value) {
    final id = value?.trim();
    return id == null || id.isEmpty ? null : id;
  }

  String? _parseRecommenderUuid(String? value) {
    final uuid = value?.trim().toLowerCase();
    return uuid != null && _recommenderUuidPattern.hasMatch(uuid) ? uuid : null;
  }

  Future<String> _loadOrCreateRecommenderUuid(String? loadedValue) async {
    final loadedUuid = _parseRecommenderUuid(loadedValue);
    if (loadedUuid != null) {
      if (loadedValue != loadedUuid) {
        await _set('recommenderUuid', loadedUuid);
      }
      return loadedUuid;
    }
    return _db.transaction((txn) async {
      final rows = await txn.query(
        'app_settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: ['recommenderUuid'],
      );
      final storedValue = rows.isEmpty ? null : rows.single['value'] as String?;
      final storedUuid = _parseRecommenderUuid(storedValue);
      if (storedUuid != null) {
        if (storedValue != storedUuid) {
          await txn.insert('app_settings', {
            'key': 'recommenderUuid',
            'value': storedUuid,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        return storedUuid;
      }

      final generated = _createRecommenderUuid();
      await txn.insert('app_settings', {
        'key': 'recommenderUuid',
        'value': generated,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return generated;
    });
  }

  String _createRecommenderUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  int _parseSkipSeconds(String? value, {required int fallback}) {
    final seconds = int.tryParse(value ?? '');
    return seconds != null && _validSkipSeconds.contains(seconds)
        ? seconds
        : fallback;
  }

  double _parsePlaybackSpeed(String? value) {
    final speed = double.tryParse(value ?? '');
    return speed != null && speed.isFinite && speed >= 0.5 && speed <= 3.0
        ? _round(speed, 2)
        : 1.0;
  }

  double _parseVolumeMultiplier(String? value) {
    final multiplier = double.tryParse(value ?? '');
    return multiplier != null &&
            multiplier.isFinite &&
            multiplier >= 1.0 &&
            multiplier <= 8.0
        ? _round(multiplier, 1)
        : 1.0;
  }

  String _formatPlaybackSpeed(double value) {
    final normalized = value.isFinite && value >= 0.5 && value <= 3.0
        ? _round(value, 2)
        : 1.0;
    return normalized.toStringAsFixed(2);
  }

  String _formatVolumeMultiplier(double value) {
    final normalized = value.isFinite && value >= 1.0 && value <= 8.0
        ? _round(value, 1)
        : 1.0;
    return normalized.toStringAsFixed(1);
  }

  double _round(double value, int decimals) {
    final factor = pow(10, decimals).toDouble();
    return (value * factor).round() / factor;
  }

  Map<CardTagCategory, String> _parseCardTagColors(String? value) {
    if (value == null || value.isEmpty) return const {};
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return const {};
      final result = <CardTagCategory, String>{};
      for (final entry in decoded.entries) {
        final category = CardTagCategory.fromKey(entry.key);
        final role = entry.value;
        if (category != null && role is String && _validColorRole(role)) {
          result[category] = role;
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }

  Map<String, String> _parseCardValueColors(String? value) {
    if (value == null || value.isEmpty) return const {};
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.key.trim().isNotEmpty &&
              entry.value is String &&
              _validColorRole(entry.value as String))
            entry.key: entry.value! as String,
      };
    } on FormatException {
      return const {};
    }
  }

  bool _validColorRole(String role) => const {
    'system',
    'primary',
    'secondary',
    'tertiary',
    'error',
  }.contains(role);

  List<CardTagCategory> _parseCategories(String? value) {
    if (value == null || value.isEmpty) return const [];
    return value
        .split(',')
        .map(CardTagCategory.fromKey)
        .whereType<CardTagCategory>()
        .toSet()
        .toList();
  }

  Future<void> _set(String key, String value) => _db.insert('app_settings', {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
