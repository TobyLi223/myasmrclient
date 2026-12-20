import 'package:flutter/foundation.dart';

import '../../app/screen_awake_coordinator.dart';
import '../../data/local/app_settings_repository.dart';
import '../../domain/card_tag_category.dart';

class AppSettingsController extends ChangeNotifier {
  AppSettingsController(this.repository);
  final AppSettingsRepository repository;
  AppSettings settings = const AppSettings();
  bool loaded = false;
  Future<void> load() async {
    settings = await repository.load();
    await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(
      settings.keepScreenOnWhilePlaying,
    );
    loaded = true;
    notifyListeners();
  }

  Future<void> setDefaultSource(String value) async {
    await repository.setDefaultSource(value);
    settings = _copySettings(defaultSource: value);
    notifyListeners();
  }

  Future<void> setThemeMode(String value) async {
    await repository.setThemeMode(value);
    settings = _copySettings(themeMode: value);
    notifyListeners();
  }

  Future<void> setUseDynamicColor(bool value) async {
    await repository.setUseDynamicColor(value);
    settings = _copySettings(useDynamicColor: value);
    notifyListeners();
  }

  Future<void> setAutoNext(bool value) async {
    await repository.setAutoNext(value);
    settings = _copySettings(autoNext: value);
    notifyListeners();
  }

  Future<void> setForwardSkipSeconds(int value) async {
    final normalized = _skipSeconds.contains(value) ? value : 30;
    await repository.setForwardSkipSeconds(normalized);
    settings = _copySettings(forwardSkipSeconds: normalized);
    notifyListeners();
  }

  Future<void> setRewindSkipSeconds(int value) async {
    final normalized = _skipSeconds.contains(value) ? value : 5;
    await repository.setRewindSkipSeconds(normalized);
    settings = _copySettings(rewindSkipSeconds: normalized);
    notifyListeners();
  }

  Future<void> setKeepScreenOnWhilePlaying(bool value) async {
    await repository.setKeepScreenOnWhilePlaying(value);
    settings = _copySettings(keepScreenOnWhilePlaying: value);
    await ScreenAwakeCoordinator.instance.setKeepScreenOnWhilePlaying(value);
    notifyListeners();
  }

  Future<void> setShowSubtitles(bool value) async {
    await repository.setShowSubtitles(value);
    settings = _copySettings(showSubtitles: value);
    notifyListeners();
  }

  Future<void> setContentLanguage(String value) async {
    final normalized = _normalizeChoice(value, _contentLanguages, 'all');
    await repository.setContentLanguage(normalized);
    settings = _copySettings(contentLanguage: normalized);
    notifyListeners();
  }

  Future<void> setDefaultCloudPlaylistId(String? value) async {
    final normalized = _normalizeOptionalId(value);
    await repository.setDefaultCloudPlaylistId(normalized);
    settings = _copySettings(
      defaultCloudPlaylistId: normalized,
      clearDefaultCloudPlaylistId: normalized == null,
    );
    notifyListeners();
  }

  Future<void> setShowWeeklyPopular(bool value) async {
    await repository.setShowWeeklyPopular(value);
    settings = _copySettings(showWeeklyPopular: value);
    notifyListeners();
  }

  Future<void> setShowPersonalizedRecommendations(bool value) async {
    await repository.setShowPersonalizedRecommendations(value);
    settings = _copySettings(showPersonalizedRecommendations: value);
    notifyListeners();
  }

  Future<void> setShowSimilarWorks(bool value) async {
    await repository.setShowSimilarWorks(value);
    settings = _copySettings(showSimilarWorks: value);
    notifyListeners();
  }

  Future<void> setPlaybackQuality(String value) async {
    final normalized = _normalizeChoice(value, _playbackQualities, 'quality');
    await repository.setPlaybackQuality(normalized);
    settings = _copySettings(playbackQuality: normalized);
    notifyListeners();
  }

