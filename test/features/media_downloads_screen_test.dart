import 'package:asmr_client/features/media/external_file_export_service.dart';
import 'package:asmr_client/features/media/media_download_service.dart';
import 'package:asmr_client/features/media/media_downloads_screen.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const downloadsChannel = MethodChannel('test/media_downloads_screen');
  const exportsChannel = MethodChannel('test/media_downloads_screen_exports');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(downloadsChannel, null);
    messenger.setMockMethodCallHandler(exportsChannel, null);
  });

  testWidgets('lists HLS cache separately and only offers export for files', (
    tester,
  ) async {
    final downloadCalls = <MethodCall>[];
    final exportCalls = <MethodCall>[];
    final logs = DeveloperLogService();
    messenger.setMockMethodCallHandler(downloadsChannel, (call) async {
      downloadCalls.add(call);
      if (call.method == 'list') {
        return [
          {
            'id': '1',
            'taskKey': 'eara|1|direct',
            'sourceKey': 'eara',
            'sourceName': 'Eara',
            'sourceId': '1',
            'rj': 'RJ000001',
            'trackKey': 'direct',
            'title': '01.mp3',
            'relativePath': 'Eara/RJ000001/01.mp3',
            'state': 'complete',
            'bytesDownloaded': 4096,
            'totalBytes': 4096,
            'createdAt': 2,
          },
          {
            'id': 'hls-range-id',
            'taskKey': 'eara|1|chapter',
            'sourceKey': 'eara',
            'sourceName': 'Eara',
            'sourceId': '1',
            'rj': 'RJ000001',
            'trackKey': 'chapter',
            'title': '02.m4a',
            'relativePath': 'Eara/RJ000001/02.m4a',
            'kind': 'hls-cache',
            'state': 'complete',
            'bytesDownloaded': 8192,
            'totalBytes': 8192,
            'createdAt': 1,
          },
        ];
      }
      return call.method == 'export' ? 'content://tree/media' : null;
    });
    messenger.setMockMethodCallHandler(exportsChannel, (call) async {
      exportCalls.add(call);
      return call.method == 'getDirectory' ? 'content://tree/export' : null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MediaDownloadsScreen(
          downloads: MediaDownloadService(channel: downloadsChannel),
          exports: ExternalFileExportService(channel: exportsChannel),
          developerLogs: logs,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('01.mp3'), findsOneWidget);
    expect(find.text('02.m4a'), findsOneWidget);
    expect(find.textContaining('已缓存到应用数据 · 仅应用内播放'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.text('导出所选（1）'));
    await tester.pumpAndSettle();

    expect(downloadCalls.map((call) => call.method), ['list', 'export']);
    expect(downloadCalls.last.arguments, {
      'id': '1',
      'directoryUri': 'content://tree/export',
    });
    expect(exportCalls.map((call) => call.method), ['getDirectory']);
    expect(find.text('已导出 1 个文件及对应作品详情'), findsOneWidget);
    expect(
      logs.entries.any((entry) => entry.message.startsWith('下载管理页导出完成')),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('lets a failed download record be deleted', (tester) async {
    final downloadCalls = <MethodCall>[];
    var hasFailedRecord = true;
    messenger.setMockMethodCallHandler(downloadsChannel, (call) async {
      downloadCalls.add(call);
      if (call.method == 'list') {
        return hasFailedRecord
            ? [
                {
                  'id': 'failed-id',
                  'taskKey': 'eara|1|failed-track',
                  'sourceKey': 'eara',
                  'sourceName': 'Eara',
                  'sourceId': '1',
                  'rj': 'RJ000001',
                  'trackKey': 'failed-track',
                  'title': 'failed.m4a',
                  'relativePath': 'Eara/RJ000001/failed.m4a',
                  'state': 'failed',
                  'bytesDownloaded': 0,
                  'totalBytes': -1,
                  'createdAt': 3,
                },
              ]
            : const [];
      }
      if (call.method == 'remove') hasFailedRecord = false;
      return null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MediaDownloadsScreen(
          downloads: MediaDownloadService(channel: downloadsChannel),
          exports: ExternalFileExportService(channel: exportsChannel),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('failed.m4a'), findsOneWidget);
    expect(find.textContaining('下载失败或已取消'), findsOneWidget);
    await tester.tap(find.byTooltip('删除下载文件'));
    await tester.pumpAndSettle();

    expect(downloadCalls.map((call) => call.method), [
      'list',
      'remove',
      'list',
    ]);
    expect(find.text('failed.m4a'), findsNothing);
  });
}
