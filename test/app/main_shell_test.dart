import 'dart:async';

import 'package:asmr_client/app/route_names.dart';
import 'package:asmr_client/app/main_shell.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('starts on home and keeps the mini-player visible', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));

    expect(
      find.byKey(const ValueKey('navigation-indicator-主页')),
      findsOneWidget,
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
    expect(
      find.byKey(const ValueKey('navigation-indicator-收藏')),
      findsOneWidget,
    );
    expect(find.text('还没有收藏的作品'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('navigation-设置')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('navigation-indicator-设置')),
      findsOneWidget,
    );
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
      find.byKey(const ValueKey('navigation-indicator-收藏')),
      findsOneWidget,
    );
    expect(find.text('还没有收藏的作品'), findsOneWidget);

    await tester.drag(pages, const Offset(-520, 0));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('navigation-indicator-设置')),
      findsOneWidget,
    );

    await tester.drag(pages, const Offset(520, 0));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('navigation-indicator-收藏')),
      findsOneWidget,
    );
  });

  testWidgets('tapping settings never selects an intermediate tab', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('navigation-设置')));
    await tester.pump();
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        find.byKey(const ValueKey('navigation-indicator-设置')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mini-player-slot')), findsNothing);
    }
    expect(
      find.byKey(const ValueKey('settings-list')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('press feedback does not repaint the rest of the shell', (
    tester,
  ) async {
    var shellPaints = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          child: _PaintCounter(
            onPaint: () => shellPaints++,
            child: const MainShell(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    shellPaints = 0;

    final press = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('navigation-主页'))),
    );
    await tester.pump();
    shellPaints = 0;
    await tester.pump(const Duration(milliseconds: 80));
    final pressedPaints = shellPaints;
    await press.up();
    await tester.pumpAndSettle();

    expect(pressedPaints, lessThanOrEqualTo(1));
    expect(shellPaints, lessThanOrEqualTo(1));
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
        final dockRect = tester.getRect(dock);
        final iconRects = [
          for (final iconData in icons)
            tester.getRect(
              find.descendant(of: dock, matching: find.byIcon(iconData)),
            ),
        ];
        final centerYs = iconRects.map((rect) => rect.center.dy).toList();
        final centerXs = iconRects.map((rect) => rect.center.dx).toList();
        for (final rect in iconRects) {
          expect(rect.width, closeTo(24, 0.01));
        }
        expect(centerYs[0], closeTo(centerYs[1], 2));
        expect(centerYs[1], closeTo(centerYs[2], 2));
        for (final centerY in centerYs) {
          expect(centerY, closeTo(dockRect.center.dy, 1));
        }
        expect(centerXs[0], lessThan(centerXs[1]));
        expect(centerXs[1], lessThan(centerXs[2]));
        expect(centerXs[0] + centerXs[2], closeTo(dockRect.center.dx * 2, 1));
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
        final selectedPage = entry.$1 == 'navigation-收藏' ? '收藏' : '设置';
        expect(
          find.byKey(ValueKey('navigation-indicator-$selectedPage')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('navigation-indicator-主页')),
          findsNothing,
        );
      }
    },
  );

  for (final (width, safeBottom, textScale) in [
    (280.0, 0.0, 1.0),
    (320.0, 0.0, 1.0),
    (360.0, 24.0, 1.5),
    (430.0, 34.0, 1.0),
  ]) {
    testWidgets('45 dp dock stays aligned and tappable at $width dp', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: EdgeInsets.only(bottom: safeBottom),
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: const MainShell(),
        ),
      );
      await tester.pumpAndSettle();

      final dock = find.byKey(const ValueKey('navigation-dock'));
      final surface = find.byKey(const ValueKey('navigation-surface'));
      final surfaceRect = tester.getRect(surface);
      expect(surfaceRect.height, closeTo(45, 0.01));
      expect(
        surfaceRect.center.dy,
        closeTo(tester.getRect(dock).center.dy, 0.01),
      );
      expect(surfaceRect.bottom, lessThanOrEqualTo(800 - safeBottom));
      final homeIndicator = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey('navigation-indicator-主页')),
      );
      expect(
        (homeIndicator.decoration! as BoxDecoration).color,
        Theme.of(tester.element(dock)).colorScheme.primary
            .withValues(alpha: 0.56),
      );
      expect(
        (homeIndicator.decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(16),
      );

      for (final (label, iconData) in [
        ('收藏', Icons.bookmark),
        ('设置', Icons.settings),
        ('主页', Icons.library_music),
      ]) {
        final target = find.byKey(ValueKey('navigation-$label'));
        final targetRect = tester.getRect(target);
        expect(targetRect.height, greaterThanOrEqualTo(48));
        expect(targetRect.width, greaterThanOrEqualTo(48));

        // The small visual surface must not trim the larger touch target.
        final touchPoint = Offset(targetRect.center.dx, surfaceRect.bottom + 1);
        expect(targetRect.contains(touchPoint), isTrue);
        await tester.tapAt(touchPoint);
        await tester.pumpAndSettle();

        final selectedCapsule = tester.getRect(
          find.byKey(ValueKey('navigation-indicator-$label')),
        );
        final selectedIcon = tester.getRect(
          find.descendant(of: dock, matching: find.byIcon(iconData)),
        );
        expect(selectedIcon.width, closeTo(24, 0.01));
        expect(selectedIcon.height, closeTo(24, 0.01));
        expect(
          selectedIcon.center.dx,
          closeTo(selectedCapsule.center.dx, 0.01),
        );
        expect(
          selectedIcon.center.dy,
          closeTo(selectedCapsule.center.dy, 0.01),
        );
        expect(selectedCapsule.center.dy, closeTo(surfaceRect.center.dy, 0.01));
        expect(selectedCapsule.height, closeTo(32, 0.01));
        expect(selectedCapsule.width, closeTo(64, 0.01));
        expect(selectedCapsule.top, greaterThan(surfaceRect.top));
        expect(selectedCapsule.bottom, lessThan(surfaceRect.bottom));
        expect(selectedCapsule.left, greaterThan(surfaceRect.left));
        expect(selectedCapsule.right, lessThan(surfaceRect.right));
        final layoutException = tester.takeException();
        expect(layoutException, isNull, reason: '$label: $layoutException');
      }
    });
  }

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

    expect(find.text('Work detail'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Work detail'), findsNothing);
    expect(tester.getSize(dock).height, greaterThan(0));
  });
}

class _PaintCounter extends SingleChildRenderObjectWidget {
  const _PaintCounter({required this.onPaint, required super.child});

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPaintCounter(onPaint);
}

class _RenderPaintCounter extends RenderProxyBox {
  _RenderPaintCounter(this.onPaint);

  final VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    onPaint();
    super.paint(context, offset);
  }
}
