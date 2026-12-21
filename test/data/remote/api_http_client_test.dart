import 'dart:async';

import 'package:asmr_client/data/remote/api_http_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'returns a normal buffered response before the request deadline',
    () async {
      final client = ApiTimeoutClient(
        MockClient((_) async => http.Response('works', 200)),
        connectSendTimeout: const Duration(milliseconds: 20),
        receiveTimeout: const Duration(milliseconds: 20),
      );

      expect(
        (await client.get(Uri.parse('https://api.example.test/works'))).body,
        'works',
      );
      client.close();
    },
  );

  test('times out while waiting for response headers', () async {
    final client = ApiTimeoutClient(
      _HangingClient(),
      connectSendTimeout: const Duration(milliseconds: 5),
      receiveTimeout: const Duration(seconds: 1),
    );

    await expectLater(
      client.get(Uri.parse('https://api.example.test/works')),
      throwsA(isA<TimeoutException>()),
    );
    client.close();
  });

  test('times out when a response body stops arriving', () async {
    final client = ApiTimeoutClient(
      _SilentBodyClient(),
      connectSendTimeout: const Duration(seconds: 1),
      receiveTimeout: const Duration(milliseconds: 5),
    );

    await expectLater(
      client.get(Uri.parse('https://api.example.test/works')),
      throwsA(isA<TimeoutException>()),
    );
    client.close();
  });
}

class _HangingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

class _SilentBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream<List<int>>.periodic(
          const Duration(seconds: 1),
          (_) => const [1],
        ),
        200,
      );
}
