import 'dart:convert';

import 'package:charset/charset.dart' as charset;
import 'package:html/parser.dart' as html_parser;
import 'package:http_parser/http_parser.dart';

String decodeTextBytes(
  List<int> bytes, {
  String? contentType,
  String? fileName,
}) {
  if (_startsWith(bytes, const [0xef, 0xbb, 0xbf])) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (charset.hasUtf16LeBom(bytes) || charset.hasUtf16BeBom(bytes)) {
    return charset.utf16.decode(bytes);
  }
  if (_looksLikeUtf16Le(bytes)) {
    return (charset.utf16.decoder as charset.Utf16Decoder).decodeUtf16Le(bytes);
  }
  if (_looksLikeUtf16Be(bytes)) {
    return (charset.utf16.decoder as charset.Utf16Decoder).decodeUtf16Be(bytes);
  }

  final label = _charsetLabel(contentType);
  if (label != null) {
    final declared = _decodeDeclared(bytes, label);
    if (declared != null) return declared;
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    final shiftJis = _tryDecode(charset.shiftJis, bytes);
    final gbk = _tryDecode(charset.gbk, bytes);
    if (shiftJis != null && _containsJapaneseKana(shiftJis)) return shiftJis;
    if (gbk != null) return gbk;
    if (shiftJis != null) return shiftJis;
    return utf8.decode(bytes, allowMalformed: true);
  }
}

bool isHtmlText({String? contentType, String? fileName}) {
  final mime = contentType?.split(';').first.trim().toLowerCase();
  if (mime == 'text/html' || mime == 'application/xhtml+xml') return true;
  final lowerName = fileName?.toLowerCase() ?? '';
  return lowerName.endsWith('.html') || lowerName.endsWith('.htm');
}

/// Converts markup to inert text, omitting content from active/embedded nodes.
String sanitizeHtmlToText(String markup) {
  final document = html_parser.parse(markup);
  for (final node in document.querySelectorAll(
    'script, style, iframe, frame, object, embed, svg, math, link, meta, base',
  )) {
    node.remove();
  }
  return (document.body?.text ?? document.documentElement?.text ?? '').trim();
}

String? _charsetLabel(String? contentType) {
  if (contentType == null || contentType.trim().isEmpty) return null;
  try {
    return MediaType.parse(contentType).parameters['charset']?.trim();
  } on FormatException {
    return null;
  }
}

String? _decodeDeclared(List<int> bytes, String label) {
  final normalized = label.toLowerCase().replaceAll('_', '-');
  if (normalized == 'utf-16le') {
    return (charset.utf16.decoder as charset.Utf16Decoder).decodeUtf16Le(
      bytes,
      0,
      bytes.length,
    );
  }
  if (normalized == 'utf-16be') {
    return (charset.utf16.decoder as charset.Utf16Decoder).decodeUtf16Be(
      bytes,
      0,
      bytes.length,
    );
  }
  final encoding = charset.Charset.getByName(label);
  if (encoding == null) return null;
  try {
    return encoding.decode(bytes);
  } on Object {
    return null;
  }
}

String? _tryDecode(Encoding encoding, List<int> bytes) {
  try {
    return encoding.decode(bytes);
  } on Object {
    return null;
  }
}

bool _looksLikeUtf16Le(List<int> bytes) {
  if (bytes.length < 4 || bytes.length.isOdd) return false;
  var oddNulls = 0;
  var evenNulls = 0;
  for (var index = 0; index < bytes.length; index++) {
    if (bytes[index] != 0) continue;
    if (index.isOdd) {
      oddNulls++;
    } else {
      evenNulls++;
    }
  }
  return oddNulls >= bytes.length ~/ 8 && oddNulls > evenNulls * 2;
}

bool _looksLikeUtf16Be(List<int> bytes) {
  if (bytes.length < 4 || bytes.length.isOdd) return false;
  var oddNulls = 0;
  var evenNulls = 0;
  for (var index = 0; index < bytes.length; index++) {
    if (bytes[index] != 0) continue;
    if (index.isOdd) {
      oddNulls++;
    } else {
      evenNulls++;
    }
  }
  return evenNulls >= bytes.length ~/ 8 && evenNulls > oddNulls * 2;
}

bool _containsJapaneseKana(String value) =>
    RegExp(r'[\u3040-\u30ff\u31f0-\u31ff\uff61-\uff9f]').hasMatch(value);

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var index = 0; index < prefix.length; index++) {
    if (bytes[index] != prefix[index]) return false;
  }
  return true;
}
