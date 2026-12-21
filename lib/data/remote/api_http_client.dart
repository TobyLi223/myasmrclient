import 'dart:convert';

import 'package:http/http.dart' as http;

const defaultApiConnectSendTimeout = Duration(seconds: 15);
const defaultApiReceiveTimeout = Duration(seconds: 20);

/// Bounds complete buffered requests and waits for response body chunks.
class ApiTimeoutClient extends http.BaseClient {
  ApiTimeoutClient(
    this._inner, {
    this.connectSendTimeout = defaultApiConnectSendTimeout,
    this.receiveTimeout = defaultApiReceiveTimeout,
  });

  final http.Client _inner;
  final Duration connectSendTimeout;
  final Duration receiveTimeout;

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) => super
      .get(url, headers: headers)
      .timeout(connectSendTimeout + receiveTimeout);

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => super
      .post(url, headers: headers, body: body, encoding: encoding)
      .timeout(connectSendTimeout + receiveTimeout);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request).timeout(connectSendTimeout);
    return http.StreamedResponse(
      response.stream.timeout(receiveTimeout),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
