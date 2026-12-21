import 'package:asmr_client/data/local/account_session_store.dart';
import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/account/asmr_one_account_controller.dart';
import 'package:asmr_client/features/library/library_controller.dart';
import 'package:asmr_client/features/saved/saved_screen.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MemoryTokenStore implements AccountTokenStore {
  @override
  Future<void> clear() async {}
  @override
  Future<String?> readToken() async => null;
  @override
  Future<void> saveToken(String token) async {}
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets(
    'global keyword filter hides local favorites and counts matches',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final works = WorkRepository(database: database);
      final library = LibraryController(works: works);
      library.saved = const [
        Work(
          rj: 'RJ100001',
          title: 'Allowed rain',
          isFavorite: true,
          sourceWorks: [
            SourceWork(
              sourceKey: 'eara',
              sourceId: '1',
              rj: 'RJ100001',
              title: 'Allowed rain',
            ),
          ],
        ),
        Work(
          rj: 'RJ100002',
          title: 'Hidden wind',
          isFavorite: true,
          sourceWorks: [
            SourceWork(
              sourceKey: 'eara',
              sourceId: '2',
              rj: 'RJ100002',
              title: 'Hidden wind',
            ),
          ],
        ),
      ];
      final settings = AppSettingsController(
        AppSettingsRepository(database: database),
      )..settings = const AppSettings(globalFilterText: 'allowed');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SavedScreen(controller: library, settings: settings),
          ),
        ),
      );

      expect(find.text('Allowed rain'), findsOneWidget);
      expect(find.text('Hidden wind'), findsNothing);
      expect(find.text('1 部'), findsOneWidget);

      settings.settings = const AppSettings(globalFilterText: 'missing');
      settings.notifyListeners();
      await tester.pump();
      expect(find.text('0 部'), findsOneWidget);
      expect(find.text('没有符合关键词筛选的作品。'), findsOneWidget);
      library.dispose();
      settings.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets('global keyword filter applies to cloud playlist works', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final library = LibraryController(works: works);
    final account =
        AsmrOneAccountController(
            repository: AsmrOneRepository(
              baseUri: Uri.parse('https://api.test'),
              client: MockClient(
                (_) async => throw StateError('unexpected request'),
              ),
            ),
            sessionStore: _MemoryTokenStore(),
            works: works,
            database: database,
          )
          ..token = 'token'
          ..showCloudPlaylists = true
          ..cloudPlaylists = const [
            AsmrOnePlaylist(id: 'p1', name: 'Favorites'),
          ]
          ..selectedCloudPlaylistId = 'p1'
          ..cloudPlaylistWorks = const [
            Work(
              rj: 'RJ200001',
              title: 'Allowed cloud',
              isFavorite: false,
              sourceWorks: [
                SourceWork(
                  sourceKey: 'asmr-one',
                  sourceId: '200001',
                  rj: 'RJ200001',
                  title: 'Allowed cloud',
                ),
              ],
            ),
            Work(
              rj: 'RJ200002',
              title: 'Hidden cloud',
              isFavorite: false,
              sourceWorks: [
                SourceWork(
                  sourceKey: 'asmr-one',
                  sourceId: '200002',
                  rj: 'RJ200002',
                  title: 'Hidden cloud',
                ),
              ],
            ),
          ];
    final settings = AppSettingsController(
      AppSettingsRepository(database: database),
    )..settings = const AppSettings(globalFilterText: 'allowed');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedScreen(
            controller: library,
            account: account,
            settings: settings,
          ),
        ),
      ),
    );

    expect(find.text('Allowed cloud'), findsOneWidget);
    expect(find.text('Hidden cloud'), findsNothing);
    expect(find.text('1 部'), findsOneWidget);
    settings.settings = const AppSettings(globalFilterText: 'missing');
    settings.notifyListeners();
    await tester.pump();
    expect(find.text('0 部'), findsOneWidget);
    expect(find.text('这个云端歌单没有符合关键词筛选的作品。'), findsOneWidget);
    account.dispose();
    library.dispose();
    settings.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('saved screen keeps reviews in a compact side button', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final library = LibraryController(works: works);
    final account = AsmrOneAccountController(
      repository: AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((_) async => throw StateError('unexpected request')),
      ),
      sessionStore: _MemoryTokenStore(),
      works: works,
      database: database,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedScreen(controller: library, account: account),
        ),
      ),
    );

    expect(find.text('本地收藏'), findsNWidgets(2));
    expect(find.text('云端收藏'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('saved-reviews-shortcut')),
      findsOneWidget,
    );
    expect(find.text('账号歌单'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('saved-reviews-shortcut')));
    await tester.pump();
    expect(find.text('我的评价'), findsOneWidget);

    account.dispose();
    library.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('cloud favorites picker combines official folder and playlists', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final works = WorkRepository(database: database);
    final library = LibraryController(works: works);
    final account =
        AsmrOneAccountController(
            repository: AsmrOneRepository(
              baseUri: Uri.parse('https://api.test'),
              client: MockClient(
                (_) async => throw StateError('unexpected request'),
              ),
            ),
            sessionStore: _MemoryTokenStore(),
            works: works,
            database: database,
          )
          ..token = 'session-token'
          ..showCloudPlaylists = true
          ..cloudPlaylists = const [
            AsmrOnePlaylist(
              id: 'liked',
              name: '__SYS_PLAYLIST_LIKED',
              worksCount: 3,
            ),
            AsmrOnePlaylist(id: 'night', name: 'Night sounds', worksCount: 8),
          ]
          ..selectedCloudPlaylistId =
              AsmrOneAccountController.officialFavouritesFolderId;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SavedScreen(controller: library, account: account),
        ),
      ),
    );

    expect(find.text('云端收藏'), findsNWidgets(2));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('我的收藏（0）'), findsNWidgets(2));
    expect(find.text('我喜欢的（3）'), findsOneWidget);
    expect(find.text('Night sounds（8）'), findsOneWidget);

    account.dispose();
    library.dispose();
    await tester.runAsync(database.close);
  });
}
