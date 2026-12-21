import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'developer_log.dart';
import '../data/local/app_database.dart';
import '../data/local/account_session_store.dart';
import '../data/local/work_repository.dart';
import '../data/local/app_settings_repository.dart';
import 'route_names.dart';
import '../data/remote/asmr_one_repository.dart';
import '../data/remote/eara_repository.dart';
import '../domain/media_auth_policy.dart';
import '../domain/work.dart';
import '../features/account/asmr_one_account_controller.dart';
import '../features/discover/discover_controller.dart';
import '../features/library/library_controller.dart';
import '../features/settings/app_settings_controller.dart';

import '../features/discover/discover_screen.dart';
import '../features/player/audio_playback_service.dart';
import '../features/player/mini_player.dart';
import '../features/player/full_player_screen.dart';
import '../features/player/player_layout.dart';
import '../features/player/playback_controller.dart';
import '../features/saved/saved_screen.dart';
import '../features/settings/settings_screen.dart';
import '../widgets/burn_in_protection_overlay.dart';
import '../widgets/glass_surface.dart';

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    this.workRepository,
    this.earaRepository,
    this.asmrOneRepository,
    this.accountController,
    this.sessionStore,
    this.settingsController,
    this.audioPlaybackService,
    this.developerLogs,
  });
  final WorkRepository? workRepository;
  final EaraRepository? earaRepository;
  final AsmrOneRepository? asmrOneRepository;
  final AsmrOneAccountController? accountController;
  final AccountSessionStore? sessionStore;
  final AppSettingsController? settingsController;
  final AudioPlaybackService? audioPlaybackService;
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
  String? _appliedDefaultSource;
  String? _appliedSourceServer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final works = widget.workRepository;
    final source = widget.earaRepository;
    final asmrOne = widget.asmrOneRepository;
    _settings = widget.settingsController;
    if (_settings != null) unawaited(_settings.load());
    if (widget.accountController != null) {
      unawaited(widget.accountController!.loadSession());
    }
    _playback = works == null
        ? null
        : PlaybackController(
            works: works,
            audio:
                widget.audioPlaybackService ??
                JustAudioPlaybackService.production(),
            autoNext: () => _settings?.settings.autoNext ?? true,
            developerLogs: widget.developerLogs,
            headersForTrack: (track) async {
              return _mediaHeaders(track.sourceKey, Uri.parse(track.uri));
            },
          );
    if (works == null) {
      _library = null;
    } else {
      final library = LibraryController(works: works);
      _library = library;
      widget.accountController?.onCloudFavoritesChanged = library.load;
      library.load();
    }
    _feed = works == null || source == null
        ? null
        : DiscoverController(
            source: source,
            asmrOneSource: asmrOne,
            account: widget.accountController,
            settings: _settings,
            works: works,
            developerLogs: widget.developerLogs,
          );
    if (_settings != null && _feed != null) {
      _settings.addListener(_applyDefaultSource);
      _applyDefaultSource();
    }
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
    return AnnotatedRegion<SystemUiOverlayStyle>(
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
              Navigator(
                key: _contentNavigatorKey,
                observers: [_contentRouteObserver],
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: settings,
                  builder: (_) => PageView(
                    key: const ValueKey('main-shell-pages'),
                    controller: _mainPageController,
                    onPageChanged: (index) {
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
                                onLoadSourceTracks: _feed?.openWork,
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
                        ),
                      ),
                    ],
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
              if (_settings != null)
                AnimatedBuilder(
                  animation: Listenable.merge([_settings, ?_playback]),
                  builder: (context, _) => BurnInProtectionOverlay(
                    enabled: _settings.settings.burnInProtection,
                    isPlaying: _playback?.isPlaying ?? false,
                    child: const SizedBox.expand(),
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
  }

  void _selectMainPage(int index) {
    final target = index.clamp(0, 2);
    if (target == _selectedIndex) return;
    setState(() => _selectedIndex = target);
    if (_mainPageController.hasClients) {
      _mainPageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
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

  void _openFullPlayer() {
    final playback = _playback;
    if (playback == null || playback.currentTrack == null) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => FullPlayerScreen(
          controller: playback,
          onFavorite: _setPlaybackFavorite,
          isFavorite: _playbackFavoriteStatus,
        ),
      ),
    );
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

  Widget _dockIcon(IconData icon) =>
      Transform.translate(offset: const Offset(0, 2), child: Icon(icon));

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final safeAreaBottom = MediaQuery.paddingOf(context).bottom;
    return SizedBox(
      height: mainShellNavigationBarHeight + safeAreaBottom,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + safeAreaBottom),
        child: GlassSurface(
          borderRadius: 28,
          blurSigma: 24,
          color: Colors.white.withValues(alpha: isDark ? 0.09 : 0.16),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              height: 56,
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              elevation: 0,
              indicatorColor: colors.primary.withValues(alpha: 0.16),
              indicatorShape: const StadiumBorder(),
              labelTextStyle: WidgetStatePropertyAll(
                Theme.of(context).textTheme.labelSmall
                    ?.copyWith(fontSize: 10, height: 1),
              ),
              labelPadding: EdgeInsets.zero,
            ),
            child: NavigationBar(
              key: const ValueKey('navigation-dock'),
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              destinations: [
                NavigationDestination(
                  key: ValueKey('navigation-主页'),
                  icon: _dockIcon(Icons.library_music_outlined),
                  selectedIcon: _dockIcon(Icons.library_music),
                  label: '主页',
                ),
                NavigationDestination(
                  key: ValueKey('navigation-收藏'),
                  icon: _dockIcon(Icons.bookmark_border),
                  selectedIcon: _dockIcon(Icons.bookmark),
                  label: '收藏',
                ),
                NavigationDestination(
                  key: ValueKey('navigation-设置'),
                  icon: _dockIcon(Icons.settings_outlined),
                  selectedIcon: _dockIcon(Icons.settings),
                  label: '设置',
                ),
              ],
            ),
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

Future<AsmrAppDependencies> createProductionDependencies() async {
  final database = await AppDatabase.open();
  final supportDirectory = await getApplicationSupportDirectory();
  final developerLogs = DeveloperLogService(
    file: File(
      '${supportDirectory.path}${Platform.pathSeparator}developer.log',
    ),
  );
  await developerLogs.load();
  final works = WorkRepository(database: database);
  final settings = AppSettingsController(
    AppSettingsRepository(database: database),
    developerLogs: developerLogs,
  );
  final sessionStore = AccountSessionStore();
  final httpClient = http.Client();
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
  final account = AsmrOneAccountController(
    repository: asmrOne,
    sessionStore: sessionStore,
    works: works,
    database: database,
    developerLogs: developerLogs,
  );
  return AsmrAppDependencies(
    database: database,
    workRepository: works,
    earaRepository: eara,
    asmrOneRepository: asmrOne,
    accountController: account,
    sessionStore: sessionStore,
    settingsController: settings,
    developerLogs: developerLogs,
  );
}

class AsmrAppDependencies {
  const AsmrAppDependencies({
    required this.database,
    required this.workRepository,
    required this.earaRepository,
    required this.asmrOneRepository,
    required this.accountController,
    required this.sessionStore,
    required this.settingsController,
    this.audioPlaybackService,
    this.developerLogs,
  });
  final AppDatabase database;
  final WorkRepository workRepository;
  final EaraRepository earaRepository;
  final AsmrOneRepository asmrOneRepository;
  final AsmrOneAccountController accountController;
  final AccountSessionStore sessionStore;
  final AppSettingsController settingsController;
  final AudioPlaybackService? audioPlaybackService;
  final DeveloperLogService? developerLogs;
}
