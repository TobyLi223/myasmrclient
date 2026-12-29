import 'package:asmr_client/domain/player_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses each LRC timestamp as a seekable lyric cue', () {
    final cues = parseTimedSubtitleCues(
      '[00:01.20]First line\n[00:02.00][00:03.50]Second line',
      fileName: 'track.lrc',
    );

    expect(
      cues.map((cue) => (cue.position.inMilliseconds, cue.text)).toList(),
      [(1200, 'First line'), (2000, 'Second line'), (3500, 'Second line')],
    );
  });

  test(
    'parses WebVTT cue starts while keeping multiline cue text together',
    () {
      final cues = parseTimedSubtitleCues(
        'WEBVTT\n\n00:00:01.250 --> 00:00:03.000\nFirst line\ncontinued\n\n'
        '00:00:04.500 --> 00:00:05.000\nSecond line',
        fileName: 'track.vtt',
      );

      expect(
        cues.map((cue) => (cue.position.inMilliseconds, cue.text)).toList(),
        [(1250, 'First line\ncontinued'), (4500, 'Second line')],
      );
    },
  );

  test('does not invent seek positions for plain text', () {
    expect(
      parseTimedSubtitleCues(
        'A line that starts with a time-like note 00:12\nAnd another line',
        fileName: 'notes.txt',
      ),
      isEmpty,
    );
  });
}
