import 'package:asmr_client/domain/translation_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the default provider preserves text without network activity',
    () async {
      const provider = IdentityTranslationProvider();

      expect(
        await provider.translate(
          '夜の静けさ',
          sourceLanguage: 'ja',
          targetLanguage: 'zh',
        ),
        '夜の静けさ',
      );
    },
  );
}
