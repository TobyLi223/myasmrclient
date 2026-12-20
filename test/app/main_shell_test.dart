import 'package:asmr_client/app/main_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('starts on home and keeps the mini-player visible', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));

    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
    expect(find.text('信息流暂不可用'), findsOneWidget);
    expect(find.byKey(const ValueKey('mini-player-slot')), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-主页')), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-收藏')), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-设置')), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-Discover')), findsNothing);
    expect(find.byKey(const ValueKey('navigation-Saved')), findsNothing);
  });

  testWidgets('favorites and settings stay accessible in the Chinese shell', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));

    await tester.tap(find.byKey(const ValueKey('navigation-收藏')));
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏的作品'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('navigation-设置')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('navigation-设置')), findsOneWidget);
    expect(find.byKey(const ValueKey('mini-player-slot')), findsNothing);
  });
}
