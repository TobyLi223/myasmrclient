import 'dart:io';

import 'package:asmr_client/features/media/image_ocr_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/image_ocr');
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'status' => {'supported': true, 'available': true},
        'download' => null,
        'recognize' => [
          {'text': '日本語の文章', 'left': 12, 'top': 24, 'right': 180, 'bottom': 52},
        ],
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('reads on-demand Japanese OCR module availability', () async {
    final logs = DeveloperLogService();
    final status = await ImageOcrService(
      channel: channel,
      developerLogs: logs,
    ).status();

    expect(status.supported, isTrue);
    expect(status.available, isTrue);
    expect(calls.single.method, 'status');
    expect(logs.entries, hasLength(2));
    expect(logs.entries.first.message, contains('OCR 状态查询完成'));
  });

  test('requests the optional Japanese OCR module download', () async {
    final logs = DeveloperLogService();
    await ImageOcrService(channel: channel, developerLogs: logs).download();

    expect(calls.single.method, 'download');
    expect(logs.entries, hasLength(2));
    expect(logs.entries.first.message, contains('OCR 模型下载完成'));
  });

  test(
    'returns recognized lines with coordinates in source image pixels',
    () async {
      final image = File('${Directory.systemTemp.path}/sample-image.png');
      final logs = DeveloperLogService();
      final blocks = await ImageOcrService(
        channel: channel,
        developerLogs: logs,
      ).recognize(image);

      expect(calls.single.method, 'recognize');
      expect(calls.single.arguments, {'filePath': image.path});
      expect(blocks, hasLength(1));
      expect(blocks.single.text, '日本語の文章');
      expect(blocks.single.left, 12);
      expect(blocks.single.top, 24);
      expect(blocks.single.right, 180);
      expect(blocks.single.bottom, 52);
      expect(blocks.single.width, 168);
      expect(blocks.single.height, 28);
      expect(logs.entries.first.message, contains('OCR 识别完成'));
    },
  );

  test('rejects malformed OCR response entries', () {
    expect(
      () => ImageOcrBlock.fromMap({
        'text': 'x',
        'left': 9,
        'top': 4,
        'right': 2,
        'bottom': 8,
      }),
      throwsFormatException,
    );
  });
}
