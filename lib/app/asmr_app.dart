import 'package:material_ui/material_ui.dart';
import 'package:dynamic_color/dynamic_color.dart';

import 'main_shell.dart';
import '../features/settings/app_settings_scope.dart';
import '../features/settings/translation_service_scope.dart';

ThemeMode themeModeFor(String? value) => switch (value) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};

class AsmrApp extends StatelessWidget {
  const AsmrApp({super.key, this.dependencies});
  final AsmrAppDependencies? dependencies;

  @override
  Widget build(BuildContext context) {
    final settings = dependencies?.settingsController;
    final shell = dependencies == null
        ? const MainShell()
        : MainShell(
            workRepository: dependencies!.workRepository,
            earaRepository: dependencies!.earaRepository,
            asmrOneRepository: dependencies!.asmrOneRepository,
            japaneseAsmr: dependencies!.japaneseAsmr,
            accountController: dependencies!.accountController,
            sessionStore: dependencies!.sessionStore,
            settingsController: dependencies!.settingsController,
            translationCredentials: dependencies!.translationCredentials,
            translationService: dependencies!.translationService,
            audioPlaybackService: dependencies!.audioPlaybackService,
            storageManagement: dependencies!.storageManagement,
            developerLogs: dependencies!.developerLogs,
          );
    final shellHome = settings == null
        ? shell
        : AppSettingsScope(controller: settings, child: shell);
    final home = dependencies?.translationService == null
        ? shellHome
        : TranslationServiceScope(
            service: dependencies!.translationService!,
            child: shellHome,
          );
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) => AnimatedBuilder(
        animation: settings ?? _NoListenable.instance,
        builder: (context, _) {
          final useDynamicColor = settings?.settings.useDynamicColor ?? true;
          final fallbackLight = ColorScheme.fromSeed(
            seedColor: const Color(0xFF526B62),
            surface: const Color(0xFFF7F7F2),
          );
          final fallbackDark = ColorScheme.fromSeed(
            seedColor: const Color(0xFF526B62),
            brightness: Brightness.dark,
          );
          return MaterialApp(
            title: '静听时光',
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              colorScheme:
                  (useDynamicColor ? lightDynamic : null) ?? fallbackLight,
              useMaterial3: true,
            ),
            darkTheme: ThemeData(
              colorScheme:
                  (useDynamicColor ? darkDynamic : null) ?? fallbackDark,
              useMaterial3: true,
            ),
            themeMode: themeModeFor(settings?.settings.themeMode),
            home: home,
          );
        },
      ),
    );
  }
}

class _NoListenable extends ChangeNotifier {
  static final instance = _NoListenable();
}
