import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

const _okHttpChannel = MethodChannel('com.asmrclient.asmr_client/okhttp_http');

/// Uses the app's shared Android OkHttp client for production HTTP requests.
/// Other Flutter targets keep package:http's platform default.
http.Client createAppHttpClient() =>
    Platform.isAndroid ? OkHttpHttpClient() : http.Client();

class OkHttpHttpClient extends http.BaseClient {
  OkHttpHttpClient({MethodChannel? channel})
    : _channel = channel ?? _okHttpChannel;

  static var _nextClientId = 0;

  final MethodChannel _channel;
  final int _clientId = ++_nextClientId;
  final Set<String> _activeRequestIds = {};
  var _nextRequestId = 0;
  var _closed = false;

  @override
  Future<http.StreamedResponse> send(
    http.BaseRequest request, {
    bool verifyJapaneseAsmrMedia = false,
  }) async {
    if (_closed) {
      throw http.ClientException('HTTP client is closed.', request.url);
    }

    final requestId = '$_clientId-${++_nextRequestId}';
    final abortHandler = _AbortHandler();
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(abortTrigger.whenComplete(abortHandler.abort));
    }

    try {
      final body = await request.finalize().toBytes();
      if (abortHandler.isAborted) {
        throw http.RequestAbortedException(request.url);
      }
      if (_closed) {
        throw http.ClientException('HTTP client is closed.', request.url);
      }

      _activeRequestIds.add(requestId);
      abortHandler.setHandler(() => unawaited(_cancelRequest(requestId)));
      final requestHeaders = <String, String>{...request.headers};
      if (!requestHeaders.keys.any(
        (name) => name.toLowerCase() == 'user-agent',
      )) {
        requestHeaders['user-agent'] =
            'Dart/${Platform.version.split(' ').first} (dart:io)';
      }
      final response = await _channel.invokeMapMethod<Object?, Object?>(
        'openRequest',
        {
          'requestId': requestId,
          'method': request.method,
          'url': request.url.toString(),
          'headers': requestHeaders,
          'body': body,
          'followRedirects': request.followRedirects,
          'maxRedirects': request.maxRedirects,
          'persistentConnection': request.persistentConnection,
          if (verifyJapaneseAsmrMedia) 'verifyJapaneseAsmrMedia': true,
        },
      );
      if (response == null) {
        throw http.ClientException('OkHttp returned no response.', request.url);
      }
      if (_closed) {
        throw http.ClientException('HTTP client is closed.', request.url);
      }
      if (abortHandler.isAborted) {
        throw http.RequestAbortedException(request.url);
      }

      final headers = <String, String>{};
      final rawHeaders = response['headers'];
      if (rawHeaders is Map) {
        for (final entry in rawHeaders.entries) {
          if (entry.key is String && entry.value is String) {
            headers[entry.key as String] = entry.value as String;
          }
        }
      }
      final statusCode = response['statusCode'];
      if (statusCode is! num) {
        throw http.ClientException(
          'OkHttp returned an invalid response.',
          request.url,
        );
      }
      final contentLength = response['contentLength'];
      return http.StreamedResponse(
        _readResponseBody(requestId, request.url, abortHandler),
        statusCode.toInt(),
        contentLength: contentLength is num ? contentLength.toInt() : null,
        request: request,
        headers: headers,
        isRedirect: response['isRedirect'] == true,
        persistentConnection: response['persistentConnection'] != false,
        reasonPhrase: response['reasonPhrase'] as String?,
      );
    } on Object catch (error) {
      await _cancelRequest(requestId);
      abortHandler.clear();
      if (abortHandler.isAborted) {
        throw http.RequestAbortedException(request.url);
      }
      if (error is PlatformException || error is MissingPluginException) {
        throw http.ClientException(_platformErrorMessage(error), request.url);
      }
      rethrow;
    }
  }

  Stream<List<int>> _readResponseBody(
    String requestId,
    Uri requestUri,
    _AbortHandler abortHandler,
  ) async* {
    var bodyComplete = false;
    try {
      while (true) {
        if (abortHandler.isAborted) {
          throw http.RequestAbortedException(requestUri);
        }
        final chunk = await _channel.invokeMethod<Object?>('readNextChunk', {
          'requestId': requestId,
        });
        if (chunk == null) {
          bodyComplete = true;
          return;
        }
        if (chunk is Uint8List) {
          yield chunk;
        } else if (chunk is List<int>) {
          yield Uint8List.fromList(chunk);
        } else {
          throw http.ClientException(
            'OkHttp returned an invalid body chunk.',
            requestUri,
          );
        }
      }
    } on PlatformException catch (error) {
      if (abortHandler.isAborted) {
        throw http.RequestAbortedException(requestUri);
      }
      throw http.ClientException(_platformErrorMessage(error), requestUri);
    } on MissingPluginException catch (error) {
      throw http.ClientException(_platformErrorMessage(error), requestUri);
    } finally {
      abortHandler.clear();
      if (bodyComplete) {
        _activeRequestIds.remove(requestId);
      } else {
        await _cancelRequest(requestId);
      }
    }
  }

  Future<void> _cancelRequest(String requestId) async {
    if (!_activeRequestIds.remove(requestId)) return;
    try {
      await _channel.invokeMethod<void>('cancelRequest', {
        'requestId': requestId,
      });
    } on Object {
      // Closing a request is best-effort; the connection may already be done.
    }
  }

  String _platformErrorMessage(Object error) => switch (error) {
    PlatformException(:final message) => message ?? 'HTTP request failed.',
    MissingPluginException() => 'Android OkHttp bridge is unavailable.',
    _ => 'HTTP request failed.',
  };

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final requestId in _activeRequestIds.toList(growable: false)) {
      unawaited(_cancelRequest(requestId));
    }
  }
}

class _AbortHandler {
  var isAborted = false;
  void Function()? _handler;

  void setHandler(void Function() handler) {
    if (isAborted) {
      handler();
    } else {
      _handler = handler;
    }
  }

  void abort() {
    isAborted = true;
    final handler = _handler;
    _handler = null;
    handler?.call();
  }

  void clear() {
    _handler = null;
  }
}
