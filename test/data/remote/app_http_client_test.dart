import 'package:asmr_client/data/remote/app_http_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'streams OkHttp response chunks and preserves request options',
    () async {
      const channel = MethodChannel('test.okhttp_http');
      final calls = <MethodCall>[];
      var nextChunk = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'openRequest':
                return {
                  'statusCode': 206,
                  'headers': {'content-type': 'application/octet-stream'},
                  'contentLength': 5,
                  'reasonPhrase': 'Partial Content',
                  'isRedirect': false,
                  'persistentConnection': true,
                  'url': 'https://media.example.test/file',
                };
              case 'readNextChunk':
                nextChunk++;
                return switch (nextChunk) {
                  1 => Uint8List.fromList([1, 2]),
                  2 => Uint8List.fromList([3, 4, 5]),
                  _ => null,
                };
              case 'cancelRequest':
                return null;
              default:
                throw MissingPluginException();
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final client = OkHttpHttpClient(channel: channel);
      final request =
          http.Request('GET', Uri.parse('https://media.example.test/file'))
            ..followRedirects = false
            ..maxRedirects = 2
            ..persistentConnection = false
            ..headers['Range'] = 'bytes=10-14';
      final response = await client.send(request);
      final bytes = await response.stream.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );

      expect(response.statusCode, 206);
      expect(response.contentLength, 5);
      expect(response.reasonPhrase, 'Partial Content');
      expect(bytes, [1, 2, 3, 4, 5]);
      final openCall = calls.firstWhere((call) => call.method == 'openRequest');
      final arguments = openCall.arguments! as Map<Object?, Object?>;
      expect(arguments['followRedirects'], isFalse);
      expect(arguments['maxRedirects'], 2);
      expect(arguments['persistentConnection'], isFalse);
      expect(arguments.containsKey('verifyJapaneseAsmrMedia'), isFalse);
      expect(
        (arguments['headers'] as Map<Object?, Object?>)['Range'],
        'bytes=10-14',
      );
      expect(
        (arguments['headers'] as Map<Object?, Object?>)['user-agent'],
        startsWith('Dart/'),
      );
      expect(
        (arguments['headers'] as Map<Object?, Object?>).containsKey(
          'verifyJapaneseAsmrMedia',
        ),
        isFalse,
      );
      expect(
        calls.where((call) => call.method == 'readNextChunk'),
        hasLength(3),
      );
      expect(calls.where((call) => call.method == 'cancelRequest'), isEmpty);
      client.close();
    },
  );

  test(
    'opts in to Japanese ASMR media verification without an HTTP header',
    () async {
      const channel = MethodChannel('test.okhttp_http_japanese_asmr_media');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'openRequest' => {
                'statusCode': 206,
                'headers': const <String, String>{},
                'contentLength': 0,
                'reasonPhrase': 'Partial Content',
                'isRedirect': false,
                'persistentConnection': true,
                'url': 'https://v.weeab0o.xyz/track.mp3',
              },
              'readNextChunk' => null,
              'cancelRequest' => null,
              _ => null,
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final client = OkHttpHttpClient(channel: channel);
      final request = http.Request(
        'GET',
        Uri.parse('https://v.weeab0o.xyz/track.mp3'),
      )..headers['Range'] = 'bytes=10-14';
      final response = await client.send(
        request,
        verifyJapaneseAsmrMedia: true,
      );
      await response.stream.drain<void>();

      final openCall = calls.firstWhere((call) => call.method == 'openRequest');
      final arguments = openCall.arguments! as Map<Object?, Object?>;
      expect(arguments['verifyJapaneseAsmrMedia'], isTrue);
      expect(
        (arguments['headers'] as Map<Object?, Object?>)['Range'],
        'bytes=10-14',
      );
      expect(
        (arguments['headers'] as Map<Object?, Object?>).containsKey(
          'verifyJapaneseAsmrMedia',
        ),
        isFalse,
      );
      client.close();
    },
  );

  test('client close cancels an unread native response', () async {
    const channel = MethodChannel('test.okhttp_http_close');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'openRequest' => {
              'statusCode': 200,
              'headers': const <String, String>{},
              'contentLength': 100,
              'reasonPhrase': 'OK',
              'isRedirect': false,
              'persistentConnection': true,
              'url': 'https://media.example.test/file',
            },
            'cancelRequest' => null,
            _ => null,
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final client = OkHttpHttpClient(channel: channel);
    await client.send(
      http.Request('GET', Uri.parse('https://media.example.test/file')),
    );
    client.close();
    await Future<void>.delayed(Duration.zero);

    expect(calls, ['openRequest', 'cancelRequest']);
  });

  test('cancelling a response stream closes its native response', () async {
    const channel = MethodChannel('test.okhttp_http_stream_cancel');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'openRequest' => {
              'statusCode': 200,
              'headers': const <String, String>{},
              'contentLength': 100,
              'reasonPhrase': 'OK',
              'isRedirect': false,
              'persistentConnection': true,
              'url': 'https://media.example.test/file',
            },
            'readNextChunk' => Uint8List.fromList([1, 2, 3]),
            'cancelRequest' => null,
            _ => null,
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final client = OkHttpHttpClient(channel: channel);
    final response = await client.send(
      http.Request('GET', Uri.parse('https://media.example.test/file')),
    );
    final subscription = response.stream.listen((_) {});
    await subscription.cancel();
    await Future<void>.delayed(Duration.zero);

    expect(calls, contains('cancelRequest'));
    client.close();
  });
}
