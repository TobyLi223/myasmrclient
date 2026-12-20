import 'package:asmr_client/domain/content_language_filter.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  WorkCardMetadata metadata(String code) => WorkCardMetadata(
    const {},
    languages: [WorkLanguageEdition(code: code, label: code)],
  );

  test('matches language aliases to persisted choices', () {
    expect(
      ContentLanguageFilter.matches(choice: 'ja', metadata: metadata('ja-JP')),
      isTrue,
    );
    expect(
      ContentLanguageFilter.matches(
        choice: 'zh-CN',
        metadata: metadata('zh-Hans'),
      ),
      isTrue,
    );
    expect(
      ContentLanguageFilter.matches(
        choice: 'zh-TW',
        metadata: metadata('zh-Hant-HK'),
      ),
      isTrue,
    );
    expect(
      ContentLanguageFilter.matches(choice: 'en', metadata: metadata('eng')),
      isTrue,
    );
  });

  test('all and unsupported metadata remain visible', () {
    expect(
      ContentLanguageFilter.matches(choice: 'all', metadata: metadata('en')),
      isTrue,
    );
    expect(
      ContentLanguageFilter.matches(
        choice: 'ja',
        metadata: const WorkCardMetadata({}, languages: []),
      ),
      isTrue,
    );
    expect(
      ContentLanguageFilter.matches(
        choice: 'ja',
        metadata: metadata('provider-language-x'),
      ),
      isTrue,
    );
  });

  test('recognized editions must match the selected language', () {
    expect(
      ContentLanguageFilter.matches(choice: 'ja', metadata: metadata('en')),
      isFalse,
    );
  });
}