  Future<void> setPlayerStyle(String value) async {
    final normalized = _normalizeChoice(value, _playerStyles, 'new');
    await repository.setPlayerStyle(normalized);
    settings = _copySettings(playerStyle: normalized);
    notifyListeners();
  }

  Future<void> setGlobalFilterText(String value) async {
    await repository.setGlobalFilterText(value);
    settings = _copySettings(globalFilterText: value);
    notifyListeners();
  }

  Future<void> setSubtitleBodySearchEnabled(bool value) async {
    await repository.setSubtitleBodySearchEnabled(value);
    settings = _copySettings(subtitleBodySearchEnabled: value);
    notifyListeners();
  }

  Future<void> setSourceServer(String value) async {
    final normalized = _normalizeChoice(value, _sourceServers, 'api.asmr.one');
    await repository.setSourceServer(normalized);
    settings = _copySettings(sourceServer: normalized);
    notifyListeners();
  }

  Future<void> setPreferEffectsFolder(bool value) async {
    await repository.setPreferEffectsFolder(value);
    settings = _copySettings(preferEffectsFolder: value);
    notifyListeners();
  }

  Future<void> setPreferredAudioType(String value) async {
    final normalized = _normalizeChoice(value, _preferredAudioTypes, 'all');
    await repository.setPreferredAudioType(normalized);
    settings = _copySettings(preferredAudioType: normalized);
    notifyListeners();
  }

  Future<void> setBurnInProtection(bool value) async {
    await repository.setBurnInProtection(value);
    settings = _copySettings(burnInProtection: value);
    notifyListeners();
  }

  Future<void> setCardTagOrder(List<CardTagCategory> value) async {
    await repository.setCardTagOrder(value);
    settings = _copySettings(cardTagOrder: value);
    notifyListeners();
  }

  Future<void> setVisibleCardTags(Set<CardTagCategory> value) async {
    await repository.setVisibleCardTags(value);
    settings = _copySettings(visibleCardTags: value);
    notifyListeners();
  }

  Future<void> setCardTagColors(Map<CardTagCategory, String> value) async {
    await repository.setCardTagColors(value);
    settings = _copySettings(cardTagColors: value);
    notifyListeners();
  }

  Future<void> setCardValueColors(Map<String, String> value) async {
    await repository.setCardValueColors(value);
    settings = _copySettings(cardValueColors: value);
    notifyListeners();
  }

  Future<void> setCardMinWidth(int value) async {
    await repository.setCardMinWidth(value);
    settings = _copySettings(cardMinWidth: value.clamp(100, 250));
    notifyListeners();
  }

  Future<void> setCardMinWidthLandscape(int value) async {
    await repository.setCardMinWidthLandscape(value);
    settings = _copySettings(cardMinWidthLandscape: value.clamp(150, 500));
    notifyListeners();
  }

  Future<void> setUseListLayout(bool value) async {
    await repository.setUseListLayout(value);
    settings = _copySettings(useListLayout: value);
    notifyListeners();
  }

  Future<void> setShowPopularShelf(bool value) async {
    await repository.setShowPopularShelf(value);
    settings = _copySettings(showPopularShelf: value);
    notifyListeners();
  }

  Future<void> setColorCardsByAge(bool value) async {
    await repository.setColorCardsByAge(value);
    settings = _copySettings(colorCardsByAge: value);
    notifyListeners();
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
    String? playerStyle,
    String? globalFilterText,
    bool? subtitleBodySearchEnabled,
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
    bool? useListLayout,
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
    playerStyle: playerStyle ?? settings.playerStyle,
    globalFilterText: globalFilterText ?? settings.globalFilterText,
    subtitleBodySearchEnabled:
        subtitleBodySearchEnabled ?? settings.subtitleBodySearchEnabled,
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
    useListLayout: useListLayout ?? settings.useListLayout,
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

  static const _skipSeconds = {5, 10, 15, 30, 45, 60};
}
