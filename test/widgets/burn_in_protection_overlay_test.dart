import 'package:asmr_client/widgets/burn_in_protection_overlay.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({
  required bool enabled,
  required bool playing,
  Duration timeout = const Duration(seconds: 60),
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: BurnInProtectionOverlay(
    enabled: enabled,
    isPlaying: playing,
    idleTimeout: timeout,
    child: const Center(child: Text('Player content')),
  ),
);

void main() {
  testWidgets('shows the black overlay after one idle minute of playback', (
    tester,
  ) async {
    await tester.pumpWidget(_app(enabled: true, playing: true));

    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 59));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 1));

    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsOneWidget,
    );
  });

  testWidgets('disables the idle overlay when playback is paused', (
    tester,
  ) async {
    await tester.pumpWidget(_app(enabled: true, playing: false));
    await tester.pump(const Duration(minutes: 2));

    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
  });

  testWidgets('disables the idle overlay when the setting is off', (
    tester,
  ) async {
    await tester.pumpWidget(_app(enabled: false, playing: true));
    await tester.pump(const Duration(minutes: 2));

    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
  });

  testWidgets('touching the overlay hides it and restarts the idle timer', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(enabled: true, playing: true, timeout: const Duration(seconds: 5)),
    );
    await tester.pump(const Duration(seconds: 5));

    final overlay = find.byKey(const ValueKey('burn-in-protection-overlay'));
    expect(overlay, findsOneWidget);

    await tester.tap(overlay);
    await tester.pump();
    expect(overlay, findsNothing);

    await tester.pump(const Duration(seconds: 4));
    expect(overlay, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(overlay, findsOneWidget);
  });

  testWidgets('touching content before timeout restarts the idle timer', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(enabled: true, playing: true, timeout: const Duration(seconds: 5)),
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('Player content'));
    await tester.pump();

    await tester.pump(const Duration(seconds: 4));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsOneWidget,
    );
  });

  testWidgets('pausing playback immediately removes a visible overlay', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(enabled: true, playing: true, timeout: const Duration(seconds: 1)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsOneWidget,
    );

    await tester.pumpWidget(_app(enabled: true, playing: false));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
  });

  testWidgets('does not show the overlay after the app is backgrounded', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(enabled: true, playing: true, timeout: const Duration(seconds: 1)),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 2));

    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
  });

  testWidgets('hides a visible overlay across background and resume', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(enabled: true, playing: true, timeout: const Duration(seconds: 1)),
    );
    await tester.pump(const Duration(seconds: 1));
    final overlay = find.byKey(const ValueKey('burn-in-protection-overlay'));
    expect(overlay, findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    expect(overlay, findsNothing);
  });

  testWidgets('background widget updates cannot reveal the overlay on resume', (
    tester,
  ) async {
    final timeout = ValueNotifier(const Duration(seconds: 1));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<Duration>(
          valueListenable: timeout,
          builder: (_, value, _) => BurnInProtectionOverlay(
            enabled: true,
            isPlaying: true,
            idleTimeout: value,
            child: const Center(child: Text('Player content')),
          ),
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(tester.binding.lifecycleState, AppLifecycleState.paused);
    timeout.value = const Duration(seconds: 2);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(tester.binding.lifecycleState, AppLifecycleState.resumed);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('burn-in-protection-overlay')),
      findsNothing,
    );
  });
}
