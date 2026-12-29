import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../data/remote/app_http_client.dart';

abstract interface class TranslationProvider {
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  });
}

/// Optional cache identity supplied by providers whose configuration changes
/// the translation result.
///
/// Credentials are intentionally excluded from [cacheScope].
abstract interface class TranslationProviderCacheIdentity {
  String get providerId;
  String get cacheScope;
  String? get cacheEndpoint;
  String? get cacheModel;
}

class TranslationProviderException implements Exception {
  const TranslationProviderException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Placeholder that keeps translation optional and performs no network work.
class IdentityTranslationProvider
    implements TranslationProvider, TranslationProviderCacheIdentity {
  const IdentityTranslationProvider();

  @override
  String get providerId => 'identity';

  @override
  String get cacheScope => providerId;

  @override
  String? get cacheEndpoint => null;

  @override
  String? get cacheModel => null;

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async => text;
}

/// Google Translate's web client endpoint used by LunaTranslator.
///
/// The endpoint accepts the same protobuf-shaped JSON request as the web
/// client and is substantially less prone to the 429s seen with the old GTX
/// query endpoint.  A bounded Retry-After/exponential backoff is still used
/// because the endpoint is not a contractual public API.
class GoogleGtxTranslationProvider
    implements TranslationProvider, TranslationProviderCacheIdentity {
  GoogleGtxTranslationProvider({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    Uri? endpoint,
    this.maxAttempts = 3,
    Future<void> Function(Duration delay)? sleeper,
  }) : endpoint = endpoint ?? defaultEndpoint,
       client = client ?? _sharedTranslationHttpClient,
       _sleeper = sleeper ?? ((delay) => Future<void>.delayed(delay)) {
    _requireHttpEndpoint(this.endpoint);
    if (maxAttempts < 1) {
      throw ArgumentError.value(
        maxAttempts,
        'maxAttempts',
        'Must be at least one',
      );
    }
  }

  static final Uri defaultEndpoint = Uri.parse(
    'https://translate-pa.googleapis.com/v1/translateHtml',
  );
  static const _apiKey = 'AIzaSyATBXajvzQLTDHEQbcpq0Ihe0vWDHmO520';

  final http.Client client;
  final Duration timeout;
  final Uri endpoint;
  final int maxAttempts;
  final Future<void> Function(Duration delay) _sleeper;

  String get description => 'Google 网页接口（LunaTranslator 兼容，429 自动退避）';

  @override
  String get providerId => 'google-gtx';

  @override
  String get cacheScope => '';

  @override
  String get cacheEndpoint => endpoint.toString();

  @override
  String? get cacheModel => null;

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    if (text.isEmpty) return text;
    final source = sourceLanguage?.trim().isNotEmpty == true
        ? sourceLanguage!.trim()
        : 'auto';
    final response = await _sendGoogleRequest(
      source: source,
      target: targetLanguage.trim(),
      text: text,
    );
    _requireSuccess(response);
    final decoded = _decodeResponse(response);
    if (decoded is! List ||
        decoded.isEmpty ||
        decoded.first is! List ||
        (decoded.first as List).isEmpty) {
      throw const TranslationProviderException('Google 翻译返回格式无法识别。');
    }
    final first = decoded.first as List;
    final result = first.first is String
        ? html_parser.parseFragment(first.first as String).text ?? ''
        : '';
    if (result.isEmpty) {
      throw const TranslationProviderException('Google 翻译没有返回译文。');
    }
    return result;
  }

  Future<http.Response> _sendGoogleRequest({
    required String source,
    required String target,
    required String text,
  }) async {
    final uri = endpoint;
    final body = jsonEncode([
      [
        [text],
        source,
        target,
      ],
      'wt_lib',
    ]);
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final response = await _send(
        () => client
            .post(
              uri,
              headers: const {
                'Accept': '*/*',
                'Content-Type': 'application/json+protobuf',
                'X-Goog-Api-Key': _apiKey,
                'User-Agent':
                    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
                    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 '
                    'Safari/537.36',
              },
              body: body,
            )
            .timeout(timeout),
        timeout: timeout,
      );
      if (response.statusCode != 429 || attempt == maxAttempts) {
        return response;
      }
      await _sleeper(_retryDelay(response, attempt));
    }
    throw const TranslationProviderException('Google 翻译请求失败。');
  }

  Duration _retryDelay(http.Response response, int attempt) {
    final retryAfter = response.headers['retry-after'];
    final seconds = int.tryParse(retryAfter ?? '');
    if (seconds != null && seconds >= 0 && seconds <= 30) {
      return Duration(seconds: seconds);
    }
    final milliseconds = 250 * (1 << (attempt - 1));
    return Duration(milliseconds: milliseconds.clamp(250, 4000));
  }
}

