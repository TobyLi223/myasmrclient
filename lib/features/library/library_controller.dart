import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/developer_log.dart';
import '../../data/local/work_repository.dart';
import '../../domain/saved_collection.dart';
import '../../domain/saved_work_options.dart';
import '../../domain/work.dart';

class LibraryController extends ChangeNotifier {
  LibraryController({required this.works, this.developerLogs});
  final WorkRepository works;
  final DeveloperLogService? developerLogs;
  List<Work> library = const [];
  Map<String, Work> _libraryByRj = const {};
  List<Work> saved = const [];
  List<Work> reviewed = const [];
  List<SavedCollection> savedCollections = const [];
  Map<String, Set<int>> savedCollectionIds = const {};
  Map<String, int> savedSourceCounts = const {};
  int totalSavedCount = 0;
  int? selectedSavedCollectionId;
  String? selectedSavedSourceKey;
  SavedSortOption savedSort = SavedSortOption.updatedAt;
  SavedSortDirection savedSortDirection = SavedSortDirection.descending;
  ListeningState? savedListeningState;
  bool showPersonalReviews = false;
  bool isLoading = false;
  String? error;

  Work? libraryWorkByRj(String rj) => _libraryByRj[rj];

  Future<void> load() async {
    final stopwatch = Stopwatch()..start();
    unawaited(developerLogs?.record('本地资料库加载开始').catchError((_) {}));
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      library = await works.listLibrary();
      _libraryByRj = {for (final work in library) work.rj: work};
      await _loadSaved();
    } catch (e, stackTrace) {
      error = '无法加载本地作品，请稍后重试';
      unawaited(
        developerLogs
            ?.record(
              '本地资料库加载失败 errorType=${e.runtimeType}',
              level: DeveloperLogLevel.warning,
              error: e,
              stackTrace: stackTrace,
            )
            .catchError((_) {}),
      );
    } finally {
      isLoading = false;
      unawaited(
        developerLogs
            ?.record(
              '本地资料库加载完成 works=${library.length} '
              'saved=$totalSavedCount elapsedMs=${stopwatch.elapsedMilliseconds}',
            )
            .catchError((_) {}),
      );
      notifyListeners();
    }
  }

  Future<void> setFavorite(String rj, bool favorite) async {
    unawaited(
      developerLogs
          ?.record('本地收藏更新 isFavorite=$favorite rj=$rj')
          .catchError((_) {}),
    );
    await works.setFavorite(rj, favorite);
    await load();
  }

  Future<void> setSavedSort(SavedSortOption sort) async {
    if (savedSort == sort) return;
    savedSort = sort;
    await reloadSaved();
  }

  Future<void> setSavedSortDirection(SavedSortDirection direction) async {
    if (savedSortDirection == direction) return;
    savedSortDirection = direction;
    await reloadSaved();
  }

  Future<void> setSavedListeningState(ListeningState? state) async {
    if (savedListeningState == state) return;
    savedListeningState = state;
    await reloadSaved();
  }

  Future<void> setListeningState(String rj, ListeningState state) async {
    await works.setListeningState(rj, state);
    await reloadSaved();
  }

  Future<void> setPersonalReview(
    String rj, {
    required double? rating,
    required String? reviewText,
  }) async {
    await works.setPersonalReview(rj, rating: rating, reviewText: reviewText);
    await reloadSaved();
  }

  Future<void> setShowPersonalReviews(bool value) async {
    if (showPersonalReviews == value) return;
    showPersonalReviews = value;
    notifyListeners();
  }

  Future<void> selectSavedCollection(int? collectionId) async {
    if (selectedSavedCollectionId == collectionId) return;
    selectedSavedCollectionId = collectionId;
    await reloadSaved();
  }

  Future<void> selectSavedSource(String? sourceKey) async {
    if (selectedSavedSourceKey == sourceKey) return;
    selectedSavedSourceKey = sourceKey;
    await reloadSaved();
  }

  Future<void> createSavedCollection(String name) async {
    selectedSavedCollectionId = await works.createSavedCollection(name);
    await reloadSaved();
  }

  Future<void> renameSavedCollection(int id, String name) async {
    await works.renameSavedCollection(id, name);
    await reloadSaved();
  }

  Future<void> deleteSavedCollection(int id) async {
    await works.deleteSavedCollection(id);
    if (selectedSavedCollectionId == id) selectedSavedCollectionId = null;
    await reloadSaved();
  }

  Future<void> setSavedCollectionMembership(
    int collectionId,
    String rj,
    bool isMember,
  ) async {
    await works.setSavedCollectionMembership(collectionId, rj, isMember);
    await reloadSaved();
  }

  Future<void> reloadSaved() async {
    final stopwatch = Stopwatch()..start();
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      await _loadSaved();
    } catch (e, stackTrace) {
      error = '无法加载本地收藏，请稍后重试';
      unawaited(
        developerLogs
            ?.record(
              '本地收藏刷新失败 errorType=${e.runtimeType}',
              level: DeveloperLogLevel.warning,
              error: e,
              stackTrace: stackTrace,
            )
            .catchError((_) {}),
      );
    } finally {
      isLoading = false;
      unawaited(
        developerLogs
            ?.record(
              '本地收藏刷新完成 saved=$totalSavedCount '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
            )
            .catchError((_) {}),
      );
      notifyListeners();
    }
  }

  Future<void> _loadSaved() async {
    totalSavedCount = await works.countSavedWorks();
    savedSourceCounts = await works.countFavoritesBySource();
    savedCollections = await works.listSavedCollections();
    if (selectedSavedCollectionId != null &&
        !savedCollections.any(
          (collection) => collection.id == selectedSavedCollectionId,
        )) {
      selectedSavedCollectionId = null;
    }
    saved = await works.listSaved(
      sort: savedSort,
      direction: savedSortDirection,
      listeningState: savedListeningState,
      collectionId: selectedSavedCollectionId,
      sourceKey: selectedSavedSourceKey,
    );
    reviewed = await works.listPersonalReviews();
    savedCollectionIds = await works.listSavedCollectionIds(
      saved.map((work) => work.rj),
    );
  }
}
