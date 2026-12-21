import 'package:html/parser.dart' as html_parser;

String readableSubtitleText(
  String content, {
  String? contentType,
  String? fileName,
}) {
  final normalized = content.replaceFirst('\uFEFF', '').trim();
  final mime = contentType?.split(';').first.trim().toLowerCase();
  final name = fileName?.toLowerCase() ?? '';
  final isWebVtt =
      mime == 'text/vtt' ||
      name.endsWith('.vtt') ||
      normalized.startsWith('WEBVTT');
  if (!isWebVtt) return normalized;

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
