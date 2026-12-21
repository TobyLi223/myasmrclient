import 'dart:convert';

import 'package:asmr_client/domain/text_content.dart';
import 'package:charset/charset.dart' as charset;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decodeTextBytes', () {
    test('decodes UTF-8 and UTF-16 BOMs', () {
      const expected = '日本語の本文';
      final utf8Bytes = [0xef, 0xbb, 0xbf, ...utf8.encode(expected)];
      final utf16 = charset.utf16.encoder as charset.Utf16Encoder;

      expect(decodeTextBytes(utf8Bytes), expected);
      expect(decodeTextBytes(utf16.encodeUtf16Le(expected, true)), expected);
      expect(decodeTextBytes(utf16.encodeUtf16Be(expected, true)), expected);
    });

    test('honors Shift-JIS and GBK response charset declarations', () {
      const japanese = '静かな夜です。おやすみなさい。';
      const chinese = '安静的夜晚，祝你晚安。';

      expect(
        decodeTextBytes(
          charset.shiftJis.encode(japanese),
          contentType: 'text/plain; charset=Shift_JIS',
        ),
        japanese,
      );
      expect(
        decodeTextBytes(
          charset.gbk.encode(chinese),
          contentType: 'text/plain; charset=GBK',
        ),
        chinese,
      );
    });

    test('detects common legacy encodings when charset metadata is absent', () {
      const japanese = '静かな夜です。おやすみなさい。';
      const chinese = '安静的夜晚，祝你晚安。';
      final utf16 = charset.utf16.encoder as charset.Utf16Encoder;

      expect(decodeTextBytes(charset.shiftJis.encode(japanese)), japanese);
      expect(decodeTextBytes(charset.gbk.encode(chinese)), chinese);
      expect(
        decodeTextBytes(utf16.encodeUtf16Le('Offline UTF-16')),
        'Offline UTF-16',
      );
    });
  });

  test('renders untrusted HTML as text and removes active content', () {
    final text = sanitizeHtmlToText(
      '<p>Hello</p><script>runSecret()</script>'
      '<iframe src="https://evil.example"></iframe>'
      '<img src=x onerror="runSecret()">',
    );

    expect(text, contains('Hello'));
    expect(text, isNot(contains('runSecret')));
    expect(text, isNot(contains('evil.example')));
  });
}
