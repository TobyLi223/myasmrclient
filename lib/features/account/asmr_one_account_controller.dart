import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../data/local/account_session_store.dart';
import '../../data/local/app_database.dart';
import '../../data/local/work_repository.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../domain/catalog_term.dart';
import '../../domain/rj_number.dart';
import '../../domain/saved_work_options.dart';
import '../../domain/source_work.dart';
import '../../domain/work.dart';

class CloudPlaylistSyncResult {
  const CloudPlaylistSyncResult({
    required this.added,
    required this.alreadyPresent,
    required this.notFound,
  });

  final int added;
  final int alreadyPresent;
  final int notFound;
}

class AsmrOneAccountController extends ChangeNotifier {
  static const otherSourcePlaylistName = '来自其他源';
  static const officialFavouritesFolderId = '__OFFICIAL_FAVOURITES__';

  AsmrOneAccountController({
    required this.repository,
    required this.sessionStore,
    required this.works,
    required this.database,
    this.autoSyncCatalogTerms = false,
    this.developerLogs,
  });

  final AsmrOneRepository repository;
  final AccountTokenStore sessionStore;
  final WorkRepository works;
  final AppDatabase database;
  final bool autoSyncCatalogTerms;
  final DeveloperLogService? developerLogs;
  String? token;
  String? userName;
  String? error;
  bool isLoading = false;
  bool isSyncing = false;
  int importedWorks = 0;
  bool showCloudPlaylists = false;
  bool isLoadingCloudPlaylists = false;
  bool isLoadingCloudPlaylistWorks = false;
  String? cloudPlaylistError;
  List<AsmrOnePlaylist> cloudPlaylists = const [];
  String? selectedCloudPlaylistId;
  List<Work> cloudPlaylistWorks = const [];
  final Set<String> _officialFavouriteRjs = {};
  Future<void> Function()? onCloudFavoritesChanged;
  bool isSyncingOtherFavorites = false;
  Future<void>? _catalogTermSync;

  bool get isLoggedIn => token != null && token!.isNotEmpty;
  bool get isOfficialFavouritesSelected =>
      selectedCloudPlaylistId == officialFavouritesFolderId;
  bool hasOfficialFavourite(String rj) =>
      _officialFavouriteRjs.contains(normalizeRj(rj));

  void _log(
    String message, {
    DeveloperLogLevel level = DeveloperLogLevel.info,
  }) {
    final logs = developerLogs;
    if (logs == null) return;
    unawaited(logs.record(message, level: level).catchError((_) {}));
  }

  void setShowCloudPlaylists(bool value) {
    if (showCloudPlaylists == value) return;
    showCloudPlaylists = value;
    notifyListeners();
  }

  Future<void> loadSession() async {
    _log('账户会话读取开始');
    isLoading = true;
    String? stored;
    notifyListeners();
    try {
      stored = await sessionStore.readToken();
      if (stored == null || stored.isEmpty) return;
      token = stored;
      error = null;
    } catch (_) {
      error = '读取本地账户信息失败，请检查应用的安全存储权限';
      _log('账户会话读取失败', level: DeveloperLogLevel.warning);
    } finally {
      _log('账户会话读取完成 stored=${stored != null && stored.isNotEmpty}');
      isLoading = false;
      notifyListeners();
      if (autoSyncCatalogTerms) unawaited(syncCatalogTerms());
    }
  }

