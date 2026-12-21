import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/data/local/disk_image_cache.dart';
import 'package:asmr_client/features/media/image_viewer_screen.dart';
import 'package:asmr_client/features/media/text_document_viewer_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('media-viewers-test');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  testWidgets('image viewer supports zoom controls and reset', (tester) async {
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

    await tester.tap(find.byTooltip('放大'));
    await tester.pump();
    viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1.25);

    await tester.tap(find.byTooltip('重置缩放'));
    await tester.pump();
    viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1);
    await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('failed text document can be retried', (tester) async {
    var requests = 0;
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
        home: TextDocumentViewerScreen(track: track, client: client),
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
