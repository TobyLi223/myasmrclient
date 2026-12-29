import 'package:asmr_client/features/work/japanese_asmr_browser.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.asmrclient.asmr_client/japanese_asmr_browser',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('launches an explicitly approved Japanese ASMR page', () async {
    const approvedPages = [
      'https://japaneseasmr.com',
      'https://japaneseasmr.com/?s=voice+work',
      'https://japaneseasmr.com/tag/voice/page/2/',
      'https://japaneseasmr.com/tag/%E5%A3%B0%E5%84%AA/',
      'https://japaneseasmr.com/category/circle/edition/page/2/',
      'https://japaneseasmr.com/page/3/',
    ];
    for (final page in approvedPages) {
      await openJapaneseAsmrInBrowser(Uri.parse(page));
    }
    expect(calls.map((call) => call.method), everyElement('open'));
    expect(calls, hasLength(approvedPages.length));
    expect(calls[2].arguments, approvedPages[2]);
  });

  test(
    'never dispatches off-site, credential, or media URLs to Android',
    () async {
      for (final url in [
        'http://japaneseasmr.com/123/',
        'https://japaneseasmr.com.evil.example/123/',
        'https://username@japaneseasmr.com/123/',
        'https://japaneseasmr.com:8443/123/',
        'https://japaneseasmr.com/wp-content/file.mp3',
        'https://japaneseasmr.com/wp-login.php',
        'https://japaneseasmr.com/123/?token=private',
        'https://japaneseasmr.com/?page=2',
        'https://japaneseasmr.com/tag/%2fsecret/',
      ]) {
        await expectLater(
          openJapaneseAsmrInBrowser(Uri.parse(url)),
          throwsA(isA<JapaneseAsmrBrowserException>()),
          reason: url,
        );
      }
      expect(calls, isEmpty);
    },
  );

  test('turns an unavailable browser into a safe, typed failure', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(
        code: 'browser_unavailable',
        message: 'A raw platform diagnostic',
      ),
    );

    await expectLater(
      openJapaneseAsmrInBrowser(Uri.parse('https://japaneseasmr.com/')),
      throwsA(
        isA<JapaneseAsmrBrowserException>().having(
          (error) => error.toString(),
          'presentation',
          isNot(contains('A raw platform diagnostic')),
        ),
      ),
    );
  });

  test('runs the in-app challenge verifier and reports completion', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    final verified = await verifyJapaneseAsmrChallenge(
      Uri.parse('https://japaneseasmr.com/153271/'),
    );

    expect(verified, isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'verifyChallenge');
    expect(calls.single.arguments, 'https://japaneseasmr.com/153271/');
  });

  test('does not dispatch an off-site challenge target', () async {
    final verified = await verifyJapaneseAsmrChallenge(
      Uri.parse('https://japaneseasmr.com.evil.example/153271/'),
    );

    expect(verified, isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('an invalid fallback target is not offered for copying', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openJapaneseAsmrPage(
                context,
                Uri.parse('https://outside.example/'),
              ),
              child: const Text('测试打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('测试打开'));
    await tester.pumpAndSettle();
    expect(find.text('复制链接'), findsNothing);
    expect(calls, isEmpty);
  });
}
