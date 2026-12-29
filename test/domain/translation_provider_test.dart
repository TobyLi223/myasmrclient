import 'dart:convert';

import 'package:asmr_client/domain/translation_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'the default provider preserves text without network activity',
    () async {
      const provider = IdentityTranslationProvider();

      expect(
        await provider.translate(
          '夜の静けさ',
          sourceLanguage: 'ja',
          targetLanguage: 'zh',
        ),
        '夜の静けさ',
      );
    },
  );

  group('GoogleGtxTranslationProvider', () {
    test(
      'uses the LunaTranslator web endpoint and parses translated text',
      () async {
        late http.Request request;
        final provider = GoogleGtxTranslationProvider(
          endpoint: Uri.parse('https://translate.example/v1/translateHtml'),
          client: MockClient((value) async {
            request = value;
            return _jsonResponse([
              ['静かな夜です'],
              null,
              'ja',
            ]);
          }),
        );

        expect(
          await provider.translate(
            '夜の静けさです',
            sourceLanguage: 'ja',
            targetLanguage: 'zh-CN',
          ),
          '静かな夜です',
        );
        expect(request.method, 'POST');
        expect(request.headers['content-type'], 'application/json+protobuf');
        expect(request.headers['x-goog-api-key'], isNotEmpty);
        final body = jsonDecode(request.body) as List<dynamic>;
        expect(body[0][0][0], '夜の静けさです');
        expect(body[0][1], 'ja');
        expect(body[0][2], 'zh-CN');
        expect(provider.description, contains('LunaTranslator'));
      },
    );

    test('uses auto detection when source language is omitted', () async {
      late http.Request request;
      final provider = GoogleGtxTranslationProvider(
        client: MockClient((value) async {
          request = value;
          return _jsonResponse([
            ['Hello'],
          ]);
        }),
      );

      await provider.translate('こんにちは', targetLanguage: 'en');

      final body = jsonDecode(request.body) as List<dynamic>;
      expect(body[0][1], 'auto');
      expect(body[0][2], 'en');
    });

    test('retries HTTP 429 with bounded backoff before succeeding', () async {
      var calls = 0;
      final delays = <Duration>[];
      final provider = GoogleGtxTranslationProvider(
        maxAttempts: 3,
        sleeper: (delay) async => delays.add(delay),
        client: MockClient((_) async {
          calls++;
          if (calls < 3) return http.Response('', 429);
          return _jsonResponse([
            ['译文'],
          ]);
        }),
      );

      expect(await provider.translate('文字', targetLanguage: 'zh-CN'), '译文');
      expect(calls, 3);
      expect(delays, [
        const Duration(milliseconds: 250),
        const Duration(milliseconds: 500),
      ]);
    });

    test(
      'returns a stable readable error after exhausting HTTP 429 retries',
      () async {
        final provider = GoogleGtxTranslationProvider(
          maxAttempts: 1,
          client: MockClient(
            (_) async => http.Response('upstream details', 429),
          ),
        );

        await expectLater(
          provider.translate('文字', targetLanguage: 'zh-CN'),
          throwsA(
            isA<TranslationProviderException>().having(
              (error) => error.message,
              'message',
              contains('HTTP 429'),
            ),
          ),
        );
      },
    );
  });

  group('CaiyunTranslationProvider', () {
    test('generates a JWT and decrypts the translated response', () async {
      final requests = <http.Request>[];
      final provider = CaiyunTranslationProvider(
        jwtEndpoint: Uri.parse('https://caiyun.example/jwt'),
        translateEndpoint: Uri.parse('https://caiyun.example/translate'),
        browserId: 'browser-test',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/jwt') {
            return _jsonResponse({'jwt': 'jwt-test'});
          }
          return _jsonResponse({'target': _caiyunEncode('静かな夜')});
        }),
      );

      expect(
        await provider.translate(
          '夜の静けさ',
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '静かな夜',
      );
      expect(requests, hasLength(2));
      final body = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(body['trans_type'], 'ja2zh');
      expect(body['browser_id'], 'browser-test');
      expect(requests.last.headers['t-authorization'], 'jwt-test');
      expect(provider.providerId, 'caiyun');
    });
  });

  group('OpenAiCompatibleTranslationProvider', () {
    test('normalizes endpoint and extracts chat completion text', () async {
      late http.Request request;
      final provider = OpenAiCompatibleTranslationProvider(
        endpoint: Uri.parse('https://llm.example/v1'),
        model: 'translator-small',
        apiKey: 'secret-test-key',
        client: MockClient((value) async {
          request = value;
          return _jsonResponse({
            'choices': [
              {
                'message': {'content': '静かな夜'},
              },
            ],
          });
        }),
      );

      expect(
        await provider.translate(
          '夜の静けさ',
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        '静かな夜',
      );
      expect(request.url.toString(), 'https://llm.example/v1/chat/completions');
      expect(request.headers['Authorization'], 'Bearer secret-test-key');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['model'], 'translator-small');
      expect(body['messages'], hasLength(2));
      expect(provider.cacheEndpoint, 'https://llm.example/v1/chat/completions');
      expect(provider.cacheModel, 'translator-small');
      expect(provider.cacheScope, isNot(contains('secret-test-key')));
    });

    test('accepts endpoint already ending in chat completions', () async {
      late http.Request request;
      final provider = OpenAiCompatibleTranslationProvider(
        endpoint: Uri.parse('https://llm.example/v1/chat/completions'),
        model: 'translator-small',
        apiKey: 'secret-test-key',
        client: MockClient((value) async {
          request = value;
          return _jsonResponse({
            'choices': [
              {
                'message': {'content': '译文'},
              },
            ],
          });
        }),
      );

      await provider.translate('原文', targetLanguage: 'zh-CN');

      expect(request.url.toString(), 'https://llm.example/v1/chat/completions');
    });

    test('returns a readable HTTP error without exposing the key', () async {
      final provider = OpenAiCompatibleTranslationProvider(
        endpoint: Uri.parse('https://llm.example/v1'),
        model: 'translator-small',
        apiKey: 'secret-test-key',
        client: MockClient((_) async => http.Response('invalid key', 401)),
      );

      await expectLater(
        provider.translate('原文', targetLanguage: 'zh-CN'),
        throwsA(
          isA<TranslationProviderException>()
              .having((error) => error.message, 'message', contains('HTTP 401'))
              .having(
                (error) => error.message,
                'message',
                isNot(contains('secret-test-key')),
              ),
        ),
      );
    });
  });
}

http.Response _jsonResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

String _caiyunEncode(String value) {
  const normal =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789=.+-_/';
  const cipher =
      'NOPQRSTUVWXYZABCDEFGHIJKLMnopqrstuvwxyzabcdefghijklm0123456789=.+-_/';
  final encode = <String, String>{
    for (var index = 0; index < normal.length; index++)
      normal[index]: cipher[index],
  };
  final base64Text = base64.encode(utf8.encode(value));
  return base64Text.split('').map((char) => encode[char]!).join();
}
