import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/price_tag_color_scheme.dart';
import 'package:asmr_client/features/media/image_ocr_service.dart';
import 'package:asmr_client/features/settings/app_settings_controller.dart';
import 'package:asmr_client/features/settings/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  Future<void> revealSetting(
    WidgetTester tester,
    String key, {
    bool scrollDown = true,
  }) async {
    final setting = find.byKey(ValueKey(key));
    final list = find.byKey(const ValueKey('settings-list'));
    for (
      var attempt = 0;
      setting.evaluate().isEmpty && attempt < 20;
      attempt++
    ) {
      await tester.drag(list, Offset(0, scrollDown ? -250 : 250));
      await tester.pumpAndSettle();
    }
    expect(setting, findsOneWidget);
    await tester.ensureVisible(setting);
    await tester.pumpAndSettle();
  }

  testWidgets('skip duration controls default to 15 seconds without settings', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SettingsScreen(defaultDiscoverySource: 'eara')),
      ),
    );

    await revealSetting(tester, 'settings-forward-skip-15');
    await revealSetting(tester, 'settings-rewind-skip-15');
  });

  testWidgets(
    'settings editor opens the keyboard only after the input is tapped',
    (tester) async {
      final database = (await tester.runAsync(
        () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
      ))!;
      final controller = AppSettingsController(
        AppSettingsRepository(database: database),
      );
      await tester.runAsync(controller.load);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              defaultDiscoverySource: 'eara',
              controller: controller,
            ),
          ),
        ),
      );
      await revealSetting(tester, 'settings-playback-speed-1.0');
      await tester.tap(
        find.byKey(const ValueKey('settings-playback-speed-1.0')),
      );
      await tester.pumpAndSettle();

      expect(tester.testTextInput.isVisible, isFalse);
      final editor = find.byType(TextField).last;
      await tester.tap(editor);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
      await tester.runAsync(database.close);
    },
  );

  testWidgets(
    'translation settings omit Google Cloud and expose optional OCR',
    (tester) async {
      final ocr = _FakeImageOcrService();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(defaultDiscoverySource: 'eara', imageOcr: ocr),
          ),
        ),
      );
      await revealSetting(tester, 'settings-translation-provider-google');
      expect(find.text('Google 翻译网页接口（免密实验）'), findsOneWidget);
      expect(find.text('Google Cloud Translation'), findsNothing);

      await revealSetting(tester, 'settings-image-ocr');
      expect(find.text('日文图片 OCR 模型'), findsOneWidget);
      expect(find.textContaining('150 MiB'), findsOneWidget);
      expect(find.textContaining('手动下载'), findsOneWidget);
      expect(ocr.downloadRequests, 0);
      await tester.tap(find.byTooltip('下载 OCR 模型'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(ocr.downloadRequests, 1);
    },
  );

  testWidgets('available settings are editable and no longer marked missing', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(controller.load);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            defaultDiscoverySource: 'eara',
            controller: controller,
          ),
        ),
      ),
    );

    expect(find.text('启用字幕'), findsNothing);
    expect(find.byKey(const ValueKey('settings-show-subtitles')), findsNothing);
    expect(find.text('网页端未接入的功能'), findsNothing);
    expect(
      find.byKey(const ValueKey('settings-harmonized-tags')),
      findsNothing,
    );
    await revealSetting(tester, 'settings-weekly-popular');
    expect(find.text('登录后在首页显示 ASMR.ONE 热门作品；当前接口不是周榜'), findsOneWidget);
    for (final key in [
      'settings-personalized-recommendations',
      'settings-similar-works',
      'settings-smart-path',
      'settings-ignore-audio-focus',
    ]) {
      await revealSetting(tester, key);
    }
    final ignoreAudioFocus = find.byKey(
      const ValueKey('settings-ignore-audio-focus'),
    );
    expect(tester.widget<SwitchListTile>(ignoreAudioFocus).value, isFalse);
    await tester.tap(ignoreAudioFocus);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.ignoreAudioFocus, isTrue);
    expect(
      (await tester.runAsync(controller.repository.load))!.ignoreAudioFocus,
      isTrue,
    );
    expect(
      find.byKey(const ValueKey('settings-burn-in-protection')),
      findsNothing,
    );

    final globalFilter = find.byKey(const ValueKey('settings-global-filter'));
    await revealSetting(tester, 'settings-global-filter', scrollDown: false);
    expect(globalFilter, findsOneWidget);
    await tester.tap(globalFilter);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('settings-global-filter-editor')),
      r'$-t:Sleep$',
    );
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.globalFilterText, r'$-t:Sleep$');
    expect(
      (await tester.runAsync(controller.repository.load))!.globalFilterText,
      r'$-t:Sleep$',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('card metadata options live in settings and persist', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(controller.load);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            defaultDiscoverySource: 'eara',
            controller: controller,
          ),
        ),
      ),
    );
    await revealSetting(tester, 'settings-dynamic-color');
    final dynamicColor = find.byKey(const ValueKey('settings-dynamic-color'));
    expect(dynamicColor, findsOneWidget);
    final cardMetadata = find.byKey(const ValueKey('settings-card-metadata'));
    await revealSetting(tester, 'settings-card-metadata', scrollDown: false);
    await tester.tap(cardMetadata);
    await tester.pumpAndSettle();
    expect(find.text('卡片信息显示与排序'), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey('settings-card-min-width')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-color-cards-by-age')),
      findsOneWidget,
    );

    final tagsSwitch = find.byKey(const ValueKey('card-tag-switch-TAGS'));
    expect(tester.widget<Switch>(tagsSwitch).value, isTrue);
    await tester.tap(tagsSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(tagsSwitch).value, isFalse);
    final ageColorSwitch = find.descendant(
      of: find.byKey(const ValueKey('settings-color-cards-by-age')),
      matching: find.byType(Switch),
    );
    await tester.tap(ageColorSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(ageColorSwitch).value, isTrue);
    final widthSlider = find.byKey(const ValueKey('settings-card-min-width'));
    await tester.ensureVisible(widthSlider);
    await tester.pumpAndSettle();
    final widthSliderRect = tester.getRect(widthSlider);
    await tester.dragFrom(
      Offset(
        widthSliderRect.left + widthSliderRect.width * 0.47,
        widthSliderRect.center.dy,
      ),
      Offset(widthSliderRect.width * 0.2, 0),
    );
    await tester.pumpAndSettle();
    final selectedCardWidth = tester.widget<Slider>(widthSlider).value.round();
    expect(selectedCardWidth, greaterThan(170));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('card-tag-color-AGE')),
      100,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('card-tag-color-AGE')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('警示色').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-card-metadata-save')));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(
      controller.settings.visibleCardTags,
      isNot(contains(CardTagCategory.tags)),
    );
    expect(controller.settings.cardTagColors[CardTagCategory.age], 'error');
    expect(controller.settings.colorCardsByAge, isTrue);
    expect(controller.settings.cardMinWidth, selectedCardWidth);
    final restored = await tester.runAsync(controller.repository.load);
    expect(restored!.visibleCardTags, isNot(contains(CardTagCategory.tags)));
    expect(restored.cardTagColors[CardTagCategory.age], 'error');
    expect(restored.colorCardsByAge, isTrue);
    expect(restored.cardMinWidth, selectedCardWidth);

    controller.dispose();
    await tester.runAsync(database.close);
  });

  testWidgets('price tag color scheme can be changed and persists', (
    tester,
  ) async {
    final database = (await tester.runAsync(
      () => AppDatabase.openInMemory(factory: databaseFactoryFfi),
    ))!;
    final controller = AppSettingsController(
      AppSettingsRepository(database: database),
    );
    await tester.runAsync(controller.load);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(
            defaultDiscoverySource: 'eara',
            controller: controller,
          ),
        ),
      ),
    );

    final anchorsCard = find.byKey(
      const ValueKey('settings-price-tag-scheme-five-anchors'),
    );
    await tester.ensureVisible(anchorsCard);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-price-tag-scheme-low-noise')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-price-tag-scheme-market-bands')),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-price-tag-scheme-market-bands')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(
          const ValueKey('settings-price-tag-scheme-market-bands'),
        ),
        matching: find.byType(RadioListTile<PriceTagColorScheme>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(
      controller.settings.priceTagColorScheme,
      PriceTagColorScheme.marketBands,
    );
    expect(
      (await tester.runAsync(controller.repository.load))!.priceTagColorScheme,
      PriceTagColorScheme.marketBands,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.runAsync(database.close);
  });
}

class _FakeImageOcrService extends ImageOcrService {
  var downloadRequests = 0;
  var statusRequests = 0;

  @override
  Future<ImageOcrStatus> status() async {
    statusRequests++;
    return const ImageOcrStatus(supported: true, available: false);
  }

  @override
  Future<void> download() async {
    downloadRequests++;
  }
}