  Future<void> validateSession() async {
    final stored = token;
    if (stored == null) return;
    _log('账户会话验证开始');
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final user = await repository.getCurrentUser(stored);
      userName = _displayName(user);
      await loadCloudPlaylists();
      await syncPendingEaraFavorites();
      await syncPersonalReviews();
      _log('账户会话验证成功');
    } catch (exception) {
      _log(
        '账户会话验证失败 errorType=${exception.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      if (exception is AsmrOneHttpException &&
          (exception.statusCode == 401 || exception.statusCode == 403)) {
        await sessionStore.clear();
        token = null;
        error = 'ASMR.ONE 登录状态已失效，请重新登录';
      } else {
        error = '无法验证 ASMR.ONE 账户，请检查网络后重试';
      }
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> login(String name, String password) async {
    _log('账户登录请求开始');
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final session = await repository.login(name, password);
      await sessionStore.saveToken(session.token);
      token = session.token;
      userName = _displayName(session.user) ?? name;
      await loadCloudPlaylists();
      await syncPendingEaraFavorites();
      await syncPersonalReviews();
      if (autoSyncCatalogTerms) unawaited(syncCatalogTerms());
      _log('账户登录成功');
    } catch (exception) {
      _log(
        '账户登录失败 errorType=${exception.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      error = '登录失败，请检查用户名、密码和网络连接';
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _log('账户登出开始');
    await sessionStore.clear();
    token = null;
    userName = null;
    error = null;
    cloudPlaylists = const [];
    selectedCloudPlaylistId = null;
    cloudPlaylistWorks = const [];
    _officialFavouriteRjs.clear();
    cloudPlaylistError = null;
    showCloudPlaylists = false;
    _log('账户登出完成');
    notifyListeners();
  }

  Future<void> loadCloudPlaylists() async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty || isLoadingCloudPlaylists) {
      return;
    }
    final requestedSelectedPlaylistId = selectedCloudPlaylistId;
    _log('云端歌单加载开始');
    isLoadingCloudPlaylists = true;
    cloudPlaylistError = null;
    notifyListeners();
    try {
      if (userName == null || userName!.trim().isEmpty) {
        final user = await repository.getCurrentUser(accessToken);
        userName = _displayName(user);
      }
      final cachedRows = await works.listAccountPlaylists('asmr-one');
      if (cachedRows.isNotEmpty) {
        cloudPlaylists = cachedRows.map(_playlistFromCache).toList();
        if (selectedCloudPlaylistId != officialFavouritesFolderId &&
            !cloudPlaylists.any(
              (playlist) => playlist.id == selectedCloudPlaylistId,
            )) {
          selectedCloudPlaylistId = officialFavouritesFolderId;
        }
        final cachedSelectedId = selectedCloudPlaylistId;
        if (cachedSelectedId != null &&
            cachedSelectedId != officialFavouritesFolderId) {
          await _loadCachedPlaylistWorks(cachedSelectedId);
        }
        notifyListeners();
      }

      const pageSize = 100;
      var pageNumber = 1;
      final playlists = <AsmrOnePlaylist>[];
      while (true) {
        final response = await repository.listPlaylists(
          accessToken,
          page: pageNumber,
          pageSize: pageSize,
        );
        playlists.addAll(response.items);
        if (!response.hasNextPage) break;
        pageNumber++;
      }
      cloudPlaylists = playlists;
      await works.cacheAccountPlaylists(
        'asmr-one',
        playlists
            .map(
              (playlist) => <String, Object?>{
                'playlist_id': playlist.id,
                'name': playlist.name,
                'metadata_json': jsonEncode(playlist.toJson()),
              },
            )
            .toList(),
      );
      if (requestedSelectedPlaylistId == null ||
          requestedSelectedPlaylistId == officialFavouritesFolderId ||
          !playlists.any(
            (playlist) => playlist.id == requestedSelectedPlaylistId,
          )) {
        selectedCloudPlaylistId = officialFavouritesFolderId;
      } else {
        selectedCloudPlaylistId = requestedSelectedPlaylistId;
      }
      final likedPlaylist = _likedPlaylist;
      if (likedPlaylist != null &&
          selectedCloudPlaylistId != likedPlaylist.id) {
        await _loadCloudPlaylistWorks(accessToken, likedPlaylist.id);
      }
      final selectedId = selectedCloudPlaylistId;
      if (selectedId == officialFavouritesFolderId) {
        await _loadOfficialFavourites(accessToken);
      } else if (selectedId == null) {
        cloudPlaylistWorks = const [];
      } else {
        await _loadCloudPlaylistWorks(accessToken, selectedId);
      }
      _log(
        '云端歌单加载完成 playlists=${cloudPlaylists.length} '
        'works=${cloudPlaylistWorks.length}',
      );
    } catch (error) {
      _log(
        '云端歌单加载失败 errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      cloudPlaylistError = '无法加载账户歌单，请检查网络后重试';
    } finally {
      isLoadingCloudPlaylists = false;
      notifyListeners();
    }
  }

  Future<void> selectCloudPlaylist(String? playlistId) async {
    if (selectedCloudPlaylistId == playlistId &&
        cloudPlaylistError == null &&
        cloudPlaylistWorks.isNotEmpty) {
      return;
    }
    selectedCloudPlaylistId = playlistId;
    _log(
      '云端歌单切换 target=${playlistId == officialFavouritesFolderId
          ? 'official-favourites'
          : playlistId == null
          ? 'none'
          : 'playlist'}',
    );
    cloudPlaylistWorks = const [];
    cloudPlaylistError = null;
    final accessToken = token;
    if (accessToken == null || playlistId == null) {
      notifyListeners();
      return;
    }
    if (playlistId == officialFavouritesFolderId) {
      await _loadOfficialFavourites(accessToken);
    } else {
      await _loadCloudPlaylistWorks(accessToken, playlistId);
    }
  }

