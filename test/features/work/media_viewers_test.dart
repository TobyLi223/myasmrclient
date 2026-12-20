import 'dart:convert';

import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/features/media/image_viewer_screen.dart';
import 'package:asmr_client/features/media/text_document_viewer_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('image viewer supports zoom controls and reset', (tester) async {
    const track = TrackNode(
      trackKey: 'image',
      parentKey: null,
      title: 'Page 1',
      type: 'image',
      streamUrl: 'https://media.example/page.jpg',
      sortOrder: 0,
    );
    await tester.pumpWidget(
      const MaterialApp(home: ImageViewerScreen(track: track)),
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
    await tester.pumpAndSettle();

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
    await tester.pumpAndSettle();
    expect(find.text('重新加载'), findsOneWidget);

    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 10));

    expect(find.text('loaded after retry'), findsOneWidget);
    expect(requests, 2);
    client.close();
  });
}
