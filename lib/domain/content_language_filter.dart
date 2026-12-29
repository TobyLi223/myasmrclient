import 'work_card_metadata.dart';

/// Matches a persisted home content-language choice against work metadata.
///
/// Metadata with no recognized language remains visible so incomplete or
/// provider-specific language codes do not accidentally hide a work.
class ContentLanguageFilter {
  const ContentLanguageFilter._();

  static bool matches({
    required String choice,
    required WorkCardMetadata metadata,
  }) {
    final selected = _canonical(choice);
    if (selected == null || selected == 'all') return true;

    final reportedLanguages = metadata.contentLanguages.isNotEmpty
        ? metadata.contentLanguages
        : [
            if (metadata.currentLanguage != null) metadata.currentLanguage!,
            ...metadata.languages.map((edition) => edition.code),
          ];
    final recognized = reportedLanguages
        .map(_canonical)
        .whereType<String>()
        .where((language) => language != 'all')
        .toSet();
    final hasUnrecognized = reportedLanguages.any(
      (language) => _canonical(language) == null,
    );
    return recognized.isEmpty ||
        recognized.contains(selected) ||
        hasUnrecognized;
  }

  static String? _canonical(String value) {
    final normalized = value.trim().toLowerCase().replaceAll('_', '-');
    if (const {
      'ja',
      'ja-jp',
      'jp',
      'jpn',
      'japanese',
      '日本語',
      '日语',
      '日文',
      '日',
    }.contains(normalized)) {
      return 'ja';
    }
    if (const {
      'zh-cn',
      'zh-hans',
      'zh-sg',
      'zh-hans-cn',
      'zh-hans-sg',
      'cn',
      'chs',
      'simplified',
      'simplified chinese',
      '简',
      '简体',
      '简体中文',
    }.contains(normalized)) {
      return 'zh-cn';
    }
    if (const {
      'zh-tw',
      'zh-hk',
      'zh-mo',
      'zh-hant',
      'zh-hant-tw',
      'zh-hant-hk',
      'tw',
      'cht',
      'traditional',
      'traditional chinese',
      '繁',
      '繁体',
      '繁體',
      '繁体中文',
      '繁體中文',
    }.contains(normalized)) {
      return 'zh-tw';
    }
    if (const {
      'en',
      'en-us',
      'en-gb',
      'eng',
      'english',
      '英语',
      '英文',
      '英',
    }.contains(normalized)) {
      return 'en';
    }
    if (normalized == 'all') return 'all';
    return null;
  }
}
