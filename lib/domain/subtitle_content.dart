import 'package:html/parser.dart' as html_parser;

String readableSubtitleText(
  String content, {
  String? contentType,
  String? fileName,
}) {
  final normalized = content.replaceFirst('\uFEFF', '').trim();
  final mime = contentType?.split(';').first.trim().toLowerCase();
  final name = fileName?.toLowerCase() ?? '';
  if (mime == 'text/vtt' ||
      name.endsWith('.vtt') ||
      normalized.startsWith('WEBVTT')) {
    return _readableWebVtt(normalized);
  }
  if (name.endsWith('.lrc') ||
      const {'text/x-lrc', 'application/x-lrc'}.contains(mime)) {
    return _readableLrc(normalized);
  }
  if (name.endsWith('.srt') ||
      const {
        'application/x-subrip',
        'application/srt',
        'text/srt',
      }.contains(mime)) {
    return _readableSrt(normalized);
  }
  if (name.endsWith('.ass') ||
      name.endsWith('.ssa') ||
      const {'text/x-ass', 'text/x-ssa'}.contains(mime)) {
    return _readableAss(normalized);
  }
  if (name.endsWith('.sbv')) return _readableSbv(normalized);
  if (name.endsWith('.sub')) return _readableMicroDvd(normalized);
  return normalized;
}

String _readableWebVtt(String normalized) {
  final lines = normalized
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final cues = <String>[];
  var currentCue = <String>[];
  var inHeader = lines.isNotEmpty && lines.first.startsWith('WEBVTT');
  var skippingBlock = false;

  void finishCue() {
    if (currentCue.isEmpty) return;
    cues.add(currentCue.join('\n'));
    currentCue = <String>[];
  }

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (inHeader) {
      if (line.isEmpty) inHeader = false;
      continue;
    }
    if (skippingBlock) {
      if (line.isEmpty) skippingBlock = false;
      continue;
    }
    if (line.isEmpty) {
      finishCue();
      continue;
    }
    if (line.startsWith('NOTE') ||
        line == 'STYLE' ||
        line == 'REGION' ||
        line.startsWith('STYLE ') ||
        line.startsWith('REGION ')) {
      finishCue();
      skippingBlock = true;
      continue;
    }
    if (line.contains('-->')) continue;
    if (index + 1 < lines.length && lines[index + 1].contains('-->')) {
      continue;
    }

    final withoutMarkup = line.replaceAll(RegExp(r'<[^>]*>'), '');
    final decoded = html_parser.parseFragment(withoutMarkup).text?.trim() ?? '';
    if (decoded.isNotEmpty) currentCue.add(decoded);
  }
  finishCue();
  return cues.join('\n\n').trim();
}

String _readableLrc(String content) {
  final timestamp = RegExp(r'\[(?:\d{1,2}:)?\d{1,2}:\d{2}(?:[.:]\d+)?\]');
  final metadata = RegExp(
    r'^\s*\[(?:ar|ti|al|by|re|ve|offset|kana|la|length):[^\]]*\]\s*$',
    caseSensitive: false,
  );
  return content
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .where((line) => !metadata.hasMatch(line))
      .map((line) => _cleanCueText(line.replaceAll(timestamp, '')))
      .where((line) => line.isNotEmpty)
      .join('\n')
      .trim();
}

String _readableSrt(String content) {
  final blocks = content
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split(RegExp(r'\n\s*\n'));
  final cues = <String>[];
  for (final block in blocks) {
    final lines = <String>[];
    for (final line in block.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          RegExp(r'^\d+$').hasMatch(trimmed) ||
          trimmed.contains('-->')) {
        continue;
      }
      final text = _cleanCueText(trimmed);
      if (text.isNotEmpty) lines.add(text);
    }
    if (lines.isNotEmpty) cues.add(lines.join('\n'));
  }
  return cues.join('\n\n').trim();
}

String _readableAss(String content) {
  final lines = <String>[];
  for (final line in content.replaceAll('\r\n', '\n').split('\n')) {
    final dialogueIndex = line.toLowerCase().indexOf('dialogue:');
    if (dialogueIndex < 0) continue;
    final dialogue = line.substring(dialogueIndex + 'dialogue:'.length);
    var commaCount = 0;
    var textStart = -1;
    for (var index = 0; index < dialogue.length; index++) {
      if (dialogue.codeUnitAt(index) != 0x2c) continue;
      commaCount++;
      if (commaCount == 9) {
        textStart = index + 1;
        break;
      }
    }
    if (textStart < 0) continue;
    final text = dialogue
        .substring(textStart)
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\h', ' ');
    final cleaned = _cleanCueText(text);
    if (cleaned.isNotEmpty) lines.add(cleaned);
  }
  return lines.join('\n\n').trim();
}

String _readableSbv(String content) {
  final blocks = content
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split(RegExp(r'\n\s*\n'));
  final cues = <String>[];
  final timestamp = RegExp(
    r'^\s*\d{1,2}:\d{2}:\d{2}(?:[.,]\d+)?\s*,\s*\d{1,2}:\d{2}:\d{2}(?:[.,]\d+)?\s*$',
  );
  for (final block in blocks) {
    final lines = block
        .split('\n')
        .where((line) => !timestamp.hasMatch(line))
        .map(_cleanCueText)
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isNotEmpty) cues.add(lines.join('\n'));
  }
  return cues.join('\n\n').trim();
}

String _readableMicroDvd(String content) => content
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .split('\n')
    .map(
      (line) => _cleanCueText(
        line
            .replaceFirst(RegExp(r'^\{\d+\}\{\d+\}'), '')
            .replaceAll(RegExp(r'\{[^}]*\}'), '')
            .replaceAll('|', '\n'),
      ),
    )
    .where((line) => line.isNotEmpty)
    .join('\n')
    .trim();

String _cleanCueText(String text) {
  final withoutMarkup = text.replaceAll(RegExp(r'<[^>]*>'), '');
  return html_parser.parseFragment(withoutMarkup).text?.trim() ?? '';
}