  Future<void> _loadOfficialFavourites(String accessToken) async {
    isLoadingCloudPlaylistWorks = true;
    cloudPlaylistError = null;
    notifyListeners();
    try {
      final loadedWorks = <String, Work>{};
      final favouriteRjs = <String>{};
      var pageNumber = 1;
      while (true) {
        final page = await repository.listReviews(
          accessToken,
          page: pageNumber,
        );
        for (final source in page.items) {
          if (source.rj.isEmpty || source.sourceId.isEmpty) continue;
          final metadata = _metadata(source.metadataJson);
          favouriteRjs.add(source.rj);
          await works.upsertSourceWork(source);
          await works.setPersonalReview(
            source.rj,
            rating: _readRating(
              metadata['rating'] ??
                  metadata['userRating'] ??
                  metadata['user_rating'],
            ),
            reviewText: (metadata['review_text'] ?? metadata['reviewText'])
                ?.toString(),
          );
          final work = await works.getWork(source.rj);
          if (work != null) loadedWorks[work.rj] = work;
        }
        if (!page.hasNextPage) break;
        pageNumber++;
      }
      _officialFavouriteRjs
        ..clear()
        ..addAll(favouriteRjs);
      cloudPlaylistWorks = loadedWorks.values.toList(growable: false);
    } catch (_) {
      cloudPlaylistError = '无法加载 ASMR.ONE 官方收藏，请稍后重试';
    } finally {
      isLoadingCloudPlaylistWorks = false;
      notifyListeners();
    }
  }

  Future<void> refreshSelectedCloudPlaylist() async {
    await loadCloudPlaylists();
  }

