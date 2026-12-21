import 'dart:async';

import 'package:asmr_client/app/route_names.dart';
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

  testWidgets('primary pages can be switched by horizontal swipe', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await tester.pumpAndSettle();

    final pages = find.byKey(const ValueKey('main-shell-pages'));
    await tester.drag(pages, const Offset(-520, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(find.text('还没有收藏的作品'), findsOneWidget);

    await tester.drag(pages, const Offset(-520, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );

    await tester.drag(pages, const Offset(520, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
  });

  testWidgets('removed settings options are absent', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await tester.tap(find.byKey(const ValueKey('navigation-设置')));
    await tester.pumpAndSettle();

    expect(find.text('列表式作品卡片'), findsNothing);
    expect(find.text('播放器样式'), findsNothing);
    expect(find.text('搜索字幕内容'), findsNothing);
    expect(find.text('本地字幕包'), findsNothing);
  });

  testWidgets(
    'dock icons share one vertical alignment in every selected state',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: MainShell()));

      final dock = find.byKey(const ValueKey('navigation-dock'));
      void expectIconsAligned(List<IconData> icons) {
        final dockTop = tester.getTopLeft(dock).dy;
        final centerYs = [
          for (final iconData in icons)
            tester
                .getRect(
                  find.descendant(of: dock, matching: find.byIcon(iconData)),
                )
                .center
                .dy,
        ];
        expect(centerYs[0], closeTo(centerYs[1], 2));
        expect(centerYs[1], closeTo(centerYs[2], 2));
        expect(centerYs.first, greaterThanOrEqualTo(dockTop + 25));
      }

      expectIconsAligned([
        Icons.library_music,
        Icons.bookmark_border,
        Icons.settings_outlined,
      ]);

      for (final entry in [
        ('navigation-收藏', Icons.library_music_outlined, Icons.bookmark),
        ('navigation-设置', Icons.library_music_outlined, Icons.settings),
      ]) {
        await tester.tap(find.byKey(ValueKey(entry.$1)));
        await tester.pumpAndSettle();
        expectIconsAligned([
          entry.$2,
          entry.$1 == 'navigation-收藏' ? Icons.bookmark : Icons.bookmark_border,
          entry.$1 == 'navigation-设置'
              ? Icons.settings
              : Icons.settings_outlined,
        ]);
      }
    },
  );

  testWidgets('navigation dock collapses while a work detail route is open', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await tester.pumpAndSettle();

    final contentNavigator = tester.state<NavigatorState>(
      find.byType(Navigator).last,
    );
    unawaited(
      contentNavigator.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: workDetailRouteName),
          builder: (_) => const Scaffold(body: Text('Work detail')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dock = find.byKey(const ValueKey('navigation-dock'));
    expect(tester.getSize(dock).height, 0);

    contentNavigator.pop();
    await tester.pumpAndSettle();
    expect(tester.getSize(dock).height, greaterThan(0));
  });
}
