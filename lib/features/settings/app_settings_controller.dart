import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../app/screen_awake_coordinator.dart';
import '../../data/local/app_settings_repository.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/price_tag_color_scheme.dart';

class AppSettingsController extends ChangeNotifier {
  AppSettingsController(
    this.repository, {
    this.developerLogs,
    this.onCacheManagementChanged,
  });
  final AppSettingsRepository repository;
  final DeveloperLogService? developerLogs;
  final Future<void> Function(CacheManagementSettings settings)?
  onCacheManagementChanged;
  AppSettings settings = const AppSettings();
  bool loaded = false;
  bool _disposed = false;

  Future<void> load() async {
    if (_disposed) return;
    final stopwatch = Stopwatch()..start();
    try {
      settings = await repository.load();
      if (_disposed) return;
      await _applyCacheManagement(settings.cacheManagement);
      if (_disposed) return;
      await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(
        settings.keepScreenOnWhilePlaying,
      );
      if (_disposed) return;
      loaded = true;
      _logChange('loaded elapsedMs=${stopwatch.elapsedMilliseconds}');
      notifyListeners();
    } on Object catch (error, stackTrace) {
      if (_disposed) return;
      loaded = true;
      unawaited(
        developerLogs
            ?.record(
              '设置读取失败 errorType=${error.runtimeType} '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
              level: DeveloperLogLevel.warning,
              error: error,
              stackTrace: stackTrace,
            )
            .catchError((_) {}),
      );
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  Future<void> setDefaultSource(String value) async {
    await repository.setDefaultSource(value);
    settings = _copySettings(defaultSource: value);
    _logChange('defaultSource');
    notifyListeners();
  }

  Future<void> setCacheManagement(CacheManagementSettings value) async {
    final normalized = CacheManagementSettings.fromJson(value.toJson());
    await repository.setCacheManagement(normalized);
    settings = _copySettings(cacheManagement: normalized);
    await _applyCacheManagement(normalized);
    _logChange('cacheManagement');
    notifyListeners();
  }

  Future<void> _applyCacheManagement(CacheManagementSettings value) async {
    try {
      await onCacheManagementChanged?.call(value);
    } on Object catch (error, stackTrace) {
      unawaited(
        developerLogs
            ?.record(
              '缓存管理策略应用失败',
              level: DeveloperLogLevel.warning,
              error: error,
              stackTrace: stackTrace,
            )
            .catchError((_) {}),
      );
    }
  }

  Future<void> setThemeMode(String value) async {
    await repository.setThemeMode(value);
    settings = _copySettings(themeMode: value);
    _logChange('themeMode');
    notifyListeners();
  }

  Future<void> setUseDynamicColor(bool value) async {
    await repository.setUseDynamicColor(value);
    settings = _copySettings(useDynamicColor: value);
    _logChange('useDynamicColor');
    notifyListeners();
  }

  Future<void> setAutoNext(bool value) async {
    await repository.setAutoNext(value);
    settings = _copySettings(autoNext: value);
    _logChange('autoNext');
    notifyListeners();
  }

  Future<void> setForwardSkipSeconds(int value) async {
    final normalized = _skipSeconds.contains(value) ? value : 15;
    await repository.setForwardSkipSeconds(normalized);
    settings = _copySettings(forwardSkipSeconds: normalized);
    _logChange('forwardSkipSeconds');
    notifyListeners();
  }

  Future<void> setRewindSkipSeconds(int value) async {
    final normalized = _skipSeconds.contains(value) ? value : 15;
    await repository.setRewindSkipSeconds(normalized);
    settings = _copySettings(rewindSkipSeconds: normalized);
    _logChange('rewindSkipSeconds');
    notifyListeners();
  }

  Future<void> setPlaybackSpeed(double value) async {
    final normalized = _normalizePlaybackSpeed(value);
    await repository.setPlaybackSpeed(normalized);
    settings = _copySettings(playbackSpeed: normalized);
    _logChange('playbackSpeed');
    notifyListeners();
  }

  Future<void> setVolumeMultiplier(double value) async {
    final normalized = _normalizeVolumeMultiplier(value);
    await repository.setVolumeMultiplier(normalized);
    settings = _copySettings(volumeMultiplier: normalized);
    _logChange('volumeMultiplier');
    notifyListeners();
  }

  Future<void> setReverseChannels(bool value) async {
    await repository.setReverseChannels(value);
    settings = _copySettings(reverseChannels: value);
    _logChange('reverseChannels');
    notifyListeners();
  }

  Future<void> setMergeChannels(bool value) async {
    await repository.setMergeChannels(value);
    settings = _copySettings(mergeChannels: value);
    _logChange('mergeChannels');
    notifyListeners();
  }

  Future<void> setKeepScreenOnWhilePlaying(bool value) async {
    await repository.setKeepScreenOnWhilePlaying(value);
    settings = _copySettings(keepScreenOnWhilePlaying: value);
    await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(value);
    _logChange('keepScreenOnWhilePlaying');
    notifyListeners();
  }

  Future<void> setIgnoreAudioFocus(bool value) async {
    await repository.setIgnoreAudioFocus(value);
    settings = _copySettings(ignoreAudioFocus: value);
    _logChange('ignoreAudioFocus');
    notifyListeners();
  }

  Future<void> setContentLanguage(String value) async {
    final normalized = _normalizeChoice(value, _contentLanguages, 'all');
    await repository.setContentLanguage(normalized);
    settings = _copySettings(contentLanguage: normalized);
    _logChange('contentLanguage');
    notifyListeners();
  }

  Future<void> setDefaultCloudPlaylistId(String? value) async {
    final normalized = _normalizeOptionalId(value);
    await repository.setDefaultCloudPlaylistId(normalized);
    settings = _copySettings(
      defaultCloudPlaylistId: normalized,
      clearDefaultCloudPlaylistId: normalized == null,
    );
    _logChange('defaultCloudPlaylist');
    notifyListeners();
  }

  Future<void> setShowWeeklyPopular(bool value) async {
    await repository.setShowWeeklyPopular(value);
    settings = _copySettings(showWeeklyPopular: value);
    _logChange('showWeeklyPopular');
    notifyListeners();
  }

  Future<void> setShowPersonalizedRecommendations(bool value) async {
    await repository.setShowPersonalizedRecommendations(value);
    settings = _copySettings(showPersonalizedRecommendations: value);
    _logChange('showPersonalizedRecommendations');
    notifyListeners();
  }

  Future<void> setShowSimilarWorks(bool value) async {
    await repository.setShowSimilarWorks(value);
    settings = _copySettings(showSimilarWorks: value);
    _logChange('showSimilarWorks');
    notifyListeners();
  }

  Future<void> setPlaybackQuality(String value) async {
    final normalized = _normalizeChoice(value, _playbackQualities, 'quality');
    await repository.setPlaybackQuality(normalized);
    settings = _copySettings(playbackQuality: normalized);
    _logChange('playbackQuality');
    notifyListeners();
  }

  Future<void> setGlobalFilterText(String value) async {
    await repository.setGlobalFilterText(value);
    settings = _copySettings(globalFilterText: value);
    _logChange('globalFilterText');
    notifyListeners();
  }

  Future<void> setRecentSearches(List<String> value) async {
    final normalized = value
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toSet()
        .take(12)
        .toList(growable: false);
    await repository.setRecentSearches(normalized);
    settings = _copySettings(recentSearches: normalized);
    _logChange('recentSearches');
    notifyListeners();
  }

  Future<void> setSourceServer(String value) async {
    final normalized = _normalizeChoice(value, _sourceServers, 'api.asmr.one');
    await repository.setSourceServer(normalized);
    settings = _copySettings(sourceServer: normalized);
    _logChange('sourceServer');
    notifyListeners();
  }

  Future<void> setPreferEffectsFolder(bool value) async {
    await repository.setPreferEffectsFolder(value);
    settings = _copySettings(preferEffectsFolder: value);
    _logChange('preferEffectsFolder');
    notifyListeners();
  }

  Future<void> setPreferredAudioType(String value) async {
    final normalized = _normalizeChoice(value, _preferredAudioTypes, 'all');
    await repository.setPreferredAudioType(normalized);
    settings = _copySettings(preferredAudioType: normalized);
    _logChange('preferredAudioType');
    notifyListeners();
  }

  Future<void> setCardTagOrder(List<CardTagCategory> value) async {
    await repository.setCardTagOrder(value);
    settings = _copySettings(cardTagOrder: value);
    _logChange('cardTagOrder');
    notifyListeners();
  }

  Future<void> setVisibleCardTags(Set<CardTagCategory> value) async {
    await repository.setVisibleCardTags(value);
    settings = _copySettings(visibleCardTags: value);
    _logChange('visibleCardTags');
    notifyListeners();
  }

  Future<void> setCardTagColors(Map<CardTagCategory, String> value) async {
    await repository.setCardTagColors(value);
    settings = _copySettings(cardTagColors: value);
    _logChange('cardTagColors');
    notifyListeners();
  }

  Future<void> setCardValueColors(Map<String, String> value) async {
    await repository.setCardValueColors(value);
    settings = _copySettings(cardValueColors: value);
    _logChange('cardValueColors');
    notifyListeners();
  }

  Future<void> setCardMinWidth(int value) async {
    await repository.setCardMinWidth(value);
    settings = _copySettings(cardMinWidth: value.clamp(100, 250));
    _logChange('cardMinWidth');
    notifyListeners();
  }

  Future<void> setCardMinWidthLandscape(int value) async {
    await repository.setCardMinWidthLandscape(value);
    settings = _copySettings(cardMinWidthLandscape: value.clamp(150, 500));
    _logChange('cardMinWidthLandscape');
    notifyListeners();
  }

  Future<void> setShowPopularShelf(bool value) async {
    await repository.setShowPopularShelf(value);
    settings = _copySettings(showPopularShelf: value);
    _logChange('showPopularShelf');
    notifyListeners();
  }

  Future<void> setColorCardsByAge(bool value) async {
    await repository.setColorCardsByAge(value);
    settings = _copySettings(colorCardsByAge: value);
    _logChange('colorCardsByAge');
    notifyListeners();
  }

  Future<void> setPriceTagColorScheme(PriceTagColorScheme value) async {
    await repository.setPriceTagColorScheme(value);
    settings = _copySettings(priceTagColorScheme: value);
    _logChange('priceTagColorScheme');
    notifyListeners();
  }

  Future<void> setAutoTranslateCardTitles(bool value) async {
    await repository.setAutoTranslateCardTitles(value);
    settings = _copySettings(autoTranslateCardTitles: value);
    _logChange('autoTranslateCardTitles');
    notifyListeners();
  }

  Future<void> setTranslationProvider(String value) async {
    final normalized = _normalizeChoice(value, _translationProviders, 'google');
    await repository.setTranslationProvider(normalized);
    settings = _copySettings(translationProvider: normalized);
    _logChange('translationProvider');
    notifyListeners();
  }

  Future<void> setTranslationTargetLanguage(String value) async {
    final normalized = _normalizeChoice(
      value,
      _translationTargetLanguages,
      'zh-CN',
    );
    await repository.setTranslationTargetLanguage(normalized);
    settings = _copySettings(translationTargetLanguage: normalized);
    _logChange('translationTargetLanguage');
    notifyListeners();
  }

  Future<void> setTranslationBingRegion(String value) async {
    final normalized = value.trim().isEmpty ? 'global' : value.trim();
    await repository.setTranslationBingRegion(normalized);
    settings = _copySettings(translationBingRegion: normalized);
    _logChange('translationBingRegion');
    notifyListeners();
  }

  Future<void> setTranslationLlmEndpoint(String value) async {
    final normalized = value.trim();
    await repository.setTranslationLlmEndpoint(normalized);
    settings = _copySettings(translationLlmEndpoint: normalized);
    _logChange('translationLlmEndpoint');
    notifyListeners();
  }

  Future<void> setTranslationLlmModel(String value) async {
    final normalized = value.trim();
    await repository.setTranslationLlmModel(normalized);
    settings = _copySettings(translationLlmModel: normalized);
    _logChange('translationLlmModel');
    notifyListeners();
  }

  void _logChange(String field) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(logs.record('设置变更 field=$field').catchError((_) {}));
  }

  AppSettings _copySettings({
    CacheManagementSettings? cacheManagement,
    String? defaultSource,
    String? themeMode,
    bool? useDynamicColor,
    bool? autoNext,
    int? forwardSkipSeconds,
    int? rewindSkipSeconds,
    double? playbackSpeed,
    double? volumeMultiplier,
    bool? reverseChannels,
    bool? mergeChannels,
    bool? keepScreenOnWhilePlaying,
    bool? ignoreAudioFocus,
    String? contentLanguage,
    String? defaultCloudPlaylistId,
    bool clearDefaultCloudPlaylistId = false,
    bool? showWeeklyPopular,
    bool? showPersonalizedRecommendations,
    bool? showSimilarWorks,
    String? playbackQuality,
    String? globalFilterText,
    String? sourceServer,
    bool? preferEffectsFolder,
    String? preferredAudioType,
    List<CardTagCategory>? cardTagOrder,
    Set<CardTagCategory>? visibleCardTags,
    Map<CardTagCategory, String>? cardTagColors,
    Map<String, String>? cardValueColors,
    int? cardMinWidth,
    int? cardMinWidthLandscape,
    bool? showPopularShelf,
    bool? colorCardsByAge,
    PriceTagColorScheme? priceTagColorScheme,
    bool? autoTranslateCardTitles,
    String? translationProvider,
    String? translationTargetLanguage,
    String? translationBingRegion,
    String? translationLlmEndpoint,
    String? translationLlmModel,
    List<String>? recentSearches,
  }) => AppSettings(
    cacheManagement: cacheManagement ?? settings.cacheManagement,
    defaultSource: defaultSource ?? settings.defaultSource,
    themeMode: themeMode ?? settings.themeMode,
    useDynamicColor: useDynamicColor ?? settings.useDynamicColor,
    autoNext: autoNext ?? settings.autoNext,
    forwardSkipSeconds: forwardSkipSeconds ?? settings.forwardSkipSeconds,
    rewindSkipSeconds: rewindSkipSeconds ?? settings.rewindSkipSeconds,
    playbackSpeed: playbackSpeed ?? settings.playbackSpeed,
    volumeMultiplier: volumeMultiplier ?? settings.volumeMultiplier,
    reverseChannels: reverseChannels ?? settings.reverseChannels,
    mergeChannels: mergeChannels ?? settings.mergeChannels,
    keepScreenOnWhilePlaying:
        keepScreenOnWhilePlaying ?? settings.keepScreenOnWhilePlaying,
    ignoreAudioFocus: ignoreAudioFocus ?? settings.ignoreAudioFocus,
    contentLanguage: contentLanguage ?? settings.contentLanguage,
    defaultCloudPlaylistId: clearDefaultCloudPlaylistId
        ? null
        : defaultCloudPlaylistId ?? settings.defaultCloudPlaylistId,
    showWeeklyPopular: showWeeklyPopular ?? settings.showWeeklyPopular,
    showPersonalizedRecommendations:
        showPersonalizedRecommendations ??
        settings.showPersonalizedRecommendations,
    showSimilarWorks: showSimilarWorks ?? settings.showSimilarWorks,
    playbackQuality: playbackQuality ?? settings.playbackQuality,
    globalFilterText: globalFilterText ?? settings.globalFilterText,
    sourceServer: sourceServer ?? settings.sourceServer,
    preferEffectsFolder: preferEffectsFolder ?? settings.preferEffectsFolder,
    preferredAudioType: preferredAudioType ?? settings.preferredAudioType,
    recommenderUuid: settings.recommenderUuid,
    cardTagOrder: cardTagOrder ?? settings.cardTagOrder,
    visibleCardTags: visibleCardTags ?? settings.visibleCardTags,
    cardTagColors: cardTagColors ?? settings.cardTagColors,
    cardValueColors: cardValueColors ?? settings.cardValueColors,
    cardMinWidth: cardMinWidth ?? settings.cardMinWidth,
    cardMinWidthLandscape:
        cardMinWidthLandscape ?? settings.cardMinWidthLandscape,
    showPopularShelf: showPopularShelf ?? settings.showPopularShelf,
    colorCardsByAge: colorCardsByAge ?? settings.colorCardsByAge,
    priceTagColorScheme: priceTagColorScheme ?? settings.priceTagColorScheme,
    autoTranslateCardTitles:
        autoTranslateCardTitles ?? settings.autoTranslateCardTitles,
    translationProvider: translationProvider ?? settings.translationProvider,
    translationTargetLanguage:
        translationTargetLanguage ?? settings.translationTargetLanguage,
    translationBingRegion:
        translationBingRegion ?? settings.translationBingRegion,
    translationLlmEndpoint:
        translationLlmEndpoint ?? settings.translationLlmEndpoint,
    translationLlmModel: translationLlmModel ?? settings.translationLlmModel,
    recentSearches: recentSearches ?? settings.recentSearches,
  );

  String _normalizeChoice(String value, Set<String> choices, String fallback) {
    final normalized = value.trim();
    return choices.contains(normalized) ? normalized : fallback;
  }

  String? _normalizeOptionalId(String? value) {
    final id = value?.trim();
    return id == null || id.isEmpty ? null : id;
  }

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

  static const _skipSeconds = {5, 10, 15, 30, 45, 60};

  double _normalizePlaybackSpeed(double value) {
    if (!value.isFinite || value < 0.5 || value > 3.0) return 1.0;
    return (value * 100).round() / 100;
  }

  double _normalizeVolumeMultiplier(double value) {
    if (!value.isFinite || value < 1.0 || value > 8.0) return 1.0;
    return (value * 10).round() / 10;
  }
}