  Future<void> createCloudPlaylist({
    required String name,
    required String description,
    required int privacy,
  }) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    await repository.createPlaylist(
      accessToken,
      name: name,
      description: description,
      privacy: privacy,
    );
    await loadCloudPlaylists();
  }

  Future<void> editCloudPlaylist({
    required String playlistId,
    required String name,
    required String description,
    required int privacy,
  }) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    final playlist = cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
      (item) => item?.id == playlistId,
      orElse: () => null,
    );
    if (playlist == null) {
      throw StateError('找不到该 ASMR.ONE 歌单');
    }
    if (!canManageCloudPlaylist(playlist)) {
      throw StateError('无权编辑此 ASMR.ONE 歌单');
    }
    await repository.editPlaylistMetadata(
      accessToken,
      playlistId: playlistId,
      name: name,
      description: description,
      privacy: privacy,
    );
    await loadCloudPlaylists();
  }

  Future<void> deleteCloudPlaylist(String playlistId) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    final playlist = cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
      (item) => item?.id == playlistId,
      orElse: () => null,
    );
    if (playlist == null) {
      throw StateError('找不到该 ASMR.ONE 歌单');
    }
    if (!canManageCloudPlaylist(playlist)) {
      throw StateError('无权删除此 ASMR.ONE 歌单');
    }
    await repository.deletePlaylist(accessToken, playlistId);
    await loadCloudPlaylists();
  }

  AsmrOnePlaylist? get _likedPlaylist {
    for (final playlist in cloudPlaylists) {
      if (playlist.name == '__SYS_PLAYLIST_LIKED') return playlist;
    }
    return null;
  }

  bool canManageCloudPlaylist(AsmrOnePlaylist playlist) {
    return _isOwnedByCurrentUser(playlist) &&
        !playlist.name.startsWith('__SYS_PLAYLIST_');
  }

  bool canManageCloudPlaylistWorks(AsmrOnePlaylist playlist) {
    final isSystemPlaylist = playlist.name.startsWith('__SYS_PLAYLIST_');
    return _isOwnedByCurrentUser(playlist) &&
        (!isSystemPlaylist || playlist.name == '__SYS_PLAYLIST_MARKED');
  }

  bool canAddWorksToCloudPlaylist(AsmrOnePlaylist playlist) {
    return _isOwnedByCurrentUser(playlist) &&
        (playlist.name == '__SYS_PLAYLIST_LIKED' ||
            canManageCloudPlaylistWorks(playlist));
  }

  bool _isOwnedByCurrentUser(AsmrOnePlaylist playlist) {
    final currentUser = userName?.trim();
    final owner = playlist.userName?.trim();
    return currentUser != null &&
        currentUser.isNotEmpty &&
        owner != null &&
        owner.isNotEmpty &&
        owner == currentUser;
  }

  AsmrOnePlaylist _playlistFromCache(Map<String, Object?> row) {
    final metadata = row['metadata_json'];
    Map<String, dynamic> decoded = const {};
    if (metadata is String && metadata.isNotEmpty) {
      try {
        final value = jsonDecode(metadata);
        if (value is Map<String, dynamic>) decoded = value;
      } on FormatException {
        decoded = const {};
      }
    }
    return AsmrOnePlaylist.fromJson({
      ...decoded,
      'id': row['playlist_id'],
      'name': row['name'],
    });
  }

  Future<void> _loadCachedPlaylistWorks(String playlistId) async {
    final isCached = await works.accountPlaylistWorksAreCached(
      'asmr-one',
      playlistId,
    );
    if (!isCached) return;
    final cachedRjs = await works.listAccountPlaylistRjs(
      'asmr-one',
      playlistId,
    );
    if (_likedPlaylist?.id == playlistId) {
      await works.replaceSourceFavorites('asmr-one', cachedRjs);
      await onCloudFavoritesChanged?.call();
    }
    if (selectedCloudPlaylistId == playlistId) {
      cloudPlaylistWorks = await works.listAccountPlaylistWorks(
        'asmr-one',
        playlistId,
      );
    }
  }

  Future<Work> loadCloudWorkDetails(Work work) async {
    final accessToken = token;
    if (accessToken == null) return work;
    for (final source in work.sourceWorks) {
      if (source.sourceKey != 'asmr-one' || source.tracks.isNotEmpty) continue;
      final tracks = await repository.getTracks(accessToken, source.sourceId);
      await works.replaceSourceTracks(
        source.sourceKey,
        source.sourceId,
        tracks,
      );
    }
    return await works.getWork(work.rj) ?? work;
  }

  Future<void> _loadCloudPlaylistWorks(
    String accessToken,
    String playlistId,
  ) async {
    await _loadCachedPlaylistWorks(playlistId);
    isLoadingCloudPlaylistWorks = true;
    cloudPlaylistError = null;
    notifyListeners();
    try {
      const pageSize = 100;
      var pageNumber = 1;
      final playlistWorks = <Work>[];
      while (true) {
        final response = await repository.getPlaylistWorks(
          accessToken,
          playlistId,
          page: pageNumber,
          pageSize: pageSize,
        );
        for (final sourceWork in response.items) {
          if (sourceWork.rj.isEmpty || sourceWork.sourceId.isEmpty) continue;
          await works.upsertSourceWork(sourceWork);
          final localWork = await works.getWork(sourceWork.rj);
          if (localWork != null) playlistWorks.add(localWork);
        }
        if (!response.hasNextPage) break;
        pageNumber++;
      }
      final playlist = cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
        (item) => item?.id == playlistId,
        orElse: () => null,
      );
      await works.cacheAccountPlaylist(
        sourceKey: 'asmr-one',
        playlistId: playlistId,
        name: playlist?.name ?? playlistId,
        metadataJson: playlist == null ? null : jsonEncode(playlist.toJson()),
      );
      final rjs = playlistWorks.map((work) => work.rj).toSet();
      await works.replaceAccountPlaylistWorks('asmr-one', playlistId, rjs);
      if (playlist?.name == '__SYS_PLAYLIST_LIKED') {
        await works.replaceSourceFavorites('asmr-one', rjs);
        await onCloudFavoritesChanged?.call();
      }
      if (selectedCloudPlaylistId == playlistId) {
        cloudPlaylistWorks = await works.listAccountPlaylistWorks(
          'asmr-one',
          playlistId,
        );
      }
    } catch (_) {
      cloudPlaylistError = '无法加载该歌单的作品，请稍后重试';
    } finally {
      isLoadingCloudPlaylistWorks = false;
      notifyListeners();
    }
  }

  Future<Set<String>> cloudPlaylistMembershipsFor(String rjInput) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    final source = await _resolveAsmrOneWork(rjInput);
    if (source == null) return const {};
    final memberships = await repository.getWorkPlaylistMembership(
      accessToken,
      source.sourceId,
    );
    final result = <String>{};
    for (final membership in memberships) {
      await works.cacheAccountPlaylist(
        sourceKey: 'asmr-one',
        playlistId: membership.playlistId,
        name: membership.name,
      );
      if (membership.exists) result.add(membership.playlistId);
      await works.setAccountPlaylistMembership(
        sourceKey: 'asmr-one',
        playlistId: membership.playlistId,
        rjInput: rjInput,
        isMember: membership.exists,
      );
    }
    return result;
  }

  Future<void> setCloudPlaylistMembership({
    required String playlistId,
    required String rj,
    required bool isMember,
    bool? currentMembership,
    bool refreshSelected = true,
  }) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    final playlist = cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
      (item) => item?.id == playlistId,
      orElse: () => null,
    );
    if (playlist == null) throw StateError('找不到目标云端歌单，请先刷新歌单列表');
    if (!canAddWorksToCloudPlaylist(playlist)) {
      throw StateError('无权修改此 ASMR.ONE 歌单');
    }
    final source = await _resolveAsmrOneWork(rj);
    if (source == null) {
      throw StateError('ASMR.ONE 中找不到对应的 $rj，无法按 RJ 号同步');
    }
    final knownMembership =
        currentMembership ??
        (await cloudPlaylistMembershipsFor(rj)).contains(playlistId);
    if (knownMembership != isMember) {
      if (isMember) {
        await repository.addWorksToPlaylist(accessToken, playlistId, [
          source.sourceId,
        ]);
      } else {
        await repository.removeWorksFromPlaylist(accessToken, playlistId, [
          source.sourceId,
        ]);
      }
    }
    await works.setAccountPlaylistMembership(
      sourceKey: 'asmr-one',
      playlistId: playlistId,
      rjInput: rj,
      isMember: isMember,
    );
    if (playlist.name == '__SYS_PLAYLIST_LIKED') {
      await works.setFavorite(rj, isMember, sourceKey: 'asmr-one');
      await onCloudFavoritesChanged?.call();
    }
    if (refreshSelected && selectedCloudPlaylistId == playlistId) {
      await refreshSelectedCloudPlaylist();
    } else {
      notifyListeners();
    }
    _log('云端歌单成员更新 source=asmr-one isMember=$isMember');
  }

  Future<bool> setAsmrOneFavorite(String rj, bool isFavorite) async {
    final normalizedRj = normalizeRj(rj);
    await works.setFavorite(normalizedRj, isFavorite, sourceKey: 'local');
    await onCloudFavoritesChanged?.call();
    _log('本地收藏更新 source=asmr-one isFavorite=$isFavorite rj=$normalizedRj');
    final synced = await setAsmrOneOfficialFavourite(normalizedRj, isFavorite);
    _log('官方收藏同步完成 isFavorite=$isFavorite success=$synced rj=$normalizedRj');
    return synced;
  }

  Future<bool> setAsmrOneOfficialFavourite(String rj, bool isFavorite) async {
    final normalizedRj = normalizeRj(rj);
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) return false;
    try {
      final source = await _resolveAsmrOneWork(normalizedRj);
      final workId = int.tryParse(source?.sourceId ?? '');
      if (workId == null) return false;
      final work = await works.getWork(normalizedRj);
      final hasReview =
          work?.personalRating != null ||
          (work?.personalReview?.trim().isNotEmpty ?? false);
      if (isFavorite) {
        await repository.setReviewProgress(
          accessToken,
          workId: workId,
          progress: ListeningState.marked.key,
        );
      } else if (hasReview) {
        await repository.setReviewProgress(
          accessToken,
          workId: workId,
          progress: null,
        );
      } else {
        await repository.deleteReview(accessToken, workId: workId);
      }
      if (isFavorite) {
        _officialFavouriteRjs.add(normalizedRj);
      } else {
        _officialFavouriteRjs.remove(normalizedRj);
      }
      await onCloudFavoritesChanged?.call();
      if (isOfficialFavouritesSelected) {
        await _loadOfficialFavourites(accessToken);
      }
      return true;
    } catch (exception) {
      _log(
        '官方收藏同步失败 errorType=${exception.runtimeType} rj=$normalizedRj',
        level: DeveloperLogLevel.warning,
      );
      return false;
    }
  }

  Future<bool> setEaraFavorite(String rjInput, bool isFavorite) async {
    final rj = normalizeRj(rjInput);
    await works.setFavorite(rj, isFavorite, sourceKey: 'eara');
    _log('本地收藏更新 source=eara isFavorite=$isFavorite rj=$rj');
    if (!isLoggedIn) {
      _log('跨源收藏同步跳过 reason=not-logged-in rj=$rj');
      return false;
    }
    try {
      final source = await _resolveAsmrOneWork(rj);
      if (source == null) return false;
      final playlist = isFavorite
          ? await _ensureOtherSourcePlaylist()
          : cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
              (item) =>
                  item?.name == otherSourcePlaylistName &&
                  canManageCloudPlaylistWorks(item!),
              orElse: () => null,
            );
      if (playlist == null) return false;
      final cachedMemberships = await works.listAccountPlaylistRjs(
        'asmr-one',
        playlist.id,
      );
      if (isFavorite && cachedMemberships.contains(rj)) return false;
      if (isFavorite) {
        await repository.addWorksToPlaylist(token!, playlist.id, [
          source.sourceId,
        ]);
      } else {
        await repository.removeWorksFromPlaylist(token!, playlist.id, [
          source.sourceId,
        ]);
      }
      await works.cacheAccountPlaylist(
        sourceKey: 'asmr-one',
        playlistId: playlist.id,
        name: playlist.name,
        metadataJson: jsonEncode(playlist.toJson()),
      );
      await works.setAccountPlaylistMembership(
        sourceKey: 'asmr-one',
        playlistId: playlist.id,
        rjInput: rj,
        isMember: isFavorite,
      );
      if (selectedCloudPlaylistId == playlist.id) {
        await refreshSelectedCloudPlaylist();
      }
      notifyListeners();
      _log(
        '跨源收藏同步完成 source=eara matched=true '
        'isFavorite=$isFavorite rj=$rj',
      );
      return isFavorite;
    } catch (exception) {
      _log(
        '跨源收藏同步失败 errorType=${exception.runtimeType} rj=$rj',
        level: DeveloperLogLevel.warning,
      );
      return false;
    }
  }

  Future<void> syncPendingEaraFavorites() async {
    if (!isLoggedIn) return;
    final rjs = await works.listSourceFavoriteRjs('eara');
    _log('跨源收藏待同步 count=${rjs.length}');
    for (final rj in rjs) {
      await setEaraFavorite(rj, true);
    }
  }

  Future<void> syncPersonalReviews() async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) return;
    var imported = 0;
    try {
      var pageNumber = 1;
      while (true) {
        final page = await repository.listReviews(
          accessToken,
          page: pageNumber,
        );
        for (final source in page.items) {
          imported++;
          final metadata = _metadata(source.metadataJson);
          await works.upsertSourceWork(source);
          await works.setPersonalReview(
            source.rj,
            rating: _readRating(
              metadata['rating'] ??
                  metadata['userRating'] ??
                  metadata['user_rating'],
            ),
            reviewText: (metadata['review_text'] ?? metadata['reviewText'])
                ?.toString(),
          );
          final progress = metadata['progress']?.toString();
          final state = ListeningState.values.where(
            (value) => value.key == progress,
          );
          if (state.isNotEmpty) {
            final local = await works.getWork(source.rj);
            if (local?.isFavorite == true) {
              await works.setListeningState(source.rj, state.first);
            }
          }
        }
        if (!page.hasNextPage) break;
        pageNumber++;
      }
      _log('个人评价同步完成 imported=$imported');
    } catch (exception) {
      _log(
        '个人评价同步失败 imported=$imported errorType=${exception.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      // Review import is best-effort and must not invalidate login.
    }
  }

  Future<void> syncCatalogTerms({bool force = false}) {
    final running = _catalogTermSync;
    if (running != null) return running;
    final sync = _syncCatalogTerms(force: force);
    _catalogTermSync = sync;
    return sync.whenComplete(() {
      if (identical(_catalogTermSync, sync)) _catalogTermSync = null;
    });
  }

  Future<void> _syncCatalogTerms({required bool force}) async {
    try {
      if (!force) {
        final needsRefresh = await works.catalogTermsNeedRefresh(
          sourceKey: 'asmr-one',
        );
        if (!needsRefresh) {
          _log('标签目录同步跳过 reason=fresh');
          return;
        }
      }
      _log('标签目录同步开始');
      var accessToken = token;
      var authMode = 'account';
      if (accessToken == null || accessToken.isEmpty) {
        accessToken = (await repository.login('guest', 'guest')).token;
        authMode = 'guest';
      }

      Future<Map<CatalogTermKind, List<CatalogTermRecord>>> fetchAll(
        String token,
      ) async {
        final lists = await Future.wait(
          CatalogTermKind.values.map(
            (kind) => repository.listCatalogTerms(token, kind),
          ),
        );
        return {
          for (var index = 0; index < CatalogTermKind.values.length; index++)
            CatalogTermKind.values[index]: lists[index],
        };
      }

      late Map<CatalogTermKind, List<CatalogTermRecord>> termsByKind;
      try {
        termsByKind = await fetchAll(accessToken);
      } on AsmrOneHttpException catch (exception) {
        if ((exception.statusCode != 401 && exception.statusCode != 403) ||
            authMode == 'guest') {
          rethrow;
        }
        _log('标签目录账户令牌失效，改用访客读取', level: DeveloperLogLevel.warning);
        accessToken = (await repository.login('guest', 'guest')).token;
        authMode = 'guest';
        termsByKind = await fetchAll(accessToken);
      }
      await works.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: termsByKind,
      );
      final total = termsByKind.values.fold<int>(
        0,
        (count, terms) => count + terms.length,
      );
      _log('标签目录同步完成 mode=$authMode entries=$total');
    } catch (exception) {
      _log(
        '标签目录同步失败 errorType=${exception.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
    }
  }

  Future<bool> setPersonalReview(
    String rjInput, {
    required double? rating,
    required String? reviewText,
  }) async {
    final rj = normalizeRj(rjInput);
    final normalizedText = reviewText?.trim();
    await works.setPersonalReview(
      rj,
      rating: rating,
      reviewText: normalizedText == null || normalizedText.isEmpty
          ? null
          : normalizedText,
    );
    _log(
      '个人评价本地更新 rj=$rj hasRating=${rating != null} '
      'reviewLength=${normalizedText?.length ?? 0}',
    );
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) return false;
    try {
      final source = await _resolveAsmrOneWork(rj);
      final workId = int.tryParse(source?.sourceId ?? '');
      if (workId == null) return false;
      if (rating == null &&
          (normalizedText == null || normalizedText.isEmpty)) {
        await repository.deleteReview(accessToken, workId: workId);
      } else {
        await repository.saveReview(
          accessToken,
          workId: workId,
          rating: rating,
          reviewText: normalizedText,
          progress: hasOfficialFavourite(rj) ? ListeningState.marked.key : null,
        );
      }
      return true;
    } catch (exception) {
      _log(
        '个人评价云端同步失败 errorType=${exception.runtimeType} rj=$rj',
        level: DeveloperLogLevel.warning,
      );
      return false;
    }
  }

  Future<AsmrOnePlaylist> _ensureOtherSourcePlaylist() async {
    if (cloudPlaylists.isEmpty) await loadCloudPlaylists();
    if (cloudPlaylistError != null) {
      throw StateError(cloudPlaylistError!);
    }
    AsmrOnePlaylist? findOwned() {
      for (final playlist in cloudPlaylists) {
        if (playlist.name == otherSourcePlaylistName &&
            canManageCloudPlaylistWorks(playlist)) {
          return playlist;
        }
      }
      return null;
    }

    final existing = findOwned();
    if (existing != null) return existing;
    await repository.createPlaylist(
      token!,
      name: otherSourcePlaylistName,
      description: '从 Eara 等其他音频来源匹配并同步的作品',
      privacy: 0,
    );
    await loadCloudPlaylists();
    final created = findOwned();
    if (created == null) {
      throw StateError('云端歌单创建后未能刷新，请稍后重试');
    }
    return created;
  }

  Future<CloudPlaylistSyncResult> syncOtherSourceFavoritesToPlaylist(
    String playlistId,
  ) async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户');
    }
    if (isSyncingOtherFavorites) {
      throw StateError('正在同步，请稍后再试');
    }
    final playlist = cloudPlaylists.cast<AsmrOnePlaylist?>().firstWhere(
      (item) => item?.id == playlistId,
      orElse: () => null,
    );
    if (playlist == null) throw StateError('找不到目标云端歌单，请先刷新歌单列表');
    if (!canAddWorksToCloudPlaylist(playlist)) {
      throw StateError('无权修改此 ASMR.ONE 歌单');
    }
    isSyncingOtherFavorites = true;
    cloudPlaylistError = null;
    notifyListeners();
    try {
      final favorites = playlist.name == otherSourcePlaylistName
          ? await works.listSourceFavorites('eara')
          : await works.listSavedFromOtherSources();
      final addIds = <String>[];
      final addRjs = <String>[];
      var alreadyPresent = 0;
      var notFound = 0;
      for (final favorite in favorites) {
        final source = await _resolveAsmrOneWork(favorite.rj);
        if (source == null) {
          notFound++;
          continue;
        }
        final memberships = await repository.getWorkPlaylistMembership(
          accessToken,
          source.sourceId,
        );
        for (final membership in memberships) {
          await works.cacheAccountPlaylist(
            sourceKey: 'asmr-one',
            playlistId: membership.playlistId,
            name: membership.name,
          );
          await works.setAccountPlaylistMembership(
            sourceKey: 'asmr-one',
            playlistId: membership.playlistId,
            rjInput: favorite.rj,
            isMember: membership.exists,
          );
        }
        if (memberships.any(
          (membership) =>
              membership.playlistId == playlistId && membership.exists,
        )) {
          alreadyPresent++;
        } else {
          addIds.add(source.sourceId);
          addRjs.add(favorite.rj);
        }
      }
      if (addIds.isNotEmpty) {
        await repository.addWorksToPlaylist(accessToken, playlistId, addIds);
        for (final rj in addRjs) {
          await works.setAccountPlaylistMembership(
            sourceKey: 'asmr-one',
            playlistId: playlistId,
            rjInput: rj,
            isMember: true,
          );
        }
      }
      if (selectedCloudPlaylistId == playlistId) {
        await refreshSelectedCloudPlaylist();
      }
      final result = CloudPlaylistSyncResult(
        added: addIds.length,
        alreadyPresent: alreadyPresent,
        notFound: notFound,
      );
      _log(
        '云端歌单同步完成 added=${result.added} '
        'alreadyPresent=${result.alreadyPresent} notFound=${result.notFound}',
      );
      return result;
    } on Object catch (error) {
      _log(
        '云端歌单同步失败 errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
      rethrow;
    } finally {
      isSyncingOtherFavorites = false;
      notifyListeners();
    }
  }

  Future<SourceWork?> _resolveAsmrOneWork(String rjInput) async {
    final rj = normalizeRj(rjInput);
    final cached = await works.getWork(rj);
    if (cached != null) {
      for (final source in cached.sourceWorks) {
        if (source.sourceKey == 'asmr-one') return source;
      }
    }
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty) return null;
    final page = await repository.search(accessToken, rj, pageSize: 50);
    for (final source in page.items) {
      if (normalizeRj(source.rj) != rj || source.sourceId.isEmpty) continue;
      await works.upsertSourceWork(source);
      return source;
    }
    return null;
  }

  Map<String, dynamic> _metadata(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final decoded = jsonDecode(json);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }

  double? _readRating(Object? value) {
    if (value is num) return value.toDouble().clamp(0, 5).toDouble();
    return double.tryParse(value?.toString() ?? '')?.clamp(0, 5).toDouble();
  }

  Future<void> syncCatalog() async {
    final accessToken = token;
    if (accessToken == null || isSyncing) return;
    _log('作品目录同步开始');
    isSyncing = true;
    error = null;
    importedWorks = 0;
    notifyListeners();
    final startedAt = DateTime.now().toUtc().toIso8601String();
    final runId = await database.database.insert('sync_runs', {
      'source_key': 'asmr-one',
      'status': 'running',
      'cursor': '1',
      'started_at': startedAt,
    });
    final failedRuns = await database.database.query(
      'sync_runs',
      columns: ['cursor'],
      where: "source_key = 'asmr-one' AND status = 'failed'",
      orderBy: 'id DESC',
      limit: 1,
    );
    var pageNumber =
        int.tryParse(
          failedRuns.isEmpty ? '' : '${failedRuns.first['cursor']}',
        ) ??
        1;
    try {
      while (true) {
        final page = await repository.listWorks(accessToken, page: pageNumber);
        for (final work in page.items) {
          if (work.rj.isEmpty || work.sourceId.isEmpty) continue;
          final tracks = await repository.getTracks(accessToken, work.sourceId);
          final detail = await repository.getWork(
            accessToken,
            work.sourceId,
            tracks: tracks,
          );
          if (detail.rj.isEmpty || detail.sourceId.isEmpty) continue;
          await works.upsertSourceWork(detail);
          importedWorks++;
          notifyListeners();
        }
        pageNumber++;
        await database.database.update(
          'sync_runs',
          {'cursor': '$pageNumber'},
          where: 'id = ?',
          whereArgs: [runId],
        );
        if (!page.hasNextPage) break;
      }
      await database.database.update(
        'sync_runs',
        {
          'status': 'completed',
          'cursor': '$pageNumber',
          'finished_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [runId],
      );
      await database.database.update(
        'sync_runs',
        {'status': 'superseded'},
        where: "source_key = 'asmr-one' AND status = 'failed' AND id < ?",
        whereArgs: [runId],
      );
      _log('作品目录同步完成 imported=$importedWorks nextPage=$pageNumber');
    } catch (exception) {
      await database.database.update(
        'sync_runs',
        {
          'status': 'failed',
          'cursor': '$pageNumber',
          'finished_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [runId],
      );
      error = '目录同步在第 $pageNumber 页中断，可稍后继续同步';
      _log(
        '作品目录同步失败 imported=$importedWorks page=$pageNumber '
        'errorType=${exception.runtimeType}',
        level: DeveloperLogLevel.warning,
      );
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  String? _displayName(Map<String, dynamic> user) =>
      user['name']?.toString() ?? user['username']?.toString();
}
