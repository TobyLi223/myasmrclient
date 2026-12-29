import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:asmr_client/app/developer_log.dart';
import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/data/local/disk_image_cache.dart';
import 'package:asmr_client/features/media/image_ocr_service.dart';
import 'package:asmr_client/features/media/image_viewer_screen.dart';
import 'package:asmr_client/features/media/text_document_viewer_screen.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  const exportChannel = MethodChannel(
    'com.asmrclient.asmr_client/external_files',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final exportCalls = <MethodCall>[];

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('media-viewers-test');
    exportCalls.clear();
    messenger.setMockMethodCallHandler(exportChannel, (call) async {
      exportCalls.add(call);
      return switch (call.method) {
        'getDirectory' => 'content://tree/export-folder',
        'selectDirectory' => 'content://tree/export-folder',
        'copyFile' => 'content://document/exported-media',
        'writeBytes' => 'content://document/exported-text',
        'saveImageToGallery' => 'content://media/external/images/media/42',
        _ => null,
      };
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(exportChannel, null);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  testWidgets('image viewer keeps zoom gestures without toolbar zoom buttons', (
    tester,
  ) async {
    final imageCache = _ExistingFileImageCache(
      File('${directory.path}${Platform.pathSeparator}missing.png'),
    );
    const track = TrackNode(
      trackKey: 'image',
      parentKey: null,
      title: 'Page 1',
      type: 'image',
      streamUrl: 'https://media.example/page.jpg',
      sortOrder: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ImageViewerScreen(track: track, imageCache: imageCache),
      ),
    );
    await tester.pump();

    final viewerFinder = find.byType(InteractiveViewer);
    expect(viewerFinder, findsOneWidget);
    var viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1);

    expect(find.byTooltip('放大'), findsNothing);
    expect(find.byTooltip('缩小'), findsNothing);
    expect(find.byTooltip('重置缩放'), findsNothing);
    expect(find.byTooltip('翻译图片文字'), findsOneWidget);
    expect(find.byTooltip('导出图片'), findsOneWidget);

    final imageArea = tester.getRect(viewerFinder);
    await tester.tapAt(imageArea.center);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(imageArea.center);
    await tester.pump(const Duration(milliseconds: 400));
    viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2.5);

    await tester.tapAt(imageArea.center);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(imageArea.center);
    await tester.pump(const Duration(milliseconds: 400));
    viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('image text translation overlays OCR lines and can be toggled', (
    tester,
  ) async {
    final imageFile = File('assets/cover_placeholder_thumb.jpg');
    final imageCache = _ExistingFileImageCache(imageFile);
    final provider = _CountingTranslationProvider();
    final translations = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => provider,
    );
    const track = TrackNode(
      trackKey: 'image-translate',
      parentKey: null,
      title: 'Page 1',
      type: 'image',
      streamUrl: 'https://media.example/page.jpg',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: translations,
          child: ImageViewerScreen(
            track: track,
            imageCache: imageCache,
            imageOcr: _FakeImageOcrService([
              const ImageOcrBlock(
                text: '日本語',
                left: 0,
                top: 0,
                right: 1,
                bottom: 1,
              ),
              const ImageOcrBlock(
                text: '日本語',
                left: 0,
                top: 0,
                right: 1,
                bottom: 1,
              ),
            ]),
            imageSizeResolver: (_) async => const Size(1, 1),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('翻译图片文字'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(provider.requests, ['日本語']);
    expect(find.text('译文：日本語'), findsNWidgets(2));

    await tester.tap(find.byTooltip('显示原图文字'));
    await tester.pump();
    expect(find.text('译文：日本語'), findsNothing);
    await tester.tap(find.byTooltip('显示图片译文'));
    await tester.pump();
    expect(find.text('译文：日本語'), findsNWidgets(2));
  });

  testWidgets('text documents load and display selectable content', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.url.path, '/readme.txt');
      expect(request.headers['authorization'], 'Bearer sample-token');
      return http.Response.bytes(utf8.encode('日本語の説明文'), 200);
    });
    const track = TrackNode(
      trackKey: 'readme',
      parentKey: null,
      title: '説明',
      type: 'text/plain',
      streamUrl: 'https://media.example/readme.txt',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TextDocumentViewerScreen(
          track: track,
          client: client,
          headers: const {'authorization': 'Bearer sample-token'},
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('日本語の説明文'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);
    client.close();
  });

  testWidgets('text document redirect drops source Referer across origins', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.host == 'v.weeab0o.xyz') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://cdn.example.test/readme.txt'},
        );
      }
      return http.Response('redirected text', 200);
    });
    const track = TrackNode(
      trackKey: 'readme-redirect',
      parentKey: null,
      title: '説明',
      type: 'text/plain',
      streamUrl: 'https://v.weeab0o.xyz/readme.txt',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TextDocumentViewerScreen(
          track: track,
          client: client,
          sourceKey: 'japanese-asmr',
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));

    expect(requests, hasLength(2));
    expect(requests.first.headers['referer'], 'https://japaneseasmr.com/');
    expect(requests.last.headers.containsKey('referer'), isFalse);
    expect(requests.last.url.host, 'cdn.example.test');
    client.close();
  });

  testWidgets(
    'text documents export the visible text to the selected directory',
    (tester) async {
      final client = MockClient(
        (_) async => http.Response.bytes(utf8.encode('日本語の説明文'), 200),
      );
      const track = TrackNode(
        trackKey: 'readme-export',
        parentKey: null,
        title: '説明.txt',
        type: 'text/plain',
        streamUrl: 'https://media.example/readme.txt',
        sortOrder: 0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TextDocumentViewerScreen(track: track, client: client),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));

      await tester.tap(find.byKey(const ValueKey('text-export-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导出当前文本'));
      await tester.pumpAndSettle();

      final write = exportCalls.singleWhere(
        (call) => call.method == 'writeBytes',
      );
      expect(write.arguments['fileName'], 'readme.txt');
      expect(
        utf8.decode((write.arguments['bytes'] as Uint8List).toList()),
        '日本語の説明文',
      );
      client.close();
    },
  );

  testWidgets('text documents can be translated and restored without reload', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response.bytes(utf8.encode('日本語の説明文'), 200);
    });
    final translations = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => _PrefixTranslationProvider(),
    );
    const track = TrackNode(
      trackKey: 'readme-translate',
      parentKey: null,
      title: '説明',
      type: 'text/plain',
      streamUrl: 'https://media.example/readme.txt',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: translations,
          child: TextDocumentViewerScreen(track: track, client: client),
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(find.text('日本語の説明文'), findsOneWidget);
    expect(requests, 1);

    await tester.tap(find.byTooltip('翻译文本'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('译文：日本語の説明文'), findsOneWidget);
    expect(requests, 1);

    await tester.tap(find.byTooltip('显示原文'));
    await tester.pump();
    expect(find.text('日本語の説明文'), findsOneWidget);
    expect(find.text('译文：日本語の説明文'), findsNothing);
    expect(requests, 1);
    client.close();
  });

  testWidgets('text translation failure keeps the original document visible', (
    tester,
  ) async {
    final client = MockClient(
      (_) async => http.Response.bytes(utf8.encode('原文'), 200),
    );
    final translations = TranslationService(
      settingsReader: () => const AppSettings(),
      credentials: TranslationCredentialStore(),
      providerFactory: (_) async => _FailingTranslationProvider(),
    );
    const track = TrackNode(
      trackKey: 'readme-translate-failure',
      parentKey: null,
      title: '説明',
      type: 'text/plain',
      streamUrl: 'https://media.example/readme.txt',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: translations,
          child: TextDocumentViewerScreen(track: track, client: client),
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(find.text('原文'), findsOneWidget);

    await tester.tap(find.byTooltip('翻译文本'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('原文'), findsOneWidget);
    expect(find.textContaining('翻译失败：测试翻译失败'), findsOneWidget);
    client.close();
  });

  testWidgets('failed text document can be retried', (tester) async {
    var requests = 0;
    final logs = DeveloperLogService();
    addTearDown(logs.dispose);
    final client = MockClient((_) async {
      requests++;
      return requests == 1
          ? http.Response('unavailable', 503)
          : http.Response('loaded after retry', 200);
    });
    const track = TrackNode(
      trackKey: 'retry-doc',
      parentKey: null,
      title: 'retry.txt',
      type: 'text/plain',
      streamUrl: 'https://media.example/retry.txt',
      sortOrder: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TextDocumentViewerScreen(
          track: track,
          client: client,
          developerLogs: logs,
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(find.text('重新加载'), findsOneWidget);

    await tester.tap(find.text('重新加载'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pump();
    await tester.pump();

    expect(requests, 2);
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data),
      contains('loaded after retry'),
    );
    expect(
      logs.entries.map((entry) => entry.message).join('\n'),
      allOf(contains('文档预览加载失败'), contains('文档预览加载完成')),
    );
    client.close();
  });

  testWidgets('text document shows a retryable timeout message', (
    tester,
  ) async {
    final client = _HangingHttpClient();
    const track = TrackNode(
      trackKey: 'slow-doc',
      parentKey: null,
      title: 'slow.txt',
      type: 'text/plain',
      streamUrl: 'https://media.example/slow.txt',
      sortOrder: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TextDocumentViewerScreen(
          track: track,
          client: client,
          connectSendTimeout: const Duration(milliseconds: 5),
          receiveTimeout: const Duration(milliseconds: 5),
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('文档加载超时，请检查网络后重试'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    client.close();
  });
}

class _ExistingFileImageCache extends DiskImageCache {
  _ExistingFileImageCache(this.file)
    : super(
        directory: Directory(file.parent.path),
        client: MockClient((_) async => http.Response('', 500)),
      );

  final File file;

  @override
  Future<File> getFile(
    Uri uri, {
    String? sourceKey,
    Map<String, String> headers = const {},
  }) async => file;
}

class _HangingHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

class _PrefixTranslationProvider implements TranslationProvider {
  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async => '译文：$text';
}

class _FailingTranslationProvider implements TranslationProvider {
  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    throw const TranslationProviderException('测试翻译失败');
  }
}

class _CountingTranslationProvider implements TranslationProvider {
  final requests = <String>[];

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    requests.add(text);
    return '译文：$text';
  }
}

class _FakeImageOcrService extends ImageOcrService {
  _FakeImageOcrService(this.blocks);

  final List<ImageOcrBlock> blocks;

  @override
  Future<ImageOcrStatus> status() async =>
      const ImageOcrStatus(supported: true, available: true);

  @override
  Future<List<ImageOcrBlock>> recognize(File image) async => blocks;
}
