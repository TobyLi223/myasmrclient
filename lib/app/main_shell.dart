import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../data/local/app_database.dart';
import '../data/local/account_session_store.dart';
import '../data/local/work_repository.dart';
import '../data/local/app_settings_repository.dart';
import '../data/local/local_subtitle_library.dart';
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
import '../features/player/playback_controller.dart';
import '../features/saved/saved_screen.dart';
import '../features/settings/settings_screen.dart';
import '../widgets/burn_in_protection_overlay.dart';

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    this.workRepository,
    this.earaRepository,
    this.asmrOneRepository,
    this.accountController,
    this.sessionStore,
    this.settingsController,
    this.subtitleLibrary,
    this.audioPlaybackService,
  });
  final WorkRepository? workRepository;
  final EaraRepository? earaRepository;
  final AsmrOneRepository? asmrOneRepository;
  final AsmrOneAccountController? accountController;
  final AccountSessionStore? sessionStore;
  final AppSettingsController? settingsController;
  final LocalSubtitleLibrary? subtitleLibrary;
  final AudioPlaybackService? audioPlaybackService;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _selectedIndex = 0;
  final _contentNavigatorKey = GlobalKey<NavigatorState>();
  late final LibraryController? _library;
  late final DiscoverController? _feed;
  late final PlaybackController? _playback;
  late final AppSettingsController? _settings;
  String? _appliedDefaultSource;
  String? _appliedSourceServer;
  @override
  void initState() {
    super.initState();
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
            localSubtitleRjs: widget.subtitleLibrary?.workRjs ?? const {},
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

  @override
  void dispose() {
    _library?.dispose();
    _feed?.dispose();
    widget.accountController?.dispose();
    _playback?.dispose();
    _settings?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Navigator(
                key: _contentNavigatorKey,
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: settings,
                  builder: (_) => IndexedStack(
                    index: _selectedIndex,
                    children: [
                      DiscoverScreen(
                        key: const ValueKey('home-feed'),
                        controller: _feed,
                        account: widget.accountController,
                        library: _library,
                        playback: _playback,
                        mediaHeaders: _mediaHeaders,
                        settings: _settings,
                        subtitleLibrary: widget.subtitleLibrary,
                        isFeedPage: true,
                      ),
                      _library == null
                          ? const SavedScreen()
                          : SavedScreen(
                              controller: _library,
                              account: widget.accountController,
                              playback: _playback,
                              mediaHeaders: _mediaHeaders,
                              settings: _settings,
                              subtitleLibrary: widget.subtitleLibrary,
                              onTagTap: (tag) {
                                _feed?.search(tag);
                                setState(() => _selectedIndex = 0);
                              },
                            ),
                      SettingsScreen(
                        account: widget.accountController,
                        defaultDiscoverySource: _feed?.selectedSource ?? 'eara',
                        controller: _settings,
                        subtitleLibrary: widget.subtitleLibrary,
                      ),
                    ],
                  ),
                ),
              ),
              if (_selectedIndex != 2)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Material(
                    elevation: 8,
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
        bottomNavigationBar: _GlassNavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: (index) =>
              setState(() => _selectedIndex = index),
        ),
      ),
    );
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
    _contentNavigatorKey.currentState?.push(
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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 34, sigmaY: 34),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.24),
            border: Border(
              top: BorderSide(color: colors.outline.withValues(alpha: 0.30)),
            ),
          ),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              height: 72,
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              elevation: 0,
              indicatorColor: colors.primaryContainer.withValues(alpha: 0.68),
              labelTextStyle: WidgetStatePropertyAll(
                Theme.of(context).textTheme.labelMedium,
              ),
            ),
            child: NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              destinations: const [
                NavigationDestination(
                  key: ValueKey('navigation-主页'),
                  icon: Icon(Icons.library_music_outlined),
                  selectedIcon: Icon(Icons.library_music),
                  label: '主页',
                ),
                NavigationDestination(
                  key: ValueKey('navigation-收藏'),
                  icon: Icon(Icons.bookmark_border),
                  selectedIcon: Icon(Icons.bookmark),
                  label: '收藏',
                ),
                NavigationDestination(
                  key: ValueKey('navigation-设置'),
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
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

Future<AsmrAppDependencies> createProductionDependencies() async {
  final database = await AppDatabase.open();
  final supportDirectory = await getApplicationSupportDirectory();
  final subtitleLibrary = LocalSubtitleLibrary(
    storageDirectory: Directory(
      '${supportDirectory.path}${Platform.pathSeparator}subtitles',
    ),
  );
  await subtitleLibrary.load();
  final works = WorkRepository(database: database);
  final settings = AppSettingsController(
    AppSettingsRepository(database: database),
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
  );
  return AsmrAppDependencies(
    database: database,
    workRepository: works,
    earaRepository: eara,
    asmrOneRepository: asmrOne,
    accountController: account,
    sessionStore: sessionStore,
    settingsController: settings,
    subtitleLibrary: subtitleLibrary,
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
    this.subtitleLibrary,
    this.audioPlaybackService,
  });
  final AppDatabase database;
  final WorkRepository workRepository;
  final EaraRepository earaRepository;
  final AsmrOneRepository asmrOneRepository;
  final AsmrOneAccountController accountController;
  final AccountSessionStore sessionStore;
  final AppSettingsController settingsController;
  final LocalSubtitleLibrary? subtitleLibrary;
  final AudioPlaybackService? audioPlaybackService;
}
