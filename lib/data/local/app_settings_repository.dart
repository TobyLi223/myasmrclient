import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../domain/card_tag_category.dart';
import 'app_database.dart';

class AppSettings {
  const AppSettings({
    this.defaultSource = 'eara',
    this.themeMode = 'system',
    this.useDynamicColor = true,
    this.autoNext = true,
    this.forwardSkipSeconds = 30,
    this.rewindSkipSeconds = 5,
    this.keepScreenOnWhilePlaying = false,
    this.showSubtitles = false,
    this.contentLanguage = 'all',
    this.defaultCloudPlaylistId,
    this.showWeeklyPopular = true,
    this.showPersonalizedRecommendations = true,
    this.showSimilarWorks = true,
    this.playbackQuality = 'quality',
    this.playerStyle = 'new',
    this.globalFilterText = '',
    this.subtitleBodySearchEnabled = false,
    this.sourceServer = 'api.asmr.one',
    this.preferEffectsFolder = false,
    this.preferredAudioType = 'all',
    this.burnInProtection = true,
    this.recommenderUuid = '',
    this.cardTagOrder = CardTagCategory.defaults,
    this.cardTagColors = const {},
    this.cardValueColors = const {},
    this.cardMinWidth = 170,
    this.cardMinWidthLandscape = 360,
    this.useListLayout = false,
    this.showPopularShelf = true,
    this.colorCardsByAge = false,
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
  final String defaultSource, themeMode;
  final bool useDynamicColor;
  final bool autoNext;
  final int forwardSkipSeconds;
  final int rewindSkipSeconds;
  final bool keepScreenOnWhilePlaying;
  final bool showSubtitles;
  final String contentLanguage;
  final String? defaultCloudPlaylistId;
  final bool showWeeklyPopular;
  final bool showPersonalizedRecommendations;
  final bool showSimilarWorks;
  final String playbackQuality;
  final String playerStyle;
  final String globalFilterText;
  final bool subtitleBodySearchEnabled;
  final String sourceServer;
  final bool preferEffectsFolder;
  final String preferredAudioType;
  final bool burnInProtection;
  final String recommenderUuid;
  final List<CardTagCategory> cardTagOrder;
  final Set<CardTagCategory> visibleCardTags;
  final Map<CardTagCategory, String> cardTagColors;
  final Map<String, String> cardValueColors;
  final int cardMinWidth;
  final int cardMinWidthLandscape;
  final bool useListLayout;
  final bool showPopularShelf;
  final bool colorCardsByAge;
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
    final recommenderUuid = await _loadOrCreateRecommenderUuid(
      values['recommenderUuid'],
    );
    return AppSettings(
      defaultSource: values['defaultSource'] == 'asmr-one'
          ? 'asmr-one'
          : 'eara',
      themeMode: ['system', 'light', 'dark'].contains(values['themeMode'])
          ? values['themeMode']!
          : 'system',
      useDynamicColor: values['useDynamicColor'] != 'false',
      autoNext: values['autoNext'] != 'false',
      forwardSkipSeconds: _parseSkipSeconds(
        values['forwardSkipSeconds'],
        fallback: 30,
      ),
      rewindSkipSeconds: _parseSkipSeconds(
        values['rewindSkipSeconds'],
        fallback: 5,
      ),
      keepScreenOnWhilePlaying: values['keepScreenOnWhilePlaying'] == 'true',
      showSubtitles: values['showSubtitles'] == 'true',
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
      playerStyle: _parseChoice(
        values['playerStyle'],
        _playerStyles,
        fallback: 'new',
      ),
      globalFilterText: values['globalFilterText'] ?? '',
      subtitleBodySearchEnabled: _parseBool(
        values['subtitleBodySearchEnabled'],
        fallback: false,
      ),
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
      burnInProtection: _parseBool(values['burnInProtection'], fallback: true),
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
      useListLayout: values['useListLayout'] == 'true',
      showPopularShelf: values['showPopularShelf'] != 'false',
      colorCardsByAge: values['colorCardsByAge'] == 'true',
    );
  }

  Future<void> setDefaultSource(String value) => _set('defaultSource', value);
  Future<void> setThemeMode(String value) => _set('themeMode', value);
  Future<void> setUseDynamicColor(bool value) =>
      _set('useDynamicColor', '$value');
  Future<void> setAutoNext(bool value) => _set('autoNext', '$value');
  Future<void> setForwardSkipSeconds(int value) => _set(
    'forwardSkipSeconds',
    _validSkipSeconds.contains(value) ? '$value' : '30',
  );
  Future<void> setRewindSkipSeconds(int value) => _set(
    'rewindSkipSeconds',
    _validSkipSeconds.contains(value) ? '$value' : '5',
  );
  Future<void> setKeepScreenOnWhilePlaying(bool value) =>
      _set('keepScreenOnWhilePlaying', '$value');
  Future<void> setShowSubtitles(bool value) => _set('showSubtitles', '$value');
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
  Future<void> setPlayerStyle(String value) => _set(
    'playerStyle',
    _normalizeChoice(value, _playerStyles, fallback: 'new'),
  );
  Future<void> setGlobalFilterText(String value) =>
      _set('globalFilterText', value);
  Future<void> setSubtitleBodySearchEnabled(bool value) =>
      _set('subtitleBodySearchEnabled', '$value');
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
  Future<void> setBurnInProtection(bool value) =>
      _set('burnInProtection', '$value');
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
  Future<void> setUseListLayout(bool value) => _set('useListLayout', '$value');
  Future<void> setShowPopularShelf(bool value) =>
      _set('showPopularShelf', '$value');
  Future<void> setColorCardsByAge(bool value) =>
      _set('colorCardsByAge', '$value');

  int _parseCardMinWidth(String? value) =>
      (int.tryParse(value ?? '') ?? 170).clamp(100, 250);
  int _parseCardMinWidthLandscape(String? value) =>
      (int.tryParse(value ?? '') ?? 360).clamp(150, 500);
  static const _validSkipSeconds = {5, 10, 15, 30, 45, 60};
  static const _contentLanguages = {'all', 'ja', 'zh-CN', 'zh-TW', 'en'};
  static const _playbackQualities = {'quality', 'data-saving'};
  static const _playerStyles = {'new', 'compact'};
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
