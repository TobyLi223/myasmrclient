import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../app/route_names.dart';
import '../../app/detail_navigation_gate.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/saved_work_options.dart';
import '../../domain/source_work.dart';
import '../../domain/source_display_name.dart';
import '../../domain/work.dart';
import '../../domain/global_keyword_filter.dart';
import '../../domain/work_card_metadata.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../data/remote/eara_repository.dart';
import '../account/asmr_one_account_controller.dart';
import '../discover/work_card.dart';
import '../library/library_controller.dart';
import '../media/media_file_service.dart';
import '../player/playback_controller.dart';
import '../player/player_layout.dart';
import '../settings/app_settings_controller.dart';
import '../work/work_detail_screen.dart';

class SavedScreen extends StatelessWidget {
  const SavedScreen({
    super.key,
    this.controller,
    this.account,
    this.playback,
    this.mediaHeaders,
    this.settings,
    this.developerLogs,
    this.onTagTap,
    this.onLoadSourceTracks,
    this.earaRepository,
  });

  final LibraryController? controller;
  final AsmrOneAccountController? account;
  final PlaybackController? playback;
  final MediaHeadersLoader? mediaHeaders;
  final AppSettingsController? settings;
  final DeveloperLogService? developerLogs;
  final ValueChanged<String>? onTagTap;
  final Future<SourceWork> Function(SourceWork source)? onLoadSourceTracks;
  final EaraRepository? earaRepository;

