import 'package:asmr_client/domain/content_language_filter.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:asmr_client/domain/source_work.dart';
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

  test('ambiguous zh metadata does not match a simplified Chinese filter', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'ambiguous-zh',
      rj: 'RJ001240',
      title: 'Ambiguous Chinese',
      metadataJson: '{"language_editions":["zh"]}',
    );
    final workMetadata = WorkCardMetadata.fromSourceWork(work);

    expect(
      ContentLanguageFilter.matches(choice: 'zh-CN', metadata: workMetadata),
      isTrue,
      reason: 'unknown metadata remains visible instead of being mislabeled',
    );
    expect(workMetadata.currentLanguageLabel, isNull);
    expect(workMetadata.languageLabels, ['中文（简繁未区分）']);
  });
}
