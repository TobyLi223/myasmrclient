import 'dart:ui' as ui;

import '../app/developer_log.dart';
import '../domain/translation_coordinator.dart';
import '../domain/translation_provider.dart';
import 'local/app_settings_repository.dart';
import 'local/translation_credential_store.dart';

typedef TranslationProviderFactory = Future<TranslationProvider> Function(
  AppSettings settings,
);
typedef TranslationLocaleReader = ui.Locale Function();

/// Resolves the configured provider and shares translation results across
/// screens for the lifetime of the app.
class TranslationService {
  TranslationService({
    required this.settingsReader,
    required this.credentials,
    TranslationCoordinator? coordinator,
    this._providerFactory,
    TranslationLocaleReader? localeReader,
    this.developerLogs,
  }) : coordinator = coordinator ?? TranslationCoordinator(),
       _localeReader = localeReader ?? _systemLocale;

  final AppSettings Function() settingsReader;
  final TranslationCredentialStore credentials;
  final TranslationCoordinator coordinator;
  final TranslationProviderFactory? _providerFactory;
  final TranslationLocaleReader _localeReader;
  final DeveloperLogService? developerLogs;

  Future<String> translate(String text, {String? sourceLanguage}) async {
    if (text.isEmpty) return text;
    final currentSettings = settingsReader();
    final targetLanguage = _targetLanguage(currentSettings);
    return _runLogged(
      operation: '翻译请求',
      providerName: _providerName(currentSettings),
      targetLanguage: targetLanguage,
      inputLength: text.length,
      action: () async {
        final provider = await _providerFor(currentSettings);
        return coordinator.translate(
          text,
          provider: provider,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
        );
      },
    );
  }

  Future<String> translateFileName(
    String fileName, {
    String? sourceLanguage,
  }) async {
    final currentSettings = settingsReader();
    final targetLanguage = _targetLanguage(currentSettings);
    return _runLogged(
      operation: '文件名翻译请求',
      providerName: _providerName(currentSettings),
      targetLanguage: targetLanguage,
      inputLength: fileName.length,
      action: () async {
        final provider = await _providerFor(currentSettings);
        return coordinator.translateFileName(
          fileName,
          provider: provider,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
        );
      },
    );
  }

  Future<String> translateLongText(
    String text, {
    String? sourceLanguage,
  }) async {
    final currentSettings = settingsReader();
    final targetLanguage = _targetLanguage(currentSettings);
    return _runLogged(
      operation: '长文本翻译请求',
      providerName: _providerName(currentSettings),
      targetLanguage: targetLanguage,
      inputLength: text.length,
      action: () async {
        final provider = await _providerFor(currentSettings);
        return coordinator.translateLongText(
          text,
          provider: provider,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
        );
      },
    );
  }

  Future<String> _runLogged({
    required String operation,
    required String providerName,
    required String targetLanguage,
    required int inputLength,
    required Future<String> Function() action,
  }) async {
    final stopwatch = Stopwatch()..start();
    await recordDeveloperLog(
      developerLogs,
      '$operation provider=$providerName targetLanguage=$targetLanguage '
      'inputLength=$inputLength',
    );
    try {
      final result = await action();
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        '翻译完成 operation=$operation provider=$providerName '
        'targetLanguage=$targetLanguage inputLength=$inputLength '
        'outputLength=${result.length} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return result;
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      await recordDeveloperLog(
        developerLogs,
        '翻译失败 operation=$operation provider=$providerName '
        'targetLanguage=$targetLanguage inputLength=$inputLength '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        level: DeveloperLogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  String _targetLanguage(AppSettings settings) {
    final locale = _localeReader();
    final languageCode = locale.languageCode.toLowerCase();
    if (languageCode == 'en') return 'en';
    if (languageCode == 'zh' &&
        (locale.scriptCode?.toLowerCase() == 'hant' ||
            const {
              'TW',
              'HK',
              'MO',
            }.contains(locale.countryCode?.toUpperCase()))) {
      return 'zh-TW';
    }
    return settings.translationTargetLanguage;
  }

  static ui.Locale _systemLocale() => ui.PlatformDispatcher.instance.locale;

  String _providerName(AppSettings settings) =>
      switch (settings.translationProvider) {
        'google' => 'Google',
        'bing' => 'Google（旧设置兼容）',
        'caiyun' => '彩云小译',
        'openai-compatible' => 'OpenAI-compatible',
        _ => settings.translationProvider,
      };

  Future<TranslationProvider> _providerFor(AppSettings currentSettings) async {
    final injected = _providerFactory;
    if (injected != null) return injected(currentSettings);

    return switch (currentSettings.translationProvider) {
      'google' => GoogleGtxTranslationProvider(),
      // `bing` was removed from the settings UI. Keep old persisted values
      // usable by routing them to the no-key Google web provider.
      'bing' => GoogleGtxTranslationProvider(),
      'caiyun' => CaiyunTranslationProvider(),
      'openai-compatible' => OpenAiCompatibleTranslationProvider(
        endpoint: _requiredEndpoint(currentSettings.translationLlmEndpoint),
        model: _requiredValue(
          currentSettings.translationLlmModel,
          '请先在设置中填写大模型名称。',
        ),
        apiKey: await _requiredCredential(
          credentials.readLlmApiKey,
          providerName: '大模型',
        ),
      ),
      _ => throw const TranslationProviderException('未知的翻译服务。'),
    };
  }

  Future<String> _requiredCredential(
    Future<String?> Function() read, {
    required String providerName,
  }) async {
    final value = await read();
    if (value == null || value.trim().isEmpty) {
      throw TranslationProviderException('请先在设置中保存 $providerName API 密钥。');
    }
    return value;
  }

  Uri _requiredEndpoint(String value) {
    final normalized = value.trim();
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const TranslationProviderException('请先在设置中填写有效的大模型接口地址。');
    }
    return uri;
  }

  String _requiredValue(String value, String message) {
    final normalized = value.trim();
    if (normalized.isEmpty) throw TranslationProviderException(message);
    return normalized;
  }
}