  void _recordFailure(
    AsmrOneAccountController? account,
    String operation,
    Object error,
  ) {
    final logs = developerLogs ?? account?.developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(
            '$operation 失败 errorType=${error.runtimeType}',
            level: DeveloperLogLevel.warning,
          )
          .catchError((_) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) return const Center(child: Text('还没有收藏的作品'));
    return AnimatedBuilder(
      animation: Listenable.merge([
        c,
        if (account != null) account,
        if (settings != null) settings,
        if (playback != null) playback,
      ]),
      builder: (context, _) {
        final categories =
            settings?.settings.cardTagOrder ?? CardTagCategory.defaults;
        final visible =
            settings?.settings.visibleCardTags ??
            CardTagCategory.defaults.toSet();
        final categoryColorKeys =
            settings?.settings.cardTagColors ??
            const <CardTagCategory, String>{};
        final isLandscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final minimumCardWidth = isLandscape
            ? settings?.settings.cardMinWidthLandscape ?? 360
            : settings?.settings.cardMinWidth ?? 170;
        final colorCardsByAge = settings?.settings.colorCardsByAge ?? false;
        final globalFilter = GlobalKeywordFilter.parse(
          settings?.settings.globalFilterText ?? '',
        );
        bool passesGlobalFilter(SourceWork work) {
          final metadata = WorkCardMetadata.fromSourceWork(work);
          return globalFilter.matches(
            title: work.title,
            rj: work.rj,
            tags: work.tags,
            voiceActors:
                metadata.valueFor(CardTagCategory.voiceActors)?.split(',') ??
                const [],
            circles:
                metadata.valueFor(CardTagCategory.circle)?.split(',') ??
                const [],
          );
        }

        final visibleSaved = c.saved
            .where((work) {
              return passesGlobalFilter(_cardSource(work));
            })
            .toList(growable: false);
        final visibleReviewed = c.reviewed
            .where((work) => passesGlobalFilter(_cardSource(work)))
            .toList(growable: false);
        final accountController = account;
        final showCloudPlaylists =
            accountController?.showCloudPlaylists ?? false;
        final showPersonalReviews =
            !showCloudPlaylists && c.showPersonalReviews;
        final selectedCloudPlaylist = accountController == null
            ? null
            : _selectedCloudPlaylist(accountController);
        final canManageSelectedCloudPlaylist =
            selectedCloudPlaylist != null &&
            accountController != null &&
            accountController.canAddWorksToCloudPlaylist(selectedCloudPlaylist);
        final visibleCloudWorks =
            accountController?.cloudPlaylistWorks
                .where((work) {
                  final sourceWork = work.sourceWorks.firstWhere(
                    (source) => source.sourceKey == 'asmr-one',
                    orElse: () => _cardSource(work),
                  );
                  return passesGlobalFilter(sourceWork);
                })
                .toList(growable: false) ??
            const <Work>[];
        final displayedCount = showCloudPlaylists
            ? visibleCloudWorks.length
            : showPersonalReviews
            ? visibleReviewed.length
            : visibleSaved.length;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            MediaQuery.paddingOf(context).top + 18,
            14,
            8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      showCloudPlaylists
                          ? '云端收藏'
                          : showPersonalReviews
                          ? '我的评价'
                          : '本地收藏',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text('$displayedCount 部'),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: showCloudPlaylists
                        ? '刷新云端收藏'
                        : showPersonalReviews
                        ? '刷新个人评价'
                        : '刷新收藏',
                    onPressed: showCloudPlaylists
                        ? accountController == null ||
                                  accountController.isLoadingCloudPlaylists
                              ? null
                              : accountController.refreshSelectedCloudPlaylist
                        : c.isLoading
                        ? null
                        : c.load,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: [
                        const ButtonSegment(value: 0, label: Text('本地收藏')),
                        if (accountController != null)
                          const ButtonSegment(value: 2, label: Text('云端收藏')),
                      ],
                      selected: {showCloudPlaylists ? 2 : 0},
                      onSelectionChanged: (selection) {
                        final showCloud = selection.first == 2;
                        c.setShowPersonalReviews(false);
                        accountController?.setShowCloudPlaylists(showCloud);
                        if (showCloud &&
                            accountController?.isLoggedIn == true) {
                          accountController!.loadCloudPlaylists();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    key: const ValueKey('saved-reviews-shortcut'),
                    tooltip: '我的评价',
                    onPressed: () {
                      c.setShowPersonalReviews(true);
                      accountController?.setShowCloudPlaylists(false);
                    },
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(44),
                      padding: EdgeInsets.zero,
                      shape: const CircleBorder(),
                    ),
                    icon: const Text('评'),
                  ),
                ],
              ),
              if (!showCloudPlaylists &&
                  !showPersonalReviews &&
                  c.error != null)
                MaterialBanner(
                  content: Text(c.error!),
                  actions: [
                    TextButton(onPressed: c.load, child: const Text('重试')),
                  ],
                ),
              if (!showCloudPlaylists && !showPersonalReviews)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DropdownButtonFormField<String?>(
                    key: ValueKey(
                      'saved-source-${c.selectedSavedSourceKey ?? 'all'}',
                    ),
                    initialValue: c.selectedSavedSourceKey,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '收藏来源',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('全部来源'),
                      ),
                      for (final entry in c.savedSourceCounts.entries)
                        DropdownMenuItem<String?>(
                          value: entry.key,
                          child: Text(
                            '${_favoriteSourceLabel(entry.key)}（${entry.value}）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: c.isLoading ? null : c.selectSavedSource,
                  ),
                ),
              if (!showCloudPlaylists && !showPersonalReviews)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int?>(
                        key: ValueKey(
                          'saved-collection-${c.selectedSavedCollectionId}',
                        ),
                        initialValue: c.selectedSavedCollectionId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '收藏分类',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          DropdownMenuItem<int?>(
                            value: null,
                            child: Text('我的收藏（${c.totalSavedCount}）'),
                          ),
                          for (final collection in c.savedCollections)
                            DropdownMenuItem<int?>(
                              value: collection.id,
                              child: Text(
                                '${collection.name}（${collection.workCount}）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: c.isLoading ? null : c.selectSavedCollection,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('saved-create-collection'),
                      tooltip: '新建收藏分类',
                      onPressed: c.isLoading
                          ? null
                          : () => _createCollection(context, c),
                      icon: const Icon(Icons.create_new_folder_outlined),
                    ),
                    PopupMenuButton<String>(
                      key: const ValueKey('saved-collection-actions'),
                      tooltip: '分类操作',
                      enabled:
                          !c.isLoading && c.selectedSavedCollectionId != null,
                      onSelected: (action) async {
                        final id = c.selectedSavedCollectionId!;
                        final collection = c.savedCollections.firstWhere(
                          (item) => item.id == id,
                        );
                        if (action == 'rename') {
                          final name = await _collectionNameDialog(
                            context,
                            title: '重命名收藏分类',
                            initialValue: collection.name,
                          );
                          if (name == null || !context.mounted) return;
                          await _runCollectionAction(
                            context,
                            () => c.renameSavedCollection(id, name),
                          );
                        } else if (action == 'delete') {
                          final confirmed = await _confirmDeleteCollection(
                            context,
                            collection.name,
                          );
                          if (!confirmed || !context.mounted) return;
                          await _runCollectionAction(
                            context,
                            () => c.deleteSavedCollection(id),
                          );
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'rename',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined),
                              SizedBox(width: 12),
                              Text('重命名'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline),
                              SizedBox(width: 12),
                              Text('删除分类'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              if (showCloudPlaylists && accountController != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(
                            'cloud-playlist-${accountController.selectedCloudPlaylistId}',
                          ),
                          initialValue:
                              accountController.isOfficialFavouritesSelected ||
                                  accountController.cloudPlaylists.any(
                                    (playlist) =>
                                        playlist.id ==
                                        accountController
                                            .selectedCloudPlaylistId,
                                  )
                              ? accountController.selectedCloudPlaylistId
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'ASMR.ONE 收藏夹与歌单',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            DropdownMenuItem(
                              value: AsmrOneAccountController
                                  .officialFavouritesFolderId,
                              child: Text(
                                '我的收藏（${accountController.cloudPlaylistWorks.length}）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final playlist
                                in accountController.cloudPlaylists)
                              DropdownMenuItem(
                                value: playlist.id,
                                child: Text(
                                  '${playlist.displayName}（${playlist.worksCount ?? 0}）',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged:
                              accountController.isLoadingCloudPlaylists ||
                                  accountController.isLoadingCloudPlaylistWorks
                              ? null
                              : accountController.selectCloudPlaylist,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('cloud-playlist-create'),
                        tooltip: '新建云端歌单',
                        onPressed: accountController.isLoadingCloudPlaylists
                            ? null
                            : () => _editCloudPlaylist(
                                context,
                                accountController,
                              ),
                        icon: const Icon(Icons.create_new_folder_outlined),
                      ),
                      PopupMenuButton<String>(
                        key: const ValueKey('cloud-playlist-actions'),
                        tooltip: '歌单操作',
                        enabled: accountController.cloudPlaylists.any(
                          (playlist) =>
                              playlist.id ==
                                  accountController.selectedCloudPlaylistId &&
                              accountController.canManageCloudPlaylist(
                                playlist,
                              ),
                        ),
                        onSelected: (action) async {
                          final playlist = accountController.cloudPlaylists
                              .firstWhere(
                                (playlist) =>
                                    playlist.id ==
                                    accountController.selectedCloudPlaylistId,
                              );
                          if (action == 'edit') {
                            await _editCloudPlaylist(
                              context,
                              accountController,
                              playlist: playlist,
                            );
                          } else if (action == 'delete') {
                            await _deleteCloudPlaylist(
                              context,
                              accountController,
                              playlist,
                            );
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined),
                                SizedBox(width: 12),
                                Text('编辑歌单'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(Icons.delete_outline),
                                SizedBox(width: 12),
                                Text('删除歌单'),
                              ],
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: '重新加载云端歌单',
                        onPressed: accountController.isLoadingCloudPlaylists
                            ? null
                            : accountController.loadCloudPlaylists,
                        icon: const Icon(Icons.sync),
                      ),
                      IconButton(
                        key: const ValueKey('sync-other-source-favorites'),
                        tooltip: '把其他来源的收藏加入当前歌单',
                        onPressed:
                            accountController.selectedCloudPlaylistId == null ||
                                !canManageSelectedCloudPlaylist ||
                                accountController.isSyncingOtherFavorites
                            ? null
                            : () => _syncOtherSourceFavorites(
                                context,
                                accountController,
                                accountController.selectedCloudPlaylistId!,
                                c,
                              ),
                        icon: accountController.isSyncingOtherFavorites
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_upload_outlined),
                      ),
                    ],
                  ),
                ),
              if (!showCloudPlaylists && !showPersonalReviews)
                const SizedBox(height: 4),
              if (!showCloudPlaylists && !showPersonalReviews)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<SavedSortOption>(
                        key: const ValueKey('saved-sort'),
                        initialValue: c.savedSort,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '排序方式',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final option in SavedSortOption.values)
                            DropdownMenuItem(
                              value: option,
                              child: Text(option.label),
                            ),
                        ],
                        onChanged: c.isLoading
                            ? null
                            : (value) {
                                if (value != null) c.setSavedSort(value);
                              },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      key: const ValueKey('saved-sort-direction'),
                      tooltip: c.savedSortDirection.label,
                      onPressed: c.isLoading
                          ? null
                          : () => c.setSavedSortDirection(
                              c.savedSortDirection ==
                                      SavedSortDirection.ascending
                                  ? SavedSortDirection.descending
                                  : SavedSortDirection.ascending,
                            ),
                      icon: Icon(
                        c.savedSortDirection == SavedSortDirection.ascending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: DropdownButtonFormField<ListeningState?>(
                        key: const ValueKey('saved-listening-state-filter'),
                        initialValue: c.savedListeningState,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '聆听状态',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<ListeningState?>(
                            value: null,
                            child: Text('全部'),
                          ),
                          for (final state in ListeningState.values)
                            DropdownMenuItem<ListeningState?>(
                              value: state,
                              child: Text(state.label),
                            ),
                        ],
                        onChanged: c.isLoading
                            ? null
                            : c.setSavedListeningState,
                      ),
                    ),
                  ],
                ),
              if (!showCloudPlaylists &&
                  c.isLoading &&
                  (showPersonalReviews ? c.reviewed : c.saved).isNotEmpty)
                const LinearProgressIndicator(minHeight: 2),
              if (showCloudPlaylists &&
                  accountController != null &&
                  (accountController.isLoadingCloudPlaylists ||
                      accountController.isLoadingCloudPlaylistWorks) &&
                  accountController.cloudPlaylistWorks.isNotEmpty)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: showCloudPlaylists
                    ? _cloudPlaylistBody(
                        context,
                        account: accountController,
                        library: c,
                        categories: categories,
                        visible: visible,
                        categoryColorKeys: categoryColorKeys,
                        minimumCardWidth: minimumCardWidth.toDouble(),
                        colorCardsByAge: colorCardsByAge,
                        visibleWorks: visibleCloudWorks,
                      )
                    : c.isLoading && c.saved.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : (showPersonalReviews ? visibleReviewed : visibleSaved)
                          .isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              showPersonalReviews
                                  ? '还没有个人评价。'
                                  : c.saved.isNotEmpty
                                  ? '没有符合关键词筛选的作品。'
                                  : c.savedListeningState == null &&
                                        c.selectedSavedCollectionId == null
                                  ? '收藏的作品会保存在这里，方便下次继续收听。'
                                  : c.selectedSavedCollectionId != null
                                  ? '此收藏分类中还没有作品。'
                                  : '当前聆听状态下没有作品。',
                              textAlign: TextAlign.center,
                            ),
                            if (c.selectedSavedCollectionId != null)
                              TextButton(
                                onPressed: () => c.selectSavedCollection(null),
                                child: const Text('显示全部分类'),
                              ),
                            if (c.savedListeningState != null)
                              TextButton(
                                onPressed: () => c.setSavedListeningState(null),
                                child: const Text('取消聆听状态筛选'),
                              ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: c.load,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final displayedLocalWorks = showPersonalReviews
                                ? visibleReviewed
                                : visibleSaved;
                            return CustomScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              slivers: [
                                SliverPadding(
                                  padding: const EdgeInsets.only(
                                    top: 4,
                                    bottom: 8,
                                  ),
                                  sliver: WorkCardGridSliver(
                                    columnCount: workCardColumnCount(
                                      constraints.maxWidth,
                                      minimumCardWidth,
                                    ),
                                    itemCount: displayedLocalWorks.length,
                                    itemBuilder: (context, index) {
                                      final work = displayedLocalWorks[index];
                                      final sourceWork = _cardSource(work);
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          WorkCard(
                                            work: sourceWork,
                                            account: account,
                                            orderedCategories: categories,
                                            visibleCategories: visible,
                                            categoryColorKeys:
                                                categoryColorKeys,
                                            valueColorKeys:
                                                settings
                                                    ?.settings
                                                    .cardValueColors ??
                                                const {},
                                            colorCardsByAge: colorCardsByAge,
                                            onTagTap: onTagTap,
                                            onEditionTap: onTagTap,
                                            onTap: () async {
                                              final navigationKey =
                                                  'saved:${work.rj}';
                                              if (!DetailNavigationGate.shared
                                                  .tryEnter(navigationKey)) {
                                                return;
                                              }
                                              try {
                                                await Navigator.of(
                                                  context,
                                                ).push(
                                                  MaterialPageRoute<void>(
                                                    settings: const RouteSettings(
                                                      name: workDetailRouteName,
                                                    ),
                                                    builder: (_) => WorkDetailScreen(
                                                      work: work,
                                                      repository: c.works,
                                                      onChanged: c.load,
                                                      playback: playback,
                                                      initialSourceKey:
                                                          sourceWork.sourceKey,
                                                      onLoadSourceTracks:
                                                          onLoadSourceTracks,
                                                      onLoadSimilarWorks:
                                                          earaRepository == null
                                                          ? null
                                                          : (work) async =>
                                                                (await earaRepository!
                                                                        .recommendationsForWork(
                                                                          work,
                                                                        ))
                                                                    .items,
                                                      mediaHeaders:
                                                          mediaHeaders,
                                                      account: account,
                                                      developerLogs:
                                                          developerLogs,
                                                      favoriteSourceKey:
                                                          _savedFavoriteSource(
                                                            work,
                                                            sourceWork
                                                                .sourceKey,
                                                          ),
                                                    ),
                                                  ),
                                                );
                                              } finally {
                                                DetailNavigationGate.shared
                                                    .leave(navigationKey);
                                              }
                                            },
                                          ),
                                          Align(
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.end,
                                              children: [
                                                if (showPersonalReviews) ...[
                                                  if (work.personalRating !=
                                                      null)
                                                    Text(
                                                      '${work.personalRating!.toStringAsFixed(1)} / 5',
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .labelMedium,
                                                    ),
                                                  if (work
                                                          .personalReview
                                                          ?.isNotEmpty ==
                                                      true)
                                                    Expanded(
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsetsDirectional.only(
                                                              start: 8,
                                                            ),
                                                        child: Text(
                                                          work.personalReview!,
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                    ),
                                                ] else ...[
                                                  PopupMenuButton<
                                                    ListeningState
                                                  >(
                                                    key: ValueKey(
                                                      'saved-state-${work.rj}',
                                                    ),
                                                    tooltip: '更改聆听状态',
                                                    onSelected: (state) async {
                                                      await _runCollectionAction(
                                                        context,
                                                        () =>
                                                            c.setListeningState(
                                                              work.rj,
                                                              state,
                                                            ),
                                                      );
                                                    },
                                                    itemBuilder: (context) => [
                                                      for (final state
                                                          in ListeningState
                                                              .values)
                                                        PopupMenuItem(
                                                          value: state,
                                                          child: Row(
                                                            children: [
                                                              if (work.listeningState ==
                                                                  state)
                                                                const Icon(
                                                                  Icons.check,
                                                                  size: 18,
                                                                )
                                                              else
                                                                const SizedBox(
                                                                  width: 18,
                                                                ),
                                                              const SizedBox(
                                                                width: 8,
                                                              ),
                                                              Text(state.label),
                                                            ],
                                                          ),
                                                        ),
                                                    ],
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsetsDirectional.only(
                                                            start: 8,
                                                            end: 4,
                                                          ),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            work
                                                                .listeningState
                                                                .label,
                                                            style:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .textTheme
                                                                    .labelMedium,
                                                          ),
                                                          const Icon(
                                                            Icons
                                                                .arrow_drop_down,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                  PopupMenuButton<int>(
                                                    key: ValueKey(
                                                      'saved-memberships-${work.rj}',
                                                    ),
                                                    tooltip: '加入或移出收藏分类',
                                                    enabled: c
                                                        .savedCollections
                                                        .isNotEmpty,
                                                    onSelected: (collectionId) async {
                                                      final isMember =
                                                          c
                                                              .savedCollectionIds[work
                                                                  .rj]
                                                              ?.contains(
                                                                collectionId,
                                                              ) ??
                                                          false;
                                                      await _runCollectionAction(
                                                        context,
                                                        () => c
                                                            .setSavedCollectionMembership(
                                                              collectionId,
                                                              work.rj,
                                                              !isMember,
                                                            ),
                                                      );
                                                    },
                                                    itemBuilder: (context) => [
                                                      for (final collection
                                                          in c.savedCollections)
                                                        CheckedPopupMenuItem<
                                                          int
                                                        >(
                                                          value: collection.id,
                                                          checked:
                                                              c
                                                                  .savedCollectionIds[work
                                                                      .rj]
                                                                  ?.contains(
                                                                    collection
                                                                        .id,
                                                                  ) ??
                                                              false,
                                                          child: Text(
                                                            '${collection.name}（${collection.workCount}）',
                                                          ),
                                                        ),
                                                    ],
                                                    child: const Padding(
                                                      padding:
                                                          EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                          ),
                                                      child: Icon(
                                                        Icons
                                                            .folder_open_outlined,
                                                        size: 20,
                                                      ),
                                                    ),
                                                  ),
                                                  if (accountController !=
                                                          null &&
                                                      accountController
                                                          .isLoggedIn)
                                                    IconButton(
                                                      key: ValueKey(
                                                        'saved-cloud-playlists-${work.rj}',
                                                      ),
                                                      tooltip: '管理云端歌单',
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      onPressed:
                                                          accountController
                                                                  .isLoadingCloudPlaylists ||
                                                              accountController
                                                                  .isLoadingCloudPlaylistWorks
                                                          ? null
                                                          : () => _editCloudPlaylistMembership(
                                                              context,
                                                              accountController,
                                                              work.rj,
                                                            ),
                                                      icon: const Icon(
                                                        Icons.playlist_add,
                                                        size: 20,
                                                      ),
                                                    ),
                                                ],
                                                IconButton(
                                                  key: ValueKey(
                                                    'saved-review-${work.rj}',
                                                  ),
                                                  tooltip: '编辑个人评价',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onPressed: () =>
                                                      _editPersonalReview(
                                                        context,
                                                        c,
                                                        work,
                                                        accountController,
                                                      ),
                                                  icon: Icon(
                                                    work.personalRating !=
                                                                null ||
                                                            work
                                                                    .personalReview
                                                                    ?.isNotEmpty ==
                                                                true
                                                        ? Icons.rate_review
                                                        : Icons
                                                              .rate_review_outlined,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                                SliverToBoxAdapter(
                                  child: SizedBox(
                                    height: mainShellBottomInset(
                                      playback,
                                      safeAreaBottom: MediaQuery.paddingOf(
                                        context,
                                      ).bottom,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  SourceWork _cardSource(Work work) {
    if (work.sourceWorks.isNotEmpty) {
      return work.sourceWorks.firstWhere(
        (source) => source.coverUrl?.trim().isNotEmpty ?? false,
        orElse: () => work.sourceWorks.first,
      );
    }
    return SourceWork(
      sourceKey: 'local',
      sourceId: work.rj,
      rj: work.rj,
      title: work.title,
    );
  }

  String _savedFavoriteSource(Work work, String displayedSourceKey) {
    final favorites = work.localFavoriteSources;
    if (favorites.contains(displayedSourceKey)) return displayedSourceKey;
    for (final sourceKey in favorites) {
      if (sourceKey != 'asmr-one' && sourceKey != 'local') return sourceKey;
    }
    if (favorites.contains('local')) return 'local';
    if (work.isCloudFavorite) return 'asmr-one';
    return displayedSourceKey;
  }

  String _favoriteSourceLabel(String sourceKey) =>
      sourceKey == 'asmr-one' ? 'ASMR.ONE 云端收藏' : sourceDisplayName(sourceKey);

  Future<void> _editPersonalReview(
    BuildContext context,
    LibraryController library,
    Work work,
    AsmrOneAccountController? account,
  ) async {
    final reviewText = TextEditingController(text: work.personalReview ?? '');
    var hasRating = work.personalRating != null;
    var rating = work.personalRating ?? 2.5;
    try {
      final result = await showDialog<({double? rating, String reviewText})>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('个人评价'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CheckboxListTile(
                    key: const ValueKey('personal-review-has-rating'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('添加评分'),
                    value: hasRating,
                    onChanged: (value) =>
                        setDialogState(() => hasRating = value ?? false),
                  ),
                  Slider(
                    key: const ValueKey('personal-review-rating'),
                    value: rating,
                    min: 0,
                    max: 5,
                    divisions: 10,
                    label: rating.toStringAsFixed(1),
                    onChanged: hasRating
                        ? (value) => setDialogState(() => rating = value)
                        : null,
                  ),
                  TextField(
                    key: const ValueKey('personal-review-text'),
                    controller: reviewText,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 2000,
                    decoration: const InputDecoration(
                      labelText: '短评',
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('personal-review-save'),
                onPressed: () => Navigator.pop(dialogContext, (
                  rating: hasRating ? rating : null,
                  reviewText: reviewText.text.trim(),
                )),
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      );
      if (result == null || !context.mounted) return;
      var cloudSynced = false;
      if (account?.isLoggedIn == true) {
        cloudSynced = await account!.setPersonalReview(
          work.rj,
          rating: result.rating,
          reviewText: result.reviewText,
        );
        await library.reloadSaved();
      } else {
        await library.setPersonalReview(
          work.rj,
          rating: result.rating,
          reviewText: result.reviewText,
        );
      }
      if (context.mounted && account?.isLoggedIn == true && !cloudSynced) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('评价已保存在本地，云端暂未同步')));
      }
    } catch (error) {
      _recordFailure(account, '保存个人评价', error);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存个人评价失败：$error')));
    } finally {
      reviewText.dispose();
    }
  }

  AsmrOnePlaylist? _selectedCloudPlaylist(AsmrOneAccountController account) {
    for (final playlist in account.cloudPlaylists) {
      if (playlist.id == account.selectedCloudPlaylistId) return playlist;
    }
    return null;
  }

  Widget _cloudPlaylistBody(
    BuildContext context, {
    required AsmrOneAccountController? account,
    required LibraryController library,
    required List<CardTagCategory> categories,
    required Set<CardTagCategory> visible,
    required Map<CardTagCategory, String> categoryColorKeys,
    required double minimumCardWidth,
    required bool colorCardsByAge,
    required List<Work> visibleWorks,
  }) {
    if (account == null) {
      return const Center(child: Text('云端收藏暂不可用'));
    }
    if (!account.isLoggedIn) {
      return const Center(child: Text('登录 ASMR.ONE 后可查看账号云端歌单。'));
    }
    if (account.isLoadingCloudPlaylists && account.cloudPlaylists.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (account.cloudPlaylistError != null && account.cloudPlaylists.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(account.cloudPlaylistError!, textAlign: TextAlign.center),
            TextButton(
              onPressed: account.loadCloudPlaylists,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (account.cloudPlaylists.isEmpty &&
        !account.isOfficialFavouritesSelected) {
      return const Center(child: Text('账号中还没有云端收藏或歌单。'));
    }
    final selectedPlaylist = _selectedCloudPlaylist(account);
    final canRemoveWorksFromSelectedPlaylist =
        account.isOfficialFavouritesSelected ||
        (selectedPlaylist != null &&
            account.canAddWorksToCloudPlaylist(selectedPlaylist));
    if (account.isLoadingCloudPlaylistWorks &&
        account.cloudPlaylistWorks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: account.refreshSelectedCloudPlaylist,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (account.cloudPlaylistError != null)
                SliverToBoxAdapter(
                  child: MaterialBanner(
                    content: Text(account.cloudPlaylistError!),
                    actions: [
                      TextButton(
                        onPressed: account.refreshSelectedCloudPlaylist,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              if (account.cloudPlaylistWorks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      account.isOfficialFavouritesSelected
                          ? '官方收藏夹还没有作品。'
                          : '这个云端歌单还没有作品。',
                    ),
                  ),
                )
              else if (visibleWorks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      account.isOfficialFavouritesSelected
                          ? '官方收藏夹没有符合关键词筛选的作品。'
                          : '这个云端歌单没有符合关键词筛选的作品。',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  sliver: WorkCardGridSliver(
                    columnCount: workCardColumnCount(
                      constraints.maxWidth,
                      minimumCardWidth.round(),
                    ),
                    itemCount: visibleWorks.length,
                    itemBuilder: (context, index) {
                      final work = visibleWorks[index];
                      final sourceWork = work.sourceWorks.firstWhere(
                        (source) => source.sourceKey == 'asmr-one',
                        orElse: () => _cardSource(work),
                      );
                      final isLocalFavorite = work.localFavoriteSources
                          .contains('local');
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          WorkCard(
                            work: sourceWork,
                            account: account,
                            orderedCategories: categories,
                            visibleCategories: visible,
                            categoryColorKeys: categoryColorKeys,
                            valueColorKeys:
                                settings?.settings.cardValueColors ?? const {},
                            colorCardsByAge: colorCardsByAge,
                            onTagTap: onTagTap,
                            onEditionTap: onTagTap,
                            onTap: () async {
                              final navigationKey = 'saved:${work.rj}';
                              if (!DetailNavigationGate.shared.tryEnter(
                                navigationKey,
                              )) {
                                return;
                              }
                              try {
                                final detailWork = await account
                                    .loadCloudWorkDetails(work);
                                if (!context.mounted) return;
                                await Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    settings: const RouteSettings(
                                      name: workDetailRouteName,
                                    ),
                                    builder: (_) => WorkDetailScreen(
                                      work: detailWork,
                                      repository: library.works,
                                      onChanged: library.load,
                                      playback: playback,
                                      initialSourceKey: 'asmr-one',
                                      onLoadSourceTracks: onLoadSourceTracks,
                                      onLoadSimilarWorks: earaRepository == null
                                          ? null
                                          : (work) async =>
                                                (await earaRepository!
                                                        .recommendationsForWork(
                                                          work,
                                                        ))
                                                    .items,
                                      mediaHeaders: mediaHeaders,
                                      account: account,
                                      favoriteSourceKey: 'asmr-one',
                                      developerLogs: developerLogs,
                                    ),
                                  ),
                                );
                              } catch (error) {
                                _recordFailure(account, '加载云端作品详情', error);
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('加载作品详情失败：$error')),
                                );
                              } finally {
                                DetailNavigationGate.shared.leave(
                                  navigationKey,
                                );
                              }
                            },
                          ),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: ValueKey(
                                    'cloud-playlist-remove-${work.rj}',
                                  ),
                                  tooltip: account.isOfficialFavouritesSelected
                                      ? '从官方收藏移除'
                                      : '从当前云歌单移除',
                                  onPressed:
                                      account.isLoadingCloudPlaylistWorks ||
                                          !canRemoveWorksFromSelectedPlaylist
                                      ? null
                                      : () async {
                                          try {
                                            if (account
                                                .isOfficialFavouritesSelected) {
                                              if (!await account
                                                  .setAsmrOneOfficialFavourite(
                                                    work.rj,
                                                    false,
                                                  )) {
                                                throw StateError('官方收藏同步失败');
                                              }
                                            } else {
                                              await account
                                                  .setCloudPlaylistMembership(
                                                    playlistId: account
                                                        .selectedCloudPlaylistId!,
                                                    rj: work.rj,
                                                    isMember: false,
                                                    currentMembership: true,
                                                  );
                                            }
                                          } catch (error) {
                                            _recordFailure(
                                              account,
                                              '移出云端收藏',
                                              error,
                                            );
                                            if (!context.mounted) return;
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                                  SnackBar(
                                                    content: Text(
                                                      '移出云端收藏失败：$error',
                                                    ),
                                                  ),
                                                );
                                          }
                                        },
                                  icon: const Icon(Icons.playlist_remove),
                                ),
                                IconButton(
                                  key: ValueKey(
                                    'cloud-local-favorite-${work.rj}',
                                  ),
                                  tooltip: isLocalFavorite
                                      ? '取消本地收藏'
                                      : '加入本地收藏',
                                  onPressed: () async {
                                    try {
                                      await library.works.setFavorite(
                                        work.rj,
                                        !isLocalFavorite,
                                        sourceKey: 'local',
                                      );
                                      await library.load();
                                    } catch (error) {
                                      _recordFailure(account, '本地收藏操作', error);
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text('本地收藏操作失败：$error'),
                                            ),
                                          );
                                    }
                                  },
                                  icon: Icon(
                                    isLocalFavorite
                                        ? Icons.bookmark
                                        : Icons.bookmark_border,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: mainShellBottomInset(
                    playback,
                    safeAreaBottom: MediaQuery.paddingOf(context).bottom,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _editCloudPlaylistMembership(
    BuildContext context,
    AsmrOneAccountController account,
    String rj,
  ) async {
    try {
      if (account.cloudPlaylists.isEmpty) {
        await account.loadCloudPlaylists();
      }
      if (account.cloudPlaylists.isEmpty) {
        throw StateError(account.cloudPlaylistError ?? '没有可用的云端歌单');
      }
      final initial = await account.cloudPlaylistMembershipsFor(rj);
      if (!context.mounted) return;
      final selected = await showDialog<Set<String>>(
        context: context,
        builder: (dialogContext) {
          final checked = Set<String>.from(initial);
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text('管理 $rj 的云端歌单'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final playlist in account.cloudPlaylists)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(playlist.displayName),
                        subtitle: playlist.name.startsWith('__SYS_')
                            ? const Text('ASMR.ONE 系统歌单')
                            : null,
                        value: checked.contains(playlist.id),
                        onChanged: account.canManageCloudPlaylistWorks(playlist)
                            ? (value) => setDialogState(() {
                                if (value == true) {
                                  checked.add(playlist.id);
                                } else {
                                  checked.remove(playlist.id);
                                }
                              })
                            : null,
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () =>
                      Navigator.pop(dialogContext, Set<String>.from(checked)),
                  child: const Text('保存'),
                ),
              ],
            ),
          );
        },
      );
      if (selected == null || !context.mounted) return;
      for (final playlist in account.cloudPlaylists) {
        final wasMember = initial.contains(playlist.id);
        final shouldBeMember = selected.contains(playlist.id);
        if (wasMember == shouldBeMember) continue;
        await account.setCloudPlaylistMembership(
          playlistId: playlist.id,
          rj: rj,
          isMember: shouldBeMember,
          currentMembership: wasMember,
          refreshSelected: false,
        );
      }
      await account.refreshSelectedCloudPlaylist();
      await controller?.load();
    } catch (error) {
      _recordFailure(account, '更新云端歌单关系', error);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('更新云端歌单失败：$error')));
    }
  }

  Future<void> _editCloudPlaylist(
    BuildContext context,
    AsmrOneAccountController account, {
    AsmrOnePlaylist? playlist,
  }) async {
    final result = await _cloudPlaylistDialog(context, playlist: playlist);
    if (result == null || !context.mounted) return;
    try {
      if (playlist == null) {
        await account.createCloudPlaylist(
          name: result.name,
          description: result.description,
          privacy: result.privacy,
        );
      } else {
        await account.editCloudPlaylist(
          playlistId: playlist.id,
          name: result.name,
          description: result.description,
          privacy: result.privacy,
        );
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(playlist == null ? '云端歌单已创建' : '云端歌单已更新')),
      );
    } catch (error) {
      _recordFailure(account, playlist == null ? '创建云端歌单' : '编辑云端歌单', error);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存云端歌单失败：$error')));
    }
  }

  Future<({String name, String description, int privacy})?>
  _cloudPlaylistDialog(
    BuildContext context, {
    AsmrOnePlaylist? playlist,
  }) async {
    final name = TextEditingController(text: playlist?.name ?? '');
    final description = TextEditingController(
      text: playlist?.description ?? '',
    );
    var privacy = playlist?.privacy ?? 0;
    try {
      return await showDialog<({String name, String description, int privacy})>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(playlist == null ? '新建云端歌单' : '编辑云端歌单'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('cloud-playlist-name'),
                    controller: name,
                    autofocus: true,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: '歌单名称'),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  TextField(
                    key: const ValueKey('cloud-playlist-description'),
                    controller: description,
                    maxLength: 300,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: '简介'),
                  ),
                  DropdownButtonFormField<int>(
                    key: ValueKey('cloud-playlist-privacy-$privacy'),
                    initialValue: privacy,
                    decoration: const InputDecoration(labelText: '可见范围'),
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('私密')),
                      DropdownMenuItem(value: 1, child: Text('受保护')),
                      DropdownMenuItem(value: 2, child: Text('公开')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => privacy = value);
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: name.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(dialogContext, (
                        name: name.text.trim(),
                        description: description.text.trim(),
                        privacy: privacy,
                      )),
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      );
    } finally {
      name.dispose();
      description.dispose();
    }
  }

  Future<void> _deleteCloudPlaylist(
    BuildContext context,
    AsmrOneAccountController account,
    AsmrOnePlaylist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除云端歌单？'),
        content: Text('“${playlist.displayName}”将从 ASMR.ONE 账户中删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await account.deleteCloudPlaylist(playlist.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('云端歌单已删除')));
    } catch (error) {
      _recordFailure(account, '删除云端歌单', error);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除云端歌单失败：$error')));
    }
  }

  Future<void> _syncOtherSourceFavorites(
    BuildContext context,
    AsmrOneAccountController account,
    String playlistId,
    LibraryController library,
  ) async {
    try {
      final result = await account.syncOtherSourceFavoritesToPlaylist(
        playlistId,
      );
      await library.load();
      if (!context.mounted) return;
      final details = <String>[
        '已加入 ${result.added} 部',
        if (result.alreadyPresent > 0) '已有 ${result.alreadyPresent} 部',
        if (result.notFound > 0) '有 ${result.notFound} 部未能按 RJ 号匹配',
      ];
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('云端同步完成：${details.join('，')}')));
    } catch (error) {
      _recordFailure(account, '同步其他来源收藏', error);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('同步其他来源收藏失败：$error')));
    }
  }

  Future<void> _createCollection(
    BuildContext context,
    LibraryController controller,
  ) async {
    final name = await _collectionNameDialog(context, title: '新建收藏分类');
    if (name == null || !context.mounted) return;
    await _runCollectionAction(
      context,
      () => controller.createSavedCollection(name),
    );
  }

  Future<String?> _collectionNameDialog(
    BuildContext context, {
    required String title,
    String initialValue = '',
  }) async {
    final text = TextEditingController(text: initialValue);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: text,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: '分类名称'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, text.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    text.dispose();
    return name;
  }

  Future<bool> _confirmDeleteCollection(
    BuildContext context,
    String name,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除收藏分类？'),
          content: Text('“$name”中的分类关系会一并删除，作品仍保留在总收藏中。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _runCollectionAction(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error) {
      if (!context.mounted) return;
      final message = error is ArgumentError
          ? '分类名称不能为空'
          : error.toString().contains('UNIQUE')
          ? '已存在同名分类'
          : '收藏分类操作失败';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
