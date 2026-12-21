import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../app/screen_awake_coordinator.dart';
import '../../data/local/app_settings_repository.dart';
import '../../domain/card_tag_category.dart';

class AppSettingsController extends ChangeNotifier {
  AppSettingsController(this.repository, {this.developerLogs});
  final AppSettingsRepository repository;
  final DeveloperLogService? developerLogs;
  AppSettings settings = const AppSettings();
  bool loaded = false;
  Future<void> load() async {
    settings = await repository.load();
    await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(
      settings.keepScreenOnWhilePlaying,
    );
    loaded = true;
    _logChange('loaded');
    notifyListeners();
  }

  Future<void> setDefaultSource(String value) async {
    await repository.setDefaultSource(value);
    settings = _copySettings(defaultSource: value);
    _logChange('defaultSource');
    notifyListeners();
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
    final normalized = _skipSeconds.contains(value) ? value : 30;
    await repository.setForwardSkipSeconds(normalized);
    settings = _copySettings(forwardSkipSeconds: normalized);
    _logChange('forwardSkipSeconds');
    notifyListeners();
  }

  Future<void> setRewindSkipSeconds(int value) async {
    final normalized = _skipSeconds.contains(value) ? value : 5;
    await repository.setRewindSkipSeconds(normalized);
    settings = _copySettings(rewindSkipSeconds: normalized);
    _logChange('rewindSkipSeconds');
    notifyListeners();
  }

  Future<void> setKeepScreenOnWhilePlaying(bool value) async {
    await repository.setKeepScreenOnWhilePlaying(value);
    settings = _copySettings(keepScreenOnWhilePlaying: value);
    await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(value);
    _logChange('keepScreenOnWhilePlaying');
    notifyListeners();
  }

  Future<void> setShowSubtitles(bool value) async {
    await repository.setShowSubtitles(value);
    settings = _copySettings(showSubtitles: value);
    _logChange('showSubtitles');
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

  Future<void> setBurnInProtection(bool value) async {
    await repository.setBurnInProtection(value);
    settings = _copySettings(burnInProtection: value);
    _logChange('burnInProtection');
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

  void _logChange(String field) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record('设置变更 field=$field')
          .catchError((_) {}),
    );
  }

  AppSettings _copySettings({
    String? defaultSource,
    String? themeMode,
    bool? useDynamicColor,
    bool? autoNext,
    int? forwardSkipSeconds,
    int? rewindSkipSeconds,
    bool? keepScreenOnWhilePlaying,
    bool? showSubtitles,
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
    bool? burnInProtection,
    List<CardTagCategory>? cardTagOrder,
    Set<CardTagCategory>? visibleCardTags,
    Map<CardTagCategory, String>? cardTagColors,
    Map<String, String>? cardValueColors,
    int? cardMinWidth,
    int? cardMinWidthLandscape,
    bool? showPopularShelf,
    bool? colorCardsByAge,
  }) => AppSettings(
    defaultSource: defaultSource ?? settings.defaultSource,
    themeMode: themeMode ?? settings.themeMode,
    useDynamicColor: useDynamicColor ?? settings.useDynamicColor,
    autoNext: autoNext ?? settings.autoNext,
    forwardSkipSeconds: forwardSkipSeconds ?? settings.forwardSkipSeconds,
    rewindSkipSeconds: rewindSkipSeconds ?? settings.rewindSkipSeconds,
    keepScreenOnWhilePlaying:
        keepScreenOnWhilePlaying ?? settings.keepScreenOnWhilePlaying,
    showSubtitles: showSubtitles ?? settings.showSubtitles,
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
    burnInProtection: burnInProtection ?? settings.burnInProtection,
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

  static const _skipSeconds = {5, 10, 15, 30, 45, 60};
}