/// Caiyun Translate's web client flow used by LunaTranslator.
///
/// The browser client obtains a short-lived JWT using a public web token, then
/// sends the translation request with that JWT. No user-supplied API key is
/// required.
class CaiyunTranslationProvider
    implements TranslationProvider, TranslationProviderCacheIdentity {
  CaiyunTranslationProvider({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    Uri? jwtEndpoint,
    Uri? translateEndpoint,
    String? browserId,
  }) : client = client ?? _sharedTranslationHttpClient,
       jwtEndpoint = jwtEndpoint ?? defaultJwtEndpoint,
       translateEndpoint = translateEndpoint ?? defaultTranslateEndpoint,
       browserId = browserId ?? _defaultBrowserId {
    _requireHttpEndpoint(this.jwtEndpoint);
    _requireHttpEndpoint(this.translateEndpoint);
  }

  static final Uri defaultJwtEndpoint = Uri.parse(
    'https://api.interpreter.caiyunai.com/v1/user/jwt/generate',
  );
  static final Uri defaultTranslateEndpoint = Uri.parse(
    'https://api.interpreter.caiyunai.com/v1/translator',
  );
  static const _authorizationToken = 'token:qgemv4jr1y38jyq6vhvi';
  static const _defaultBrowserId = 'beba19f9d7f10c74c98334c9e8afcd34';

  final http.Client client;
  final Duration timeout;
  final Uri jwtEndpoint;
  final Uri translateEndpoint;
  final String browserId;

  @override
  String get providerId => 'caiyun';

  @override
  String get cacheScope => '';

  @override
  String get cacheEndpoint => translateEndpoint.toString();

  @override
  String? get cacheModel => null;

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    if (text.isEmpty) return text;
    final jwt = await _generateJwt();
    final source = _languageCode(sourceLanguage, fallback: 'auto');
    final target = _languageCode(targetLanguage, fallback: 'zh');
    final response = await _send(
      () => client
          .post(
            translateEndpoint,
            headers: _headers(jwt: jwt),
            body: jsonEncode({
              'source': text,
              'trans_type':
                  '$source'
                  '2'
                  '$target',
              'request_id': 'web_fanyi',
              'media': 'text',
              'os_type': 'web',
              'dict': true,
              'cached': true,
              'replaced': true,
              'detect': true,
              'browser_id': browserId,
            }),
          )
          .timeout(timeout),
      timeout: timeout,
    );
    _requireSuccess(response);
    final decoded = _decodeResponse(response);
    if (decoded is! Map<String, dynamic> || decoded['target'] is! String) {
      throw const TranslationProviderException('彩云小译返回格式无法识别。');
    }
    final targetText = decoded['target'] as String;
    final result = _decrypt(targetText);
    if (result.isEmpty) {
      throw const TranslationProviderException('彩云小译没有返回译文。');
    }
    return result;
  }

  Future<String> _generateJwt() async {
    final response = await _send(
      () => client
          .post(
            jwtEndpoint,
            headers: _headers(),
            body: jsonEncode({'browser_id': browserId}),
          )
          .timeout(timeout),
      timeout: timeout,
    );
    _requireSuccess(response);
    final decoded = _decodeResponse(response);
    final jwt = decoded is Map<String, dynamic> ? decoded['jwt'] : null;
    if (jwt is! String || jwt.isEmpty) {
      throw const TranslationProviderException('彩云小译授权返回格式无法识别。');
    }
    return jwt;
  }

  Map<String, String> _headers({String? jwt}) => {
    'Accept': 'application/json, text/plain, */*',
    'Content-Type': 'application/json',
    'Origin': 'https://fanyi.caiyunapp.com',
    'Referer': 'https://fanyi.caiyunapp.com/',
    'app-name': 'xy',
    'os-type': 'web',
    'x-authorization': _authorizationToken,
    ...?(jwt == null ? null : {'t-authorization': jwt}),
  };

  String _languageCode(String? language, {required String fallback}) {
    final normalized = language?.trim().toLowerCase();
    return switch (normalized) {
      'ja' || 'ja-jp' || 'jp' => 'ja',
      'en' || 'en-us' || 'en-gb' => 'en',
      'zh' || 'zh-cn' || 'zh-hans' => 'zh',
      'zh-tw' || 'zh-hant' => 'zh-Hant',
      'auto' => 'auto',
      _ => fallback,
    };
  }

  String _decrypt(String cipherText) {
    const normal =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789=.+-_/';
    const cipher =
        'NOPQRSTUVWXYZABCDEFGHIJKLMnopqrstuvwxyzabcdefghijklm0123456789=.+-_/';
    final decode = <String, String>{
      for (var index = 0; index < cipher.length; index++)
        cipher[index]: normal[index],
    };
    try {
      final base64Text = cipherText.split('').map((char) {
        final decoded = decode[char];
        if (decoded == null) throw const FormatException();
        return decoded;
      }).join();
      return utf8.decode(base64.decode(base64Text));
    } on FormatException {
      throw const TranslationProviderException('彩云小译返回了无效数据。');
    }
  }
}

