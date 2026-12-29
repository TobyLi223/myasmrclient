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

  test('removes LRC timestamps and metadata while keeping lyric lines', () {
    const lrc = '''
[ti:Night voice]
[ar:Voice actor]
[00:01.20]First line
[00:02.00][00:03.50]Second line
''';

    expect(
      readableSubtitleText(lrc, fileName: 'track.lrc'),
      'First line\nSecond line',
    );
  });

  test('removes SRT sequence numbers and timestamps', () {
    const srt = '''
1
00:00:01,200 --> 00:00:02,500
<i>Hello &amp; welcome</i>

2
00:00:03,000 --> 00:00:04,000
Take a breath.
''';

    expect(
      readableSubtitleText(srt, fileName: 'track.srt'),
      'Hello & welcome\n\nTake a breath.',
    );
  });

  test('extracts dialogue from ASS subtitles', () {
    const ass = '''
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.20,0:00:02.00,Default,,0,0,0,,First line\\NSecond line
''';

    expect(
      readableSubtitleText(ass, fileName: 'track.ass'),
      'First line\nSecond line',
    );
  });

  test('removes SBV cue timing but preserves cue text', () {
    const sbv = '''
0:00:01.000,0:00:02.500
First cue

0:00:03.000,0:00:04.000
Second cue
''';

    expect(
      readableSubtitleText(sbv, fileName: 'track.sbv'),
      'First cue\n\nSecond cue',
    );
  });

  test('removes MicroDVD frame markers and subtitle styles', () {
    const microDvd = '''
{25}{50}{y:i}First cue
{51}{75}Second|line
''';

    expect(
      readableSubtitleText(microDvd, fileName: 'track.sub'),
      'First cue\nSecond\nline',
    );
  });
}
