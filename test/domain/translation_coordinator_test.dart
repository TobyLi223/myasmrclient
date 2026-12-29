import 'dart:async';

import 'package:asmr_client/domain/translation_coordinator.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TranslationCoordinator', () {
    test(
      'caches identical text within a provider and language scope',
      () async {
        final provider = _FakeTranslationProvider(
          translateText: (text) async => '翻译:$text',
        );
        final coordinator = TranslationCoordinator();

        expect(
          await coordinator.translate(
            '夜の静けさ',
            provider: provider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '翻译:夜の静けさ',
        );
        expect(
          await coordinator.translate(
            '夜の静けさ',
            provider: provider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '翻译:夜の静けさ',
        );

        expect(provider.calls, 1);
        expect(
          coordinator.cachedTranslation(
            '夜の静けさ',
            provider: provider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '翻译:夜の静けさ',
        );
      },
    );

    test('partitions cache by provider and language pair', () async {
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '翻译:$text',
      );
      final otherProvider = _FakeTranslationProvider(
        providerId: 'other',
        cacheScope: 'https://other.example|model=other',
        translateText: (text) async => '其他:$text',
      );
      final coordinator = TranslationCoordinator();

      await coordinator.translate(
        '夜の静けさ',
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      await coordinator.translate(
        '夜の静けさ',
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      );
      await coordinator.translate(
        '夜の静けさ',
        provider: otherProvider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );

      expect(provider.calls, 2);
      expect(otherProvider.calls, 1);
    });

    test(
      'partitions OpenAI-compatible results by endpoint and model',
      () async {
        final endpoint = Uri.parse('https://llm.example/v1/chat/completions');
        final modelA = _FakeTranslationProvider(
          providerId: 'openai-compatible',
          cacheEndpoint: endpoint.toString(),
          cacheModel: 'model-a',
          translateText: (text) async => 'A:$text',
        );
        final modelB = _FakeTranslationProvider(
          providerId: 'openai-compatible',
          cacheEndpoint: endpoint.toString(),
          cacheModel: 'model-b',
          translateText: (text) async => 'B:$text',
        );
        final coordinator = TranslationCoordinator();

        expect(
          await coordinator.translate(
            '同一文本',
            provider: modelA,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          'A:同一文本',
        );
        expect(
          await coordinator.translate(
            '同一文本',
            provider: modelB,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          'B:同一文本',
        );

        expect(modelA.calls, 1);
        expect(modelB.calls, 1);
      },
    );

    test(
      'merges simultaneous identical requests and retries after failure',
      () async {
        final response = Completer<String>();
        var calls = 0;
        final provider = _FakeTranslationProvider(
          translateText: (_) {
            calls++;
            return response.future;
          },
        );
        final coordinator = TranslationCoordinator();

        final first = coordinator.translate(
          '同じ文章',
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        );
        final second = coordinator.translate(
          '同じ文章',
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        );
        await Future<void>.delayed(Duration.zero);

        expect(calls, 1);
        response.complete('相同句子');
        expect(await first, '相同句子');
        expect(await second, '相同句子');

        var shouldFail = true;
        final retryProvider = _FakeTranslationProvider(
          translateText: (text) async {
            if (shouldFail) throw const TranslationProviderException('暂时失败');
            return '翻译:$text';
          },
        );
        await expectLater(
          coordinator.translate(
            '失败后重试',
            provider: retryProvider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          throwsA(isA<TranslationProviderException>()),
        );
        shouldFail = false;
        expect(
          await coordinator.translate(
            '失败后重试',
            provider: retryProvider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '翻译:失败后重试',
        );
        expect(retryProvider.calls, 2);
      },
    );

    test('limits concurrent provider requests', () async {
      var active = 0;
      var peak = 0;
      final provider = _FakeTranslationProvider(
        translateText: (text) async {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          active--;
          return '翻译:$text';
        },
      );
      final coordinator = TranslationCoordinator(maxConcurrentRequests: 2);

      final results = await Future.wait([
        for (var index = 0; index < 8; index++)
          coordinator.translate(
            '文本$index',
            provider: provider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
      ]);

      expect(results, hasLength(8));
      expect(peak, 2);
    });

    test('reuses a filename translation only after removing track prefix and extension', () async {
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '译文<$text>',
      );
      final coordinator = TranslationCoordinator();

      expect(
        await coordinator.translateFileName(
          '01 - 夜の静けさ.mp3',
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '01 - 译文<夜の静けさ>.mp3',
      );
      expect(
        await coordinator.translateFileName(
          '02_夜の静けさ.wav',
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '02_译文<夜の静けさ>.wav',
      );
      expect(
        await coordinator.translateFileName(
          '03 - 夜明け.mp3',
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '03 - 译文<夜明け>.mp3',
      );
      expect(provider.calls, 2);
    });

    test(
      'translates long text in paragraph chunks and preserves separators',
      () async {
        final provider = _FakeTranslationProvider(
          translateText: (text) async => '[$text]',
        );
        final coordinator = TranslationCoordinator(maxChunkCharacters: 8);

        expect(
          await coordinator.translateLongText(
            '第一段\n\n第二段内容非常非常长',
            provider: provider,
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '[第一段]\n\n[第二段内容非常非][常长]',
        );
        expect(provider.translatedTexts, ['第一段', '第二段内容非常非', '常长']);
      },
    );

    test('clearCache removes completed translations', () async {
      final provider = _FakeTranslationProvider(
        translateText: (text) async => '译:$text',
      );
      final coordinator = TranslationCoordinator();
      const text = '夜の静けさ';

      await coordinator.translate(
        text,
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      expect(
        coordinator.cachedTranslation(
          text,
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '译:夜の静けさ',
      );
      coordinator.clearCache();
      expect(
        coordinator.cachedTranslation(
          text,
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        isNull,
      );
      await coordinator.translate(
        text,
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      expect(provider.calls, 2);
    });

    test('a cleared in-flight response cannot repopulate the cache', () async {
      final responses = [Completer<String>(), Completer<String>()];
      var responseIndex = 0;
      final provider = _FakeTranslationProvider(
        translateText: (_) => responses[responseIndex++].future,
      );
      final coordinator = TranslationCoordinator();
      const text = '旧请求';

      final oldRequest = coordinator.translate(
        text,
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      await Future<void>.delayed(Duration.zero);
      coordinator.clearCache();
      final newRequest = coordinator.translate(
        text,
        provider: provider,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      await Future<void>.delayed(Duration.zero);
      responses[0].complete('旧响应');
      expect(await oldRequest, '旧响应');
      expect(
        coordinator.cachedTranslation(
          text,
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        isNull,
      );
      responses[1].complete('新响应');
      expect(await newRequest, '新响应');
      expect(
        coordinator.cachedTranslation(
          text,
          provider: provider,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '新响应',
      );
    });
  });
}

class _FakeTranslationProvider
    implements TranslationProvider, TranslationProviderCacheIdentity {
  _FakeTranslationProvider({
    this.providerId = 'fake',
    this.cacheScope = 'default',
    this.cacheEndpoint,
    this.cacheModel,
    required this.translateText,
  });

  @override
  final String providerId;

  @override
  final String cacheScope;

  @override
  final String? cacheEndpoint;

  @override
  final String? cacheModel;

  final Future<String> Function(String text) translateText;
  final List<String> translatedTexts = [];
  int calls = 0;

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) {
    calls++;
    translatedTexts.add(text);
    return translateText(text);
  }
}
