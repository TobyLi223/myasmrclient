import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'developer_log.dart';
import 'detail_navigation_gate.dart';
import '../data/local/app_database.dart';
import '../data/local/account_session_store.dart';
import '../data/local/disk_image_cache.dart';
import '../data/local/japanese_asmr_cache.dart';
import '../data/local/translation_credential_store.dart';
import '../data/translation_service.dart';
import '../data/local/work_repository.dart';
import '../data/local/app_settings_repository.dart';
import 'route_names.dart';
import '../data/remote/app_http_client.dart';
import '../data/remote/asmr_one_repository.dart';
import '../data/remote/eara_repository.dart';
import '../data/remote/japanese_asmr_repository.dart';
import '../domain/media_auth_policy.dart';
import '../domain/work.dart';
import '../features/account/asmr_one_account_controller.dart';
import '../features/discover/discover_controller.dart';
import '../features/discover/japanese_asmr_catalog.dart';
import '../features/library/library_controller.dart';
import '../features/settings/app_settings_controller.dart';
import '../features/work/work_detail_screen.dart';

import '../features/discover/discover_screen.dart';
import '../features/player/audio_playback_service.dart';
import '../features/player/playback_audio_cache.dart';
import '../features/player/mini_player.dart';
import '../features/player/full_player_screen.dart';
import '../features/player/player_layout.dart';
import '../features/player/player_route.dart';
import '../features/player/playback_controller.dart';
import '../features/saved/saved_screen.dart';
import '../features/media/image_ocr_service.dart';
import '../features/media/media_download_service.dart';
import '../features/media/external_file_export_service.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/storage_management_service.dart';
import '../features/settings/translation_service_scope.dart';
import '../features/work/japanese_asmr_browser.dart';
import '../widgets/glass_surface.dart';

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    this.workRepository,
    this.earaRepository,
    this.asmrOneRepository,
    this.japaneseAsmr,
    this.accountController,
    this.sessionStore,
    this.settingsController,
    this.translationCredentials,
    this.translationService,
    this.audioPlaybackService,
    this.storageManagement,
    this.developerLogs,
  });
  final WorkRepository? workRepository;
  final EaraRepository? earaRepository;
  final AsmrOneRepository? asmrOneRepository;
  final JapaneseAsmrCatalog? japaneseAsmr;
  final AsmrOneAccountController? accountController;
  final AccountSessionStore? sessionStore;
  final AppSettingsController? settingsController;
  final TranslationCredentialStore? translationCredentials;
  final TranslationService? translationService;
  final AudioPlaybackService? audioPlaybackService;
  final StorageManagementService? storageManagement;
  final DeveloperLogService? developerLogs;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  late final PageController _mainPageController = PageController();
  final _contentNavigatorKey = GlobalKey<NavigatorState>();
  bool _workDetailOnStack = false;
  late final _ContentRouteObserver _contentRouteObserver =
      _ContentRouteObserver(_onContentRoutesChanged);
  late final LibraryController? _library;
  late final DiscoverController? _feed;
  late final PlaybackController? _playback;
  late final AppSettingsController? _settings;
  late final AudioFocusConfigurable? _audioFocusConfigurable;
  late final AudioSettingsConfigurable? _audioSettingsConfigurable;
  String? _appliedDefaultSource;
  String? _appliedSourceServer;
  PageRoute<void>? _fullPlayerRoute;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final works = widget.workRepository;
    final source = widget.earaRepository;
    final asmrOne = widget.asmrOneRepository;
    _settings = widget.settingsController;
    if (_settings != null && !_settings.loaded) unawaited(_settings.load());
    if (widget.accountController != null) {
      unawaited(widget.accountController!.loadSession());
    }
    final audioPlaybackService = works == null
        ? null
        : widget.audioPlaybackService ?? JustAudioPlaybackService.production();
    _audioFocusConfigurable = audioPlaybackService is AudioFocusConfigurable
        ? audioPlaybackService as AudioFocusConfigurable
        : null;
    _audioSettingsConfigurable =
        audioPlaybackService is AudioSettingsConfigurable
        ? audioPlaybackService as AudioSettingsConfigurable
        : null;
    _playback = audioPlaybackService == null
        ? null
        : PlaybackController(
            works: works!,
            audio: audioPlaybackService,
            autoNext: () => _settings?.settings.autoNext ?? true,
            developerLogs: widget.developerLogs,
            headersForMedia: _mediaHeaders,
          );
    if (works == null) {
      _library = null;
    } else {
      final library = LibraryController(
        works: works,
        developerLogs: widget.developerLogs,
      );
      _library = library;
      widget.accountController?.onCloudFavoritesChanged = library.load;
      library.load();
    }
    _feed = works == null || source == null
        ? null
        : DiscoverController(
            source: source,
            asmrOneSource: asmrOne,
            japaneseAsmr: widget.japaneseAsmr,
            account: widget.accountController,
            settings: _settings,
            works: works,
            developerLogs: widget.developerLogs,
          );
    if (_settings != null && _feed != null) {
      _settings.addListener(_applyDefaultSource);
      _applyDefaultSource();
    }
    _settings?.addListener(_applyAudioFocusSetting);
    _settings?.addListener(_applyAudioSettings);
    _applyAudioFocusSetting();
    _applyAudioSettings();
  }

  void _applyDefaultSource() {
    final settings = _settings;
    final feed = _feed;
    if (settings == null || feed == null || !settings.loaded) return;
    final source = settings.settings.defaultSource;
    final server = settings.settings.sourceServer;
    final serverChanged = _appliedSourceServer != server;
    final sourceChanged = _appliedDefaultSource != source;
    if (serverChanged) {
      _appliedSourceServer = server;
      widget.asmrOneRepository?.setServer(server);
    }
    if (sourceChanged) {
      _appliedDefaultSource = source;
      feed.selectSource(source);
    } else if (serverChanged && feed.selectedSource == 'asmr-one') {
      final query = feed.query;
      unawaited(query.isEmpty ? feed.loadFeed() : feed.search(query));
    }
  }

  void _applyAudioFocusSetting() {
    final settings = _settings;
    final audio = _audioFocusConfigurable;
    if (settings == null || audio == null || !settings.loaded) return;
    unawaited(
      _applyAudioFocusSettingAsync(audio, settings.settings.ignoreAudioFocus),
    );
  }

  void _applyAudioSettings() {
    final settings = _settings;
    final audio = _audioSettingsConfigurable;
    if (settings == null || audio == null || !settings.loaded) return;
    final current = settings.settings;
    unawaited(_applyAudioSettingsAsync(audio, current));
  }

  Future<void> _applyAudioFocusSettingAsync(
    AudioFocusConfigurable audio,
    bool ignoreAudioFocus,
  ) async {
    try {
      await audio.setIgnoreAudioFocus(ignoreAudioFocus);
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        widget.developerLogs,
        '音频焦点设置应用失败 ignoreAudioFocus=$ignoreAudioFocus',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _applyAudioSettingsAsync(
    AudioSettingsConfigurable audio,
    AppSettings current,
  ) async {
    try {
      await Future.wait([
        audio.setPlaybackSpeed(current.playbackSpeed),
        audio.setVolumeMultiplier(current.volumeMultiplier),
        audio.setChannelModes(
          reverseChannels: current.reverseChannels,
          mergeChannels: current.mergeChannels,
        ),
      ]);
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        widget.developerLogs,
        '音频设置应用失败 speed=${current.playbackSpeed} '
        'volume=${current.volumeMultiplier} reverse=${current.reverseChannels} '
        'merge=${current.mergeChannels}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _onContentRoutesChanged(bool workDetailOnStack) {
    if (!mounted || _workDetailOnStack == workDetailOnStack) return;
    setState(() => _workDetailOnStack = workDetailOnStack);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mainPageController.dispose();
    _library?.dispose();
    _feed?.dispose();
    widget.accountController?.dispose();
    _playback?.dispose();
    _settings?.removeListener(_applyAudioFocusSetting);
    _settings?.removeListener(_applyAudioSettings);
    _settings?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final logs = widget.developerLogs;
    if (logs == null) return;
    unawaited(logs.record('应用生命周期 state=${state.name}').catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
    final shell = AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarIconBrightness: isDark
            ? Brightness.light
            : Brightness.dark,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        extendBody: true,
        body: SafeArea(
          top: false,
          bottom: false,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NavigatorPopHandler<void>(
                onPopWithResult: (_) =>
                    _contentNavigatorKey.currentState?.pop(),
                child: Navigator(
                  key: _contentNavigatorKey,
                  observers: [_contentRouteObserver],
                  onGenerateRoute: (settings) => MaterialPageRoute<void>(
                    settings: settings,
                    builder: (_) => PageView(
                      key: const ValueKey('main-shell-pages'),
                      controller: _mainPageController,
                      onPageChanged: (index) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        if (_selectedIndex != index) {
                          setState(() => _selectedIndex = index);
                        }
                      },
                      children: [
                        _KeepAlivePage(
                          child: DiscoverScreen(
                            key: const ValueKey('home-feed'),
                            controller: _feed,
                            account: widget.accountController,
                            library: _library,
                            playback: _playback,
                            mediaHeaders: _mediaHeaders,
                            settings: _settings,
                            onSwipePastLastPage: () => _selectMainPage(1),
                            isFeedPage: true,
                          ),
                        ),
                        _KeepAlivePage(
                          child: _library == null
                              ? const SavedScreen()
                              : SavedScreen(
                                  controller: _library,
                                  account: widget.accountController,
                                  playback: _playback,
                                  mediaHeaders: _mediaHeaders,
                                  settings: _settings,
                                  developerLogs: widget.developerLogs,
                                  onLoadSourceTracks: _feed?.openWork,
                                  earaRepository: widget.earaRepository,
                                  onTagTap: (tag) {
                                    _feed?.search(tag);
                                    _selectMainPage(0);
                                  },
                                ),
                        ),
                        _KeepAlivePage(
                          child: SettingsScreen(
                            account: widget.accountController,
                            defaultDiscoverySource:
                                _feed?.selectedSource ?? 'eara',
                            controller: _settings,
                            developerLogs: widget.developerLogs,
                            translationCredentials:
                                widget.translationCredentials,
                            storageManagement: widget.storageManagement,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_selectedIndex != 2)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeInOutCubic,
                  left: 0,
                  right: 0,
                  bottom: mainShellBottomInset(
                    null,
                    safeAreaBottom: safeAreaBottom,
                    includeNavigationBar: !_workDetailOnStack,
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: MiniPlayer(
                      key: const ValueKey('mini-player-slot'),
                      controller: _playback,
                      onOpenPlayer: _openFullPlayer,
                      onFavorite: _setPlaybackFavorite,
                      isFavorite: _playbackFavoriteStatus,
                    ),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: ClipRect(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeInOutCubic,
            height: _workDetailOnStack
                ? 0
                : mainShellNavigationBarHeight + safeAreaBottom,
            child: _GlassNavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: _selectMainPage,
            ),
          ),
        ),
      ),
    );
    final translationService = widget.translationService;
    return translationService == null
        ? shell
        : TranslationServiceScope(service: translationService, child: shell);
  }

  void _selectMainPage(int index) {
    final target = index.clamp(0, 2);
    if (target == _selectedIndex) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _selectedIndex = target);
    if (_mainPageController.hasClients) {
      _mainPageController.jumpToPage(target);
    }
  }

  Future<Map<String, String>> _mediaHeaders(String sourceKey, Uri uri) async {
    if (!maySendAsmrOneToken(sourceKey: sourceKey, uri: uri)) {
      return const {};
    }
    final token = await widget.sessionStore?.readToken();
    return token == null || token.isEmpty
        ? const {}
        : {'authorization': 'Bearer $token'};
  }

  Future<void> _openFullPlayer() async {
    final playback = _playback;
    if (playback == null ||
        playback.currentTrack == null ||
        _fullPlayerRoute != null) {
      return;
    }
    final route = buildFullPlayerRoute((_) {
      final player = FullPlayerScreen(
        controller: playback,
        onFavorite: _setPlaybackFavorite,
        isFavorite: _playbackFavoriteStatus,
        onOpenWorkDetails: _openPlaybackWorkDetails,
      );
      final translations = widget.translationService;
      return translations == null
          ? player
          : TranslationServiceScope(service: translations, child: player);
    });
    _fullPlayerRoute = route;
    unawaited(
      route.completed.then<void>((_) {
        if (identical(_fullPlayerRoute, route)) _fullPlayerRoute = null;
      }),
    );
    await Navigator.of(context, rootNavigator: true).push(route);
  }

  Future<void> _openPlaybackWorkDetails() async {
    final playback = _playback;
    final track = playback?.currentTrack;
    final repository = widget.workRepository;
    if (playback == null ||
        track == null ||
        track.rj.trim().isEmpty ||
        repository == null) {
      return;
    }

    final navigationKey = '${track.sourceKey}:${track.sourceId}';
    if (!DetailNavigationGate.shared.tryEnter(navigationKey)) return;
    try {
      final work = await repository.getWork(track.rj);
      if (!mounted || work == null) return;
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: workDetailRouteName),
          builder: (_) => WorkDetailScreen(
            work: work,
            repository: repository,
            onChanged: () async {
              await _library?.load();
            },
            playback: playback,
            initialSourceKey: track.sourceKey,
            onLoadSourceTracks: _feed?.openWork,
            onLoadSimilarWorks: widget.earaRepository == null
                ? null
                : (work) async =>
                      (await widget.earaRepository!.recommendationsForWork(
                        work,
                      )).items,
            onFindAsmrOneWorkByRj: _feed?.findAsmrOneWorkByRj,
            mediaHeaders: _mediaHeaders,
            account: widget.accountController,
            favoriteSourceKey: track.sourceKey,
            developerLogs: widget.developerLogs,
            translationService: widget.translationService,
          ),
        ),
      );
    } finally {
      DetailNavigationGate.shared.leave(navigationKey);
    }
  }

  bool _playbackFavoriteStatus(String rj) {
    final track = _playback?.currentTrack;
    final works = _library?.library;
    if (track == null || works == null) return false;
    for (final work in works) {
      if (work.rj != rj) continue;
      return work.isFavoriteForSource(track.sourceKey);
    }
    return false;
  }

  Future<void> _setPlaybackFavorite(String rj) async {
    final track = _playback?.currentTrack;
    final favorite = _playbackFavoriteStatus(rj);
    if (track?.sourceKey == 'asmr-one') {
      await widget.accountController?.setAsmrOneFavorite(rj, !favorite);
    } else {
      final work = _library?.library.cast<Work?>().firstWhere(
        (item) => item?.rj == rj,
        orElse: () => null,
      );
      await _library?.works.setFavorite(
        rj,
        !favorite,
        sourceKey:
            work?.favoriteSourceFor(track?.sourceKey) ??
            track?.sourceKey ??
            'local',
      );
    }
    await _library?.load();
  }
}

class _GlassNavigationBar extends StatelessWidget {
  const _GlassNavigationBar({
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  Widget _dockDestination(
    BuildContext context, {
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String label,
  }) {
    final selected = selectedIndex == index;
    return Expanded(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final indicatorWidth = constraints.maxWidth.clamp(48.0, 64.0);
          return Center(
            child: TextButton(
              key: ValueKey('navigation-$label'),
              onPressed: () => onDestinationSelected(index),
              clipBehavior: Clip.antiAlias,
              style: ButtonStyle(
                fixedSize: WidgetStatePropertyAll(
                  Size(indicatorWidth, _dockIndicatorHeight),
                ),
                minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
                maximumSize: WidgetStatePropertyAll(
                  Size(constraints.maxWidth, 40),
                ),
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                tapTargetSize: MaterialTapTargetSize.padded,
                shape: const WidgetStatePropertyAll(StadiumBorder()),
                foregroundColor: WidgetStatePropertyAll(
                  Theme.of(context).colorScheme.onSurface,
                ),
                splashFactory: NoSplash.splashFactory,
                animationDuration: Duration.zero,
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.pressed)) {
                    return Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.10);
                  }
                  if (states.contains(WidgetState.focused) ||
                      states.contains(WidgetState.hovered)) {
                    return Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.06);
                  }
                  return Colors.transparent;
                }),
              ),
              child: _dockIcon(
                context,
                selected ? selectedIcon : icon,
                label,
                selected: selected,
                width: indicatorWidth,
              ),
            ),
          );
        },
      ),
    );
  }

  static const double _dockIndicatorHeight = 32;
  static const double _dockIconSize = 24;

  Widget _dockIcon(
    BuildContext context,
    IconData icon,
    String label, {
    required bool selected,
    required double width,
  }) => SizedBox(
    width: width,
    height: _dockIndicatorHeight,
    child: AnimatedContainer(
      key: selected ? ValueKey('navigation-indicator-$label') : null,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeInOutCubic,
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.56)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(_dockIndicatorHeight / 2),
      ),
      child: Center(child: Icon(icon, size: _dockIconSize)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
    return SizedBox(
      height: mainShellNavigationBarHeight + safeAreaBottom,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + safeAreaBottom),
        child: SizedBox(
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.center,
                child: SizedBox(
                  key: const ValueKey('navigation-surface'),
                  height: 45,
                  width: double.infinity,
                  child: GlassSurface(
                    borderRadius: 24,
                    blurSigma: 24,
                    color: Colors.white.withValues(alpha: isDark ? 0.09 : 0.16),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              RepaintBoundary(
                child: Row(
                  key: const ValueKey('navigation-dock'),
                  children: [
                    _dockDestination(
                      context,
                      index: 0,
                      icon: Icons.library_music_outlined,
                      selectedIcon: Icons.library_music,
                      label: '主页',
                    ),
                    _dockDestination(
                      context,
                      index: 1,
                      icon: Icons.bookmark_border,
                      selectedIcon: Icons.bookmark,
                      label: '收藏',
                    ),
                    _dockDestination(
                      context,
                      index: 2,
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings,
                      label: '设置',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _ContentRouteObserver extends NavigatorObserver {
  _ContentRouteObserver(this.onWorkDetailChanged);

  final ValueChanged<bool> onWorkDetailChanged;
  final List<Route<dynamic>> _routes = [];

  bool get _hasWorkDetail =>
      _routes.any((route) => route.settings.name == workDetailRouteName);

  void _notify() => onWorkDetailChanged(_hasWorkDetail);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _routes.add(route);
    _notify();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _routes.remove(route);
    _notify();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _routes.remove(route);
    _notify();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) _routes.remove(oldRoute);
    if (newRoute != null) _routes.add(newRoute);
    _notify();
  }
}

Future<DeveloperLogService> createProductionDeveloperLogs() async {
  final supportDirectory = await getApplicationSupportDirectory();
  final developerLogs = DeveloperLogService(
    file: File(
      '${supportDirectory.path}${Platform.pathSeparator}developer.log',
    ),
    maxBytes: 128 * 1024,
  );
  await developerLogs.load();
  developerLogs.installFlutterErrorHandler();
  return developerLogs;
}

Future<AsmrAppDependencies> createProductionDependencies({
  DeveloperLogService? developerLogs,
}) async {
  final logs = developerLogs ?? await createProductionDeveloperLogs();
  DiskImageCache.instance.developerLogs = logs;
  PlaybackAudioCache.instance.developerLogs = logs;
  imageOcrService.developerLogs = logs;
  MediaDownloadService.globalDeveloperLogs = logs;
  ExternalFileExportService.globalDeveloperLogs = logs;
  await logs.record('启动阶段：打开本地数据库');
  final database = await AppDatabase.open();
  await logs.record('启动阶段：本地数据库已打开');
  final works = WorkRepository(database: database);
  final japaneseAsmrCache = JapaneseAsmrCache(database: database);
  final storageManagement = StorageManagementService(
    database: database,
    works: works,
    japaneseCache: japaneseAsmrCache,
    imageCache: DiskImageCache.instance,
    audioCache: PlaybackAudioCache.instance,
  );
  final settings = AppSettingsController(
    AppSettingsRepository(database: database),
    developerLogs: logs,
    onCacheManagementChanged: storageManagement.apply,
  );
  await settings.load();
  unawaited(
    _maintainLocalStorage(
      database: database,
      works: works,
      japaneseAsmrCache: japaneseAsmrCache,
      logs: logs,
      syncRunsPerSource: settings.settings.cacheManagement.syncRunsPerSource,
    ),
  );
  final translationCredentials = TranslationCredentialStore();
  final translationService = TranslationService(
    settingsReader: () => settings.settings,
    credentials: translationCredentials,
    developerLogs: logs,
  );
  final sessionStore = AccountSessionStore();
  final httpClient = createAppHttpClient();
  final earaBase = EaraRepository.backendBaseUriFromEnvironmentValue(
    const String.fromEnvironment('EARA_API_BASE_URL'),
  );
  final asmrOneBase = Uri.parse(
    const String.fromEnvironment(
      'ASMR_ONE_API_BASE_URL',
      defaultValue: 'https://api.asmr.one',
    ),
  );
  final eara = EaraRepository(backendBaseUri: earaBase, client: httpClient);
  final asmrOne = AsmrOneRepository(baseUri: asmrOneBase, client: httpClient);
  final japaneseAsmr = JapaneseAsmrCatalog(
    repository: JapaneseAsmrRepository(
      client: httpClient,
      verifyChallenge: verifyJapaneseAsmrChallenge,
    ),
    cache: japaneseAsmrCache,
    works: works,
    developerLogs: logs,
  );
  final account = AsmrOneAccountController(
    repository: asmrOne,
    sessionStore: sessionStore,
    works: works,
    database: database,
    autoSyncCatalogTerms: true,
    developerLogs: logs,
  );
  return AsmrAppDependencies(
    database: database,
    workRepository: works,
    earaRepository: eara,
    asmrOneRepository: asmrOne,
    japaneseAsmr: japaneseAsmr,
    accountController: account,
    sessionStore: sessionStore,
    settingsController: settings,
    translationCredentials: translationCredentials,
    translationService: translationService,
    storageManagement: storageManagement,
    developerLogs: logs,
  );
}

Future<void> _maintainLocalStorage({
  required AppDatabase database,
  required WorkRepository works,
  required JapaneseAsmrCache japaneseAsmrCache,
  required DeveloperLogService logs,
  required int syncRunsPerSource,
}) async {
  try {
    final syncRuns = await database.pruneSyncRuns(
      keepPerSource: syncRunsPerSource,
    );
    final jaCacheRows = await japaneseAsmrCache.prune();
    await works.trimCachedCardCovers();
    final stats = await database.storageStats();
    await logs.record(
      '本地存储维护完成 syncRunsRemoved=$syncRuns '
      'jaCacheRowsRemoved=$jaCacheRows '
      'dbBytes=${stats.allocatedBytes} reclaimableBytes=${stats.reclaimableBytes}',
    );
  } on Object catch (error, stackTrace) {
    await logs.record(
      '本地存储维护失败 errorType=${error.runtimeType}',
      level: DeveloperLogLevel.warning,
      error: error,
      stackTrace: stackTrace,
    );
  }
}

class AsmrAppDependencies {
  const AsmrAppDependencies({
    required this.database,
    required this.workRepository,
    required this.earaRepository,
    required this.asmrOneRepository,
    this.japaneseAsmr,
    required this.accountController,
    required this.sessionStore,
    required this.settingsController,
    required this.translationCredentials,
    this.translationService,
    this.audioPlaybackService,
    this.storageManagement,
    this.developerLogs,
  });
  final AppDatabase database;
  final WorkRepository workRepository;
  final EaraRepository earaRepository;
  final AsmrOneRepository asmrOneRepository;
  final JapaneseAsmrCatalog? japaneseAsmr;
  final AsmrOneAccountController accountController;
  final AccountSessionStore sessionStore;
  final AppSettingsController settingsController;
  final TranslationCredentialStore translationCredentials;
  final TranslationService? translationService;
  final AudioPlaybackService? audioPlaybackService;
  final StorageManagementService? storageManagement;
  final DeveloperLogService? developerLogs;
}
