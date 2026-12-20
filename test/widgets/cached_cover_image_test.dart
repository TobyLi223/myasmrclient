import 'package:asmr_client/widgets/cached_cover_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('cover placeholder uses the caller ratio and bundled artwork', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: CachedCoverImage(url: null, fallbackAspectRatio: 1.3),
          ),
        ),
      ),
    );

    await tester.pump();

    final ratio = tester.widget<AspectRatio>(find.byType(AspectRatio));
    expect(ratio.aspectRatio, 1.3);
    expect(
      find.image(const AssetImage('assets/cover_placeholder_thumb.jpg')),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(AspectRatio)).width, 200);
    expect(
      tester.getSize(find.byType(AspectRatio)).height,
      closeTo(200 / 1.3, 0.01),
    );
    expect(tester.takeException(), isNull);
  });
}
