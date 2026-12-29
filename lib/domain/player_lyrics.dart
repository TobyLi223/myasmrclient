import 'package:html/parser.dart' as html_parser;

class SubtitleCue {
  const SubtitleCue({required this.position, required this.text});

  final Duration position;
  final String text;
}

List<SubtitleCue> parseTimedSubtitleCues(
  String content, {
  String? contentType,
  String? fileName,
}) {
  final normalized = content
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  if (normalized.isEmpty) return const [];

  final mime = contentType?.split(';').first.trim().toLowerCase();
  final name = fileName?.toLowerCase() ?? '';
  final firstLine = normalized.split('\n').first.trim();
  if (name.endsWith('.lrc') ||
      const {'text/x-lrc', 'application/x-lrc'}.contains(mime) ||
      RegExp(r'^\[(?:\d{1,2}:)?\d{1,2}:\d{2}[.:]\d+\]').hasMatch(firstLine)) {
    return _parseLrc(normalized);
  }
  if (mime == 'text/vtt' ||
      name.endsWith('.vtt') ||
      firstLine.startsWith('WEBVTT')) {
    return _parseArrowCues(normalized, skipVttHeader: true);
  }
  if (name.endsWith('.srt') ||
      const {
        'application/x-subrip',
        'application/srt',
        'text/srt',
      }.contains(mime) ||
      normalized.contains('-->')) {
    return _parseArrowCues(normalized);
  }
  if (name.endsWith('.sbv')) return _parseSbv(normalized);
  return const [];
}

List<SubtitleCue> _parseLrc(String content) {
  final timestamp = RegExp(
    r'\[(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  final cues = <SubtitleCue>[];
  for (final line in content.split('\n')) {
    final matches = timestamp.allMatches(line).toList();
    if (matches.isEmpty) continue;
    final text = _cleanText(line.replaceAll(timestamp, ''));
    if (text.isEmpty) continue;
    for (final match in matches) {
      cues.add(
        SubtitleCue(
          position: _durationFromParts(
            match.group(1),
            match.group(2),
            match.group(3),
            match.group(4),
          ),
          text: text,
        ),
      );
    }
  }
  cues.sort((a, b) => a.position.compareTo(b.position));
  return List.unmodifiable(cues);
}

List<SubtitleCue> _parseArrowCues(
  String content, {
  bool skipVttHeader = false,
}) {
  final cues = <SubtitleCue>[];
  for (final block in content.split(RegExp(r'\n\s*\n'))) {
    final lines = block.split('\n');
    if (skipVttHeader &&
        lines.isNotEmpty &&
        lines.first.trim().startsWith('WEBVTT')) {
      continue;
    }
    final timingIndex = lines.indexWhere((line) => line.contains('-->'));
    if (timingIndex < 0) continue;
    final timing = lines[timingIndex].split('-->');
    if (timing.length != 2) continue;
    final start = _parseClock(timing.first.trim());
    if (start == null) continue;
    final text = _cleanText(lines.skip(timingIndex + 1).join('\n'));
    if (text.isEmpty) continue;
    cues.add(SubtitleCue(position: start, text: text));
  }
  return List.unmodifiable(cues);
}

List<SubtitleCue> _parseSbv(String content) {
  final cues = <SubtitleCue>[];
  for (final block in content.split(RegExp(r'\n\s*\n'))) {
    final lines = block.split('\n');
    if (lines.isEmpty) continue;
    final times = lines.first.split(',');
    if (times.length != 2) continue;
    final start = _parseClock(times.first.trim());
    if (start == null) continue;
    final text = _cleanText(lines.skip(1).join('\n'));
    if (text.isNotEmpty) cues.add(SubtitleCue(position: start, text: text));
  }
  return List.unmodifiable(cues);
}

Duration? _parseClock(String value) {
  final match = RegExp(r'^(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?:[.,](\d{1,3}))?$')
      .firstMatch(value);
  if (match == null) return null;
  return _durationFromParts(
    match.group(1),
    match.group(2),
    match.group(3),
    match.group(4),
  );
}

Duration _durationFromParts(
  String? hours,
  String? minutes,
  String? seconds,
  String? fraction,
) {
  final fractionalMilliseconds = fraction == null
      ? 0
      : int.parse(fraction.padRight(3, '0').substring(0, 3));
  return Duration(
    hours: int.tryParse(hours ?? '') ?? 0,
    minutes: int.parse(minutes ?? '0'),
    seconds: int.parse(seconds ?? '0'),
    milliseconds: fractionalMilliseconds,
  );
}

String _cleanText(String text) {
  final withoutTags = text.replaceAll(RegExp(r'<[^>]*>'), '');
  return html_parser.parseFragment(withoutTags).text?.trim() ?? '';
}
