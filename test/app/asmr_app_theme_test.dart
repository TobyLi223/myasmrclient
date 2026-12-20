import 'package:asmr_client/app/asmr_app.dart';
import 'package:dynamic_color_testing/dynamic_color_testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    DynamicColorTestingUtils.setMockDynamicColors();
  });

  testWidgets('uses Android Monet light and dark color schemes', (
    tester,
  ) async {
    DynamicColorTestingUtils.setMockDynamicColors(
      corePalette: SampleCorePalettes.green,
    );

    await tester.pumpWidget(const AsmrApp());
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final expectedLight = SampleColorSchemes.green(Brightness.light);
    expect(app.theme!.colorScheme.primary, expectedLight.primary);
    expect(app.theme!.colorScheme.secondary, expectedLight.secondary);
    expect(app.theme!.colorScheme.surface, expectedLight.surface);
    expect(app.theme!.colorScheme.brightness, Brightness.light);
    final expectedDark = SampleColorSchemes.green(Brightness.dark);
    expect(app.darkTheme!.colorScheme.primary, expectedDark.primary);
    expect(app.darkTheme!.colorScheme.secondary, expectedDark.secondary);
    expect(app.darkTheme!.colorScheme.surface, expectedDark.surface);
    expect(app.darkTheme!.colorScheme.brightness, Brightness.dark);
    expect(app.locale, const Locale('zh', 'CN'));
  });

  testWidgets('falls back to the existing seed color when Monet is absent', (
    tester,
  ) async {
    await tester.pumpWidget(const AsmrApp());
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final fallbackLight = ColorScheme.fromSeed(
      seedColor: const Color(0xFF526B62),
      surface: const Color(0xFFF7F7F2),
    );
    final fallbackDark = ColorScheme.fromSeed(
      seedColor: const Color(0xFF526B62),
      brightness: Brightness.dark,
    );

    expect(app.title, '静听时光');
    expect(app.theme!.colorScheme.primary, fallbackLight.primary);
    expect(app.theme!.colorScheme.surface, const Color(0xFFF7F7F2));
    expect(app.darkTheme!.colorScheme.primary, fallbackDark.primary);
    expect(app.darkTheme!.colorScheme.brightness, Brightness.dark);
  });

  test('maps stored theme modes to Material modes', () {
    expect(themeModeFor('light'), ThemeMode.light);
    expect(themeModeFor('dark'), ThemeMode.dark);
    expect(themeModeFor('system'), ThemeMode.system);
    expect(themeModeFor(null), ThemeMode.system);
  });
}
