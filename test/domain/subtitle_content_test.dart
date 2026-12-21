import 'package:asmr_client/domain/subtitle_content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shows WebVTT cue text without headers or timecodes', () {
    const webVtt = '''
WEBVTT
Kind: captions
Language: ja

intro
00:00:01.000 --> 00:00:02.500 align:start
<v Narrator>Hello &amp; welcome</v>

00:00:03.000 --> 00:00:04.000
<c.voice>Take a breath.</c>
''';

    expect(
      readableSubtitleText(webVtt, contentType: 'text/vtt; charset=utf-8'),
      'Hello & welcome\n\nTake a breath.',
    );
  });

  test('keeps plain TXT subtitle content intact', () {
    expect(
      readableSubtitleText(
        '  First line\nSecond line  ',
        fileName: 'caption.txt',
      ),
      'First line\nSecond line',
    );
  });
}
