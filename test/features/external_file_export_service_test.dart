import 'dart:io';

import 'package:asmr_client/features/media/external_file_export_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'com.asmrclient.asmr_client/external_files_test',
  );
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getDirectory' => 'content://tree/export-folder',
        'selectDirectory' => 'content://tree/export-folder',
        'writeBytes' => 'content://document/exported-log',
        'copyFile' => 'content://document/exported-media',
        'saveImageToGallery' => 'content://media/external/images/media/42',
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('writes bytes using the previously selected user directory', () async {
    final service = ExternalFileExportService(channel: channel);
    final bytes = Uint8List.fromList([1, 2, 3]);

    final result = await service.writeBytes(
      fileName: 'logs.txt',
      mimeType: 'text/plain',
      bytes: bytes,
    );

    expect(result, 'content://document/exported-log');
    expect(calls.map((call) => call.method), ['getDirectory', 'writeBytes']);
    expect(calls.last.arguments, {
      'directoryUri': 'content://tree/export-folder',
      'fileName': 'logs.txt',
      'mimeType': 'text/plain',
      'bytes': bytes,
    });
  });

  test('asks for directory access before copying a downloaded file', () async {
    final service = ExternalFileExportService(channel: channel);
    final file = File('${Directory.systemTemp.path}/sample.mp3');

    final result = await service.copyFile(file);

    expect(result, 'content://document/exported-media');
    expect(calls.map((call) => call.method), ['getDirectory', 'copyFile']);
    expect(calls.last.arguments, {
      'directoryUri': 'content://tree/export-folder',
      'filePath': file.path,
      'fileName': 'sample.mp3',
      'mimeType': 'audio/mpeg',
    });
  });

  test('saves image bytes to the Android gallery channel', () async {
    final service = ExternalFileExportService(channel: channel);
    final bytes = Uint8List.fromList([1, 2, 3]);

    final result = await service.saveImageToGallery(
      fileName: 'page-01.jpg',
      mimeType: 'image/jpeg',
      bytes: bytes,
    );

    expect(result, 'content://media/external/images/media/42');
    expect(calls.map((call) => call.method), ['saveImageToGallery']);
    expect(calls.single.arguments, {
      'fileName': 'page-01.jpg',
      'mimeType': 'image/jpeg',
      'bytes': bytes,
    });
  });

  test(
    'opens the directory picker when the user has not granted access yet',
    () async {
      const unconfiguredChannel = MethodChannel(
        'com.asmrclient.asmr_client/external_files_unconfigured_test',
      );
      final unconfiguredCalls = <MethodCall>[];
      final logs = DeveloperLogService();
      messenger.setMockMethodCallHandler(unconfiguredChannel, (call) async {
        unconfiguredCalls.add(call);
        return switch (call.method) {
          'getDirectory' => null,
          'selectDirectory' => 'content://tree/new-folder',
          'writeBytes' => 'content://document/exported',
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(unconfiguredChannel, null),
      );
      final service = ExternalFileExportService(
        channel: unconfiguredChannel,
        developerLogs: logs,
      );

      final result = await service.writeBytes(
        fileName: 'logs.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList([1]),
      );

      expect(result, 'content://document/exported');
      expect(unconfiguredCalls.map((call) => call.method), [
        'getDirectory',
        'selectDirectory',
        'writeBytes',
      ]);
      expect(logs.entries, isNotEmpty);
    },
  );

  test('records directory selection and file export operations', () async {
    final logs = DeveloperLogService();
    final service = ExternalFileExportService(
      channel: channel,
      developerLogs: logs,
    );

    await service.writeBytes(
      fileName: 'logs.txt',
      mimeType: 'text/plain',
      bytes: Uint8List.fromList([1]),
    );

    final messages = logs.entries.map((entry) => entry.message);
    expect(messages.any((message) => message.startsWith('外部文件目录读取完成')), isTrue);
    expect(messages.any((message) => message.startsWith('外部文件写入完成')), isTrue);
  });
}
