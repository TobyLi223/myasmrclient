import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/local/account_session_store.dart';
import '../../data/local/app_database.dart';
import '../../data/local/work_repository.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../domain/rj_number.dart';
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
  AsmrOneAccountController({
    required this.repository,
    required this.sessionStore,
    required this.works,
    required this.database,
  });

  final AsmrOneRepository repository;
  final AccountTokenStore sessionStore;
  final WorkRepository works;
  final AppDatabase database;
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
  Future<void> Function()? onCloudFavoritesChanged;
  bool isSyncingOtherFavorites = false;

  bool get isLoggedIn => token != null && token!.isNotEmpty;

  void setShowCloudPlaylists(bool value) {
    if (showCloudPlaylists == value) return;
    showCloudPlaylists = value;
    notifyListeners();
  }

  Future<void> loadSession() async {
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
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> validateSession() async {
    final stored = token;
    if (stored == null) return;
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final user = await repository.getCurrentUser(stored);
      userName = _displayName(user);
      await loadCloudPlaylists();
    } catch (exception) {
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
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final session = await repository.login(name, password);
      await sessionStore.saveToken(session.token);
      token = session.token;
      userName = _displayName(session.user) ?? name;
      await loadCloudPlaylists();
    } catch (_) {
      error = '登录失败，请检查用户名、密码和网络连接';
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    await sessionStore.clear();
    token = null;
    userName = null;
    error = null;
    cloudPlaylists = const [];
    selectedCloudPlaylistId = null;
    cloudPlaylistWorks = const [];
    cloudPlaylistError = null;
    showCloudPlaylists = false;
    notifyListeners();
  }

  Future<void> loadCloudPlaylists() async {
    final accessToken = token;
    if (accessToken == null || accessToken.isEmpty || isLoadingCloudPlaylists) {
      return;
    }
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
        if (!cloudPlaylists.any(
          (playlist) => playlist.id == selectedCloudPlaylistId,
        )) {
          selectedCloudPlaylistId = cloudPlaylists.first.id;
        }
        final cachedSelectedId = selectedCloudPlaylistId;
        if (cachedSelectedId != null) {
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
      if (!playlists.any(
        (playlist) => playlist.id == selectedCloudPlaylistId,
      )) {
        selectedCloudPlaylistId = playlists.isEmpty ? null : playlists.first.id;
      }
      final likedPlaylist = _likedPlaylist;
      if (likedPlaylist != null) {
        await _loadCloudPlaylistWorks(accessToken, likedPlaylist.id);
      }
      final selectedId = selectedCloudPlaylistId;
      if (selectedId == null || selectedId == likedPlaylist?.id) {
        cloudPlaylistWorks = const [];
      } else {
        await _loadCloudPlaylistWorks(accessToken, selectedId);
      }
    } catch (_) {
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
    cloudPlaylistWorks = const [];
    cloudPlaylistError = null;
    final accessToken = token;
    if (accessToken == null || playlistId == null) {
      notifyListeners();
      return;
    }
    await _loadCloudPlaylistWorks(accessToken, playlistId);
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
        await repository.addWorksToPlaylist(
          accessToken,
          playlistId,
          [source.sourceId],
        );
      } else {
        await repository.removeWorksFromPlaylist(
          accessToken,
          playlistId,
          [source.sourceId],
        );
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
  }

  Future<void> setAsmrOneFavorite(String rj, bool isFavorite) async {
    if (token == null || token!.isEmpty) {
      throw StateError('请先登录 ASMR.ONE 账户以同步“我喜欢的”');
    }
    if (_likedPlaylist == null) await loadCloudPlaylists();
    final playlist = _likedPlaylist;
    if (playlist == null) {
      throw StateError(cloudPlaylistError ?? '账户中没有“我喜欢的”系统歌单');
    }
    await setCloudPlaylistMembership(
      playlistId: playlist.id,
      rj: rj,
      isMember: isFavorite,
    );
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
      final favorites = await works.listSavedFromOtherSources();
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
      return CloudPlaylistSyncResult(
        added: addIds.length,
        alreadyPresent: alreadyPresent,
        notFound: notFound,
      );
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

  Future<void> syncCatalog() async {
    final accessToken = token;
    if (accessToken == null || isSyncing) return;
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
    } catch (_) {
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
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  String? _displayName(Map<String, dynamic> user) =>
      user['name']?.toString() ?? user['username']?.toString();
}