class OpenAiCompatibleTranslationProvider
    implements TranslationProvider, TranslationProviderCacheIdentity {
  OpenAiCompatibleTranslationProvider({
    required Uri endpoint,
    required this.model,
    required this.apiKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : endpoint = _chatCompletionsEndpoint(endpoint),
       client = client ?? _sharedTranslationHttpClient {
    if (model.trim().isEmpty) {
      throw ArgumentError.value(model, 'model', 'Model must not be empty');
    }
    if (apiKey.trim().isEmpty) {
      throw ArgumentError.value(apiKey, 'apiKey', 'API key must not be empty');
    }
    _requireHttpEndpoint(this.endpoint);
  }

  final Uri endpoint;
  final String model;
  final String apiKey;
  final http.Client client;
  final Duration timeout;

  @override
  String get providerId => 'openai-compatible';

  @override
  String get cacheScope => '';

  @override
  String get cacheEndpoint => endpoint.toString();

  @override
  String get cacheModel => model.trim();

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    if (text.isEmpty) return text;
    final source = sourceLanguage?.trim();
    final sourceDescription = source == null || source.isEmpty
        ? 'the source'
        : source;
    final response = await _send(
      () => client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Authorization': 'Bearer $apiKey',
            },
            body: jsonEncode({
              'model': model.trim(),
              'temperature': 0,
              'messages': [
                {
                  'role': 'system',
                  'content':
                      'Translate from $sourceDescription to '
                      '${targetLanguage.trim()}. Return only the translated '
                      'text. Preserve line breaks, punctuation, and meaning. '
                      'Do not add explanations or quotation marks.',
                },
                {'role': 'user', 'content': text},
              ],
            }),
          )
          .timeout(timeout),
      timeout: timeout,
    );
    _requireSuccess(response);
    final decoded = _decodeResponse(response);
    if (decoded is! Map<String, dynamic>) {
      throw const TranslationProviderException('大模型接口返回格式无法识别。');
    }
    final choices = decoded['choices'];
    if (choices is! List ||
        choices.isEmpty ||
        choices.first is! Map<String, dynamic>) {
      throw const TranslationProviderException('大模型接口没有返回译文。');
    }
    final message = (choices.first as Map<String, dynamic>)['message'];
    if (message is! Map<String, dynamic>) {
      throw const TranslationProviderException('大模型接口没有返回译文。');
    }
    final content = message['content'];
    final result = switch (content) {
      String textContent => textContent,
      List<dynamic> parts =>
        parts
            .whereType<Map<String, dynamic>>()
            .map((part) => part['text'])
            .whereType<String>()
            .join(),
      _ => '',
    };
    if (result.trim().isEmpty) {
      throw const TranslationProviderException('大模型接口没有返回译文。');
    }
    return result.trim();
  }
}

final http.Client _sharedTranslationHttpClient = createAppHttpClient();

Future<http.Response> _send(
  Future<http.Response> Function() request, {
  required Duration timeout,
}) async {
  try {
    return await request();
  } on TimeoutException {
    throw TranslationProviderException('翻译请求超时（${timeout.inSeconds} 秒）。');
  } on http.ClientException {
    throw const TranslationProviderException('翻译请求失败，请检查网络连接。');
  } on FormatException {
    throw const TranslationProviderException('翻译服务返回了无效数据。');
  }
}

void _requireSuccess(http.Response response) {
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw TranslationProviderException(
      '翻译服务请求失败（HTTP ${response.statusCode}）。',
    );
  }
}

Object? _decodeResponse(http.Response response) {
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw const TranslationProviderException('翻译服务返回了无效数据。');
  }
}

void _requireHttpEndpoint(Uri endpoint) {
  if ((endpoint.scheme != 'https' && endpoint.scheme != 'http') ||
      endpoint.host.isEmpty) {
    throw ArgumentError.value(endpoint, 'endpoint', 'Must be an HTTP(S) URI');
  }
}

Uri _chatCompletionsEndpoint(Uri endpoint) {
  final path = endpoint.path.endsWith('/')
      ? endpoint.path.substring(0, endpoint.path.length - 1)
      : endpoint.path;
  final completionPath = path.endsWith('/chat/completions')
      ? path
      : '${path.isEmpty ? '' : path}/chat/completions';
  return endpoint.replace(path: completionPath);
}
