import 'dart:ui' show Locale;

import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/domain/translation_coordinator.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TranslationService', () {
    test('reads the current settings for every request', () async {
      const initialSettings = AppSettings(
        translationProvider: 'google',
        translationTargetLanguage: 'zh-CN',
      );
      var settings = initialSettings;
      final observedSettings = <AppSettings>[];
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '译:$text',
      );
      final service = TranslationService(
        settingsReader: () => settings,
        credentials: TranslationCredentialStore(),
        localeReader: () => const Locale('zh', 'CN'),
        providerFactory: (current) async {
          observedSettings.add(current);
          return provider;
        },
      );

      expect(await service.translate('最初の題名', sourceLanguage: 'ja'), '译:最初の題名');

      settings = const AppSettings(
        translationProvider: 'openai-compatible',
        translationTargetLanguage: 'en',
      );
      expect(await service.translate('次の題名', sourceLanguage: 'ja'), '译:次の題名');

      expect(observedSettings, [initialSettings, settings]);
      expect(provider.requests, [
        const _TranslationCall(
          text: '最初の題名',
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        const _TranslationCall(
          text: '次の題名',
          sourceLanguage: 'ja',
          targetLanguage: 'en',
        ),
      ]);
    });

    test('delegates filename translation while preserving its number and extension', () async {
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '译:$text',
      );
      final service = _service(provider);

      expect(
        await service.translateFileName('01 - 夜の静けさ.mp3', sourceLanguage: 'ja'),
        '01 - 译:夜の静けさ.mp3',
      );
      expect(provider.requests.single.text, '夜の静けさ');
      expect(provider.requests.single.sourceLanguage, 'ja');
      expect(provider.requests.single.targetLanguage, 'zh-CN');
    });

    test(
      'delegates long text translation and preserves paragraph separators',
      () async {
        final provider = _FakeTranslationProvider(
          translateText: (text) async => '译:$text',
        );
        final service = TranslationService(
          settingsReader: () =>
              const AppSettings(translationTargetLanguage: 'zh-TW'),
          credentials: TranslationCredentialStore(),
          coordinator: TranslationCoordinator(maxChunkCharacters: 100),
          localeReader: () => const Locale('zh', 'CN'),
          providerFactory: (_) async => provider,
        );

        expect(
          await service.translateLongText('第一段\n\n第二段', sourceLanguage: 'ja'),
          '译:第一段\n\n译:第二段',
        );
        expect(provider.requests, [
          const _TranslationCall(
            text: '第一段',
            sourceLanguage: 'ja',
            targetLanguage: 'zh-TW',
          ),
          const _TranslationCall(
            text: '第二段',
            sourceLanguage: 'ja',
            targetLanguage: 'zh-TW',
          ),
        ]);
      },
    );

    test('passes provider exceptions through unchanged', () async {
      const failure = TranslationProviderException('测试失败');
      final service = _service(
        _FakeTranslationProvider(translateText: (_) async => throw failure),
      );

      await expectLater(service.translate('原文'), throwsA(same(failure)));
    });

    test(
      'records translation request outcome without storing source text',
      () async {
        final logs = DeveloperLogService();
        final service = TranslationService(
          settingsReader: () => const AppSettings(
            translationProvider: 'google',
            translationTargetLanguage: 'zh-CN',
          ),
          credentials: TranslationCredentialStore(),
          localeReader: () => const Locale('zh', 'CN'),
          developerLogs: logs,
          providerFactory: (_) async => _FakeTranslationProvider(
            translateText: (text) async => '译:$text',
          ),
        );

        await service.translate('日本語の題名');

        expect(logs.entries, hasLength(2));
        expect(logs.entries.first.message, contains('翻译完成'));
        expect(logs.entries.last.message, contains('翻译请求'));
        expect(
          logs.entries.every(
            (entry) => entry.message.contains('targetLanguage=zh-CN'),
          ),
          isTrue,
        );
        expect(
          logs.entries.every((entry) => !entry.message.contains('日本語の題名')),
          isTrue,
        );
      },
    );
  });

  test(
    'uses Traditional Chinese and English system locales as targets',
    () async {
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '译:$text',
      );
      var locale = const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
      );
      final service = TranslationService(
        settingsReader: () =>
            const AppSettings(translationTargetLanguage: 'zh-CN'),
        credentials: TranslationCredentialStore(),
        localeReader: () => locale,
        providerFactory: (_) async => provider,
      );

      await service.translate('繁體標題', sourceLanguage: 'ja');
      locale = const Locale('zh', 'TW');
      await service.translate('繁體標題2', sourceLanguage: 'ja');
      locale = const Locale('en', 'US');
      await service.translate('English title', sourceLanguage: 'ja');

      expect(provider.requests.map((request) => request.targetLanguage), [
        'zh-TW',
        'zh-TW',
        'en',
      ]);
    },
  );

  test('keeps the configured target for Japanese system locales', () async {
    final provider = _FakeTranslationProvider(
      translateText: (text) async => '译:$text',
    );
    final service = TranslationService(
      settingsReader: () =>
          const AppSettings(translationTargetLanguage: 'zh-TW'),
      credentials: TranslationCredentialStore(),
      localeReader: () => const Locale('ja', 'JP'),
      providerFactory: (_) async => provider,
    );

    await service.translate('日本語の題名', sourceLanguage: 'ja');

    expect(provider.requests.single.targetLanguage, 'zh-TW');
  });
}

TranslationService _service(TranslationProvider provider) => TranslationService(
  settingsReader: () => const AppSettings(
    translationProvider: 'google',
    translationTargetLanguage: 'zh-CN',
  ),
  credentials: TranslationCredentialStore(),
  localeReader: () => const Locale('zh', 'CN'),
  providerFactory: (_) async => provider,
);

class _FakeTranslationProvider implements TranslationProvider {
  _FakeTranslationProvider({required this.translateText});

  final Future<String> Function(String text) translateText;
  final List<_TranslationCall> requests = [];

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) {
    requests.add(
      _TranslationCall(
        text: text,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
      ),
    );
    return translateText(text);
  }
}

class _TranslationCall {
  const _TranslationCall({
    required this.text,
    required this.sourceLanguage,
    required this.targetLanguage,
  });

  final String text;
  final String? sourceLanguage;
  final String targetLanguage;

  @override
  bool operator ==(Object other) =>
      other is _TranslationCall &&
      other.text == text &&
      other.sourceLanguage == sourceLanguage &&
      other.targetLanguage == targetLanguage;

  @override
  int get hashCode => Object.hash(text, sourceLanguage, targetLanguage);
}
