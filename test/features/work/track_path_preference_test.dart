import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/app_settings_scope.dart';
import 'package:asmr_client/features/work/work_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase database;
  late AppSettingsController settings;
  late WorkRepository repository;

  const source = SourceWork(
    sourceKey: 'eara',
    sourceId: '1',
    rj: 'RJ001234',
    title: 'Test work',
    tracks: [
      TrackNode(
        trackKey: 'voice',
        parentKey: null,
        title: 'Voice',
        type: 'folder',
        sortOrder: 0,
      ),
      TrackNode(
        trackKey: 'voice-inner',
        parentKey: 'voice',
        title: 'Part 1',
        type: 'folder',
        sortOrder: 0,
      ),
      TrackNode(
        trackKey: 'voice-mp3',
        parentKey: 'voice-inner',
        title: 'voice.mp3',
        type: 'audio',
        streamUrl: 'https://media.test/voice.mp3',
        sortOrder: 0,
      ),
      TrackNode(
        trackKey: 'effects',
        parentKey: null,
        title: 'Sound Effects',
        type: 'folder',
        sortOrder: 1,
      ),
      TrackNode(
        trackKey: 'effects-inner',
        parentKey: 'effects',
        title: 'Extras',
        type: 'folder',
        sortOrder: 0,
      ),
      TrackNode(
        trackKey: 'effects-mp3',
        parentKey: 'effects-inner',
        title: 'se.wav',
        type: 'audio',
        streamUrl: 'https://media.test/se.wav',
        sortOrder: 0,
      ),
    ],
  );

  const work = Work(
    rj: 'RJ001234',
    title: 'Test work',
    sourceWorks: [source],
    isFavorite: false,
  );

  setUp(() async {
    database = await AppDatabase.openInMemory(factory: databaseFactoryFfi);
    repository = WorkRepository(database: database);
    settings = AppSettingsController(AppSettingsRepository(database: database));
  });

  tearDown(() async {
    settings.dispose();
    await database.close();
  });

  Future<void> pumpDetail(
    WidgetTester tester,
    AppSettings value, {
    PageStorageBucket? bucket,
  }) async {
    settings.settings = value;
    await tester.pumpWidget(
      MaterialApp(
        home: PageStorage(
          bucket: bucket ?? PageStorageBucket(),
          child: AppSettingsScope(
            controller: settings,
            child: WorkDetailScreen(
              work: work,
              repository: repository,
              onChanged: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('expands the nested path matching the preferred audio type', (
    tester,
  ) async {
    await pumpDetail(tester, const AppSettings(preferredAudioType: 'mp3'));

    expect(find.text('voice.mp3'), findsOneWidget);
    expect(find.text('Part 1'), findsOneWidget);
    expect(find.text('se.wav'), findsNothing);
  });

  testWidgets('effects preference takes priority over audio type', (
    tester,
  ) async {
    await pumpDetail(
      tester,
      const AppSettings(preferredAudioType: 'mp3', preferEffectsFolder: true),
    );

    expect(find.text('se.wav'), findsOneWidget);
    expect(find.text('voice.mp3'), findsNothing);
  });

  testWidgets('all audio with effects preference off stays collapsed', (
    tester,
  ) async {
    await pumpDetail(tester, const AppSettings());

    expect(find.text('voice.mp3'), findsNothing);
    expect(find.text('se.wav'), findsNothing);
  });

  testWidgets('stays collapsed when the preferred audio type is unavailable', (
    tester,
  ) async {
    await pumpDetail(tester, const AppSettings(preferredAudioType: 'flac'));

    expect(find.text('voice.mp3'), findsNothing);
    expect(find.text('se.wav'), findsNothing);
  });

  testWidgets('reopen expands the preferred path over saved collapsed state', (
    tester,
  ) async {
    final bucket = PageStorageBucket();
    const preference = AppSettings(preferredAudioType: 'mp3');
    await pumpDetail(tester, preference, bucket: bucket);
    expect(find.text('voice.mp3'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Sound Effects'), 120);
    await tester.ensureVisible(find.text('Sound Effects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sound Effects'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Extras'), 120);
    await tester.ensureVisible(find.text('Extras'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extras'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Voice'), 120);
    await tester.ensureVisible(find.text('Voice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voice'));
    await tester.pumpAndSettle();
    expect(find.text('voice.mp3'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpDetail(tester, preference, bucket: bucket);

    expect(find.text('voice.mp3'), findsOneWidget);
    expect(find.text('se.wav'), findsOneWidget);
  });
}
