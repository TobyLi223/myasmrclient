import 'dart:convert';

import 'card_tag_category.dart';
import 'media_kind.dart';
import 'source_work.dart';

class WorkCardMetadata {
  const WorkCardMetadata(
    this._values, {
    this.languages = const [],
    this.voiceActors = const [],
    this.isTranslation = false,
    this.averageRatingRaw,
  });

  final Map<CardTagCategory, String> _values;
  final List<WorkLanguageEdition> languages;
  final List<String> voiceActors;
  final bool isTranslation;
  final double? averageRatingRaw;

  String? valueFor(CardTagCategory category) => _values[category];
  List<String> get languageLabels =>
      languages.map((edition) => edition.label).toSet().toList();
  List<String> get compactLanguageLabels => languages
      .map((edition) => edition.compactLabel)
      .whereType<String>()
      .toSet()
      .toList(growable: false);

  factory WorkCardMetadata.fromSourceWork(SourceWork work) {
    final raw = _decode(work.metadataJson);
    final isEara = work.sourceKey == 'eara';
    final classifications = isEara
        ? _uniqueLabels([
            raw['rating'] ?? raw['ratingCategory'] ?? raw['rating_category'],
            raw['request'] ?? raw['requestType'] ?? raw['request_type'],
          ])
        : _uniqueLabels([
            raw['categories'] ??
                raw['category'] ??
                raw['classification'] ??
                raw['classifications'],
          ]);
    final circle = _first(
      raw,
      isEara
          ? const ['circle', 'circle_name', 'circleName']
          : const ['circle', 'circle_name', 'circleName', 'maker', 'brand'],
    );
    final voices = _first(
      raw,
      isEara
          ? const ['cvs']
          : const ['vas', 'cv', 'voiceActors', 'voice_actors'],
    );
    final rawLanguages = isEara
        ? null
        : _first(raw, const [
            'language_editions',
            'languageEditions',
            'languages',
            'language',
          ]);
    final otherLanguageEditions = isEara
        ? null
        : _first(raw, const [
            'other_language_editions_in_db',
            'otherLanguageEditionsInDb',
            'other_language_editions',
            'otherLanguageEditions',
          ]);
    final translation = isEara
        ? null
        : raw['translation_info'] ??
              raw['translationInfo'] ??
              raw['is_translation'] ??
              raw['isTranslation'];
    final translated = _isTranslation(translation);
    final languages = _languageEditions(
      rawLanguages,
      otherLanguageEditions,
      translation,
      work.title,
      currentLanguage: _currentLanguageCode(raw, translation),
    );
    final subtitle = isEara
        ? null
        : _first(raw, const [
            'subtitle',
            'has_subtitle',
            'hasSubtitle',
            'subtitles',
          ]);
    final ageCategory = _first(
      raw,
      isEara
          ? const ['ageCategoryString', 'age_category_string']
          : const ['age_category_string', 'ageCategoryString'],
    );
    final releaseDate = _first(
      raw,
      isEara
          ? const [
              'releaseDate',
              'publishedAt',
              'published_at',
              'date',
              'published',
            ]
          : const [
              'releaseDate',
              'release_date',
              'release',
              'publishedAt',
              'published_at',
              'date',
              'published',
            ],
    );
    final nsfw = isEara
        ? null
        : _first(raw, const ['nsfw', 'age_rating', 'ageRating']);
    final allAges = _first(raw, const ['allAges', 'all_ages']);
    final price = isEara
        ? null
        : _first(raw, const ['price', 'work_price', 'workPrice']);
    final downloads = isEara
        ? null
        : _first(raw, const [
            'dl_count',
            'download_count',
            'downloadCount',
            'sales',
          ]);
    final rating = isEara
        ? null
        : _first(raw, const [
            'rate_average_2dp',
            'rate_average',
            'rating_average',
          ]);
    final reviewCount = isEara
        ? null
        : _first(raw, const [
            'review_count',
            'reviewCount',
            'rating_count',
            'ratingCount',
          ]);
    final userRating = isEara
        ? null
        : _first(raw, const ['userRating', 'user_rating']);

    final effectiveDuration = work.duration ?? _audioDurationFromTracks(work);
    final multilingual = _join([
      languages.map((edition) => edition.label).toSet().join(' · '),
      if (translated) '翻译版',
    ]);
    final voiceActorNames = _namesList(voices);
    final rawRating = _numberValue(rating);
    final priceLabel = _isNonZero(price) ? _priceLabel(price) : null;
    final reviewCountLabel = _isNonZero(reviewCount)
        ? _numberLabel(reviewCount)
        : null;
    final userRatingLabel = _isNonZero(userRating)
        ? _numberLabel(userRating)
        : null;
    final displayRating = rawRating == null
        ? null
        : _displayRating(
            rawRating,
            languages,
            currentLanguage: _currentLanguageCode(raw, translation),
          );
    final values = <CardTagCategory, String>{
      if (work.tags.isNotEmpty) CardTagCategory.tags: work.tags.join(' · '),
      if (classifications.isNotEmpty)
        CardTagCategory.classification: classifications.join(' · '),
      if (_hasSubtitle(subtitle)) CardTagCategory.subtitle: '有字幕',
      if (ageCategory != null || nsfw != null || allAges != null)
        CardTagCategory.age: _ageLabel(
          ageCategory ?? nsfw ?? (allAges == true ? 'all ages' : 'adult'),
        ),
      if (_dateLabel(releaseDate) != null)
        CardTagCategory.releaseDate: _dateLabel(releaseDate)!,
      if (multilingual.isNotEmpty) CardTagCategory.multilingual: multilingual,
      if (effectiveDuration != null && effectiveDuration > Duration.zero)
        CardTagCategory.duration: _formatDuration(effectiveDuration),
      if (_names(circle).isNotEmpty) CardTagCategory.circle: _names(circle),
      if (_names(voices).isNotEmpty)
        CardTagCategory.voiceActors: _names(voices),
      if (priceLabel case final label?) CardTagCategory.price: label,
      if (downloads != null) CardTagCategory.downloads: _numberLabel(downloads),
      if (displayRating case final label?) CardTagCategory.averageRating: label,
      if (reviewCountLabel case final label?)
        CardTagCategory.reviewCount: label,
      if (userRatingLabel case final label?) CardTagCategory.userRating: label,
    };
    return WorkCardMetadata(
      values,
      languages: languages,
      voiceActors: voiceActorNames,
      isTranslation: translated,
      averageRatingRaw: rawRating,
    );
  }

  static List<WorkLanguageEdition> _languageEditions(
    dynamic languages,
    dynamic otherEditions,
    dynamic translation,
    String currentTitle, {
    String? currentLanguage,
  }) {
    final result = <WorkLanguageEdition>[];
    final seen = <String>{};

    void add(dynamic raw, {String? fallbackTitle}) {
      final code = _languageCode(raw);
      if (code == null) return;
      final title = _languageTitle(raw) ?? fallbackTitle;
      final workId = _languageWorkId(raw);
      final key = '${code.toLowerCase()}\u0000${title ?? ''}';
      if (!seen.add(key)) return;
      result.add(
        WorkLanguageEdition(
          code: code,
          label: _languageLabel(code),
          title: title,
          workId: workId,
        ),
      );
    }

    for (final language in _entries(languages)) {
      add(language);
    }
    for (final edition in _entries(otherEditions)) {
      add(edition);
    }

    if (translation is Map) {
      add(
        translation,
        fallbackTitle: _isTranslation(translation) ? currentTitle : null,
      );
    }
    if (currentLanguage == null) return result;
    final normalizedCurrent =
        _canonicalLanguageCode(currentLanguage) ??
        _normalizeLanguage(currentLanguage);
    return result
        .where(
          (edition) =>
              (_canonicalLanguageCode(edition.code) ??
                  _normalizeLanguage(edition.code)) !=
              normalizedCurrent,
        )
        .toList(growable: false);
  }

  static Iterable<dynamic> _entries(dynamic value) {
    if (value is List) return value;
    if (value is Map) {
      final nested = value['items'] ?? value['list'] ?? value['editions'];
      return nested is List ? nested : [value];
    }
    if (value is String && value.trim().isNotEmpty) {
      return value.split(RegExp(r'[,;|/，、；]+'));
    }
    return const [];
  }

  static String? _languageCode(dynamic value) {
    if (value is String || value is num) {
      final code = '$value'.trim();
      return code.isEmpty ? null : code;
    }
    if (value is! Map) return null;
    for (final key in const [
      'lang',
      'language',
      'code',
      'locale',
      'language_code',
      'languageCode',
      'language_name',
      'languageName',
      'label',
      'name',
    ]) {
      final candidate = value[key];
      if (candidate is String || candidate is num) {
        final code = '$candidate'.trim();
        if (code.isNotEmpty) return code;
      }
    }
    return null;
  }

  static String? _languageTitle(dynamic value) {
    if (value is! Map) return null;
    for (final key in const [
      'title',
      'work_title',
      'workTitle',
      'name',
      'display_title',
      'displayTitle',
    ]) {
      final candidate = value[key];
      if (candidate is String && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }
    return null;
  }

  static String? _languageWorkId(dynamic value) {
    if (value is! Map) return null;
    for (final key in const [
      'id',
      'work_id',
      'workId',
      'source_id',
      'sourceId',
      'workno',
      'workNo',
      'rj',
    ]) {
      final candidate = value[key];
      if (candidate is String || candidate is num) {
        final text = '$candidate'.trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  static String? _currentLanguageCode(
    Map<String, dynamic> raw,
    dynamic translation,
  ) {
    final direct = _first(raw, const [
      'language',
      'lang',
      'language_code',
      'languageCode',
      'locale',
    ]);
    final directCode = _languageCode(direct);
    if (directCode != null) return directCode;
    if (translation is Map) {
      return _languageCode(
        translation['lang'] ??
            translation['language'] ??
            translation['code'] ??
            translation['locale'],
      );
    }
    return null;
  }

  static String _normalizeLanguage(String code) =>
      code.trim().toLowerCase().replaceAll('_', '-');

  static String? _canonicalLanguageCode(String code) {
    final normalized = _normalizeLanguage(code);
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
      'zh',
      'zh-cn',
      'zh-hans',
      'zh-sg',
      'zh-hans-cn',
      'zh-hans-sg',
      'chi-hans',
      'cn',
      'chs',
      'simplified',
      'simplified chinese',
      '简',
      '简体',
      '简体中文',
      '简體',
      '简體中文',
    }.contains(normalized)) {
      return 'zh-hans';
    }
    if (const {
      'zh-tw',
      'zh-hk',
      'zh-mo',
      'zh-hant',
      'chi-hant',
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
      return 'zh-hant';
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
    if (const {
      'ko',
      'ko-kr',
      'kor',
      'korean',
      '한국어',
      '韩语',
      '韓語',
      '韩文',
      '韓文',
      '한글',
      '韩',
    }.contains(normalized)) {
      return 'ko';
    }
    return null;
  }

  static String _languageLabel(String code) {
    return switch (_canonicalLanguageCode(code)) {
      'ja' => '日语',
      'zh-hans' => '简体中文',
      'zh-hant' => '繁体中文',
      'en' => '英语',
      'ko' => '韩语',
      _ => code,
    };
  }

  static Map<String, dynamic> _decode(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final decoded = jsonDecode(json);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }

  static dynamic _first(Map<String, dynamic> raw, List<String> keys) {
    for (final key in keys) {
      final value = raw[key];
      if (value != null) return value;
    }
    return null;
  }

  static String _names(dynamic value) {
    if (value == null) return '';
    if (value is List) {
      return value.map(_name).where((name) => name.isNotEmpty).join(', ');
    }
    if (value is Map && (value['items'] is List || value['list'] is List)) {
      return _names(value['items'] ?? value['list']);
    }
    return _name(value);
  }

  static List<String> _namesList(dynamic value) {
    if (value == null) return const [];
    if (value is List) {
      return value
          .map(_name)
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList(growable: false);
    }
    final name = _name(value);
    return name.isEmpty ? const [] : [name];
  }

  static List<String> _uniqueLabels(Iterable<dynamic> values) {
    final labels = <String>[];
    final seen = <String>{};
    void add(dynamic value) {
      if (value == null) return;
      if (value is String) {
        for (final label in value.split(RegExp(r'[,;|，、]'))) {
          final trimmed = label.trim();
          if (trimmed.isNotEmpty && seen.add(trimmed)) labels.add(trimmed);
        }
        return;
      }
      if (value is num) return;
      if (value is List) {
        for (final item in value) {
          add(item);
        }
        return;
      }
      if (value is! Map) return;
      final nested =
          value['items'] ??
          value['list'] ??
          value['categories'] ??
          value['tags'];
      if (nested != null) {
        add(nested);
        return;
      }
      final label = _name(value);
      if (label.isNotEmpty && seen.add(label)) labels.add(label);
    }

    for (final value in values) {
      add(value);
    }
    return labels;
  }

  static String _name(dynamic value) {
    if (value is String || value is num) return '$value'.trim();
    if (value is! Map) return '';
    for (final key in const [
      'name',
      'title',
      'label',
      'value',
      'lang',
      'language',
      'code',
    ]) {
      final candidate = value[key];
      if (candidate is String || candidate is num) {
        final name = '$candidate'.trim();
        if (name.isNotEmpty) return name;
      }
    }
    return '';
  }

  static String _join(Iterable<String> values) =>
      values.where((value) => value.isNotEmpty).join(' · ');

  static bool _isTranslation(dynamic value) {
    if (value is Map) {
      final original = value['is_original'] ?? value['isOriginal'];
      if (original == false || original == 0 || original == 'false') {
        return true;
      }
      final translated =
          value['is_translation'] ??
          value['isTranslation'] ??
          value['translated'];
      return translated == true || translated == 1 || translated == 'true';
    }
    return value == true || value == 1 || value == 'true';
  }

  static bool _hasSubtitle(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value == 1;
    return const ['1', 'true', 'yes'].contains('$value'.toLowerCase());
  }

  static String _ageLabel(dynamic value) {
    final normalized = '$value'.toLowerCase();
    if (value is String && value.trim().isNotEmpty) {
      if (const [
        '全年齢',
        '全年齢対象',
        '全年齢向け',
        '全年龄',
        '全年龄向',
        'all',
        'all ages',
        'all-ages',
      ].contains(normalized)) {
        return '全年龄';
      }
      if (const ['成年向け', '成人向け', 'adult'].contains(normalized)) {
        return '成人向';
      }
      return value.trim();
    }
    if (value == 0 ||
        normalized == '0' ||
        normalized == 'false' ||
        normalized.contains('all')) {
      return '全年龄';
    }
    if (value == true ||
        value == 1 ||
        normalized == '1' ||
        normalized == 'true') {
      return '成人向';
    }
    return normalized;
  }

  static String _priceLabel(dynamic value) {
    if (value is num) return '¥${value.toStringAsFixed(0)}';
    final text = '$value'.trim();
    return text.startsWith('¥') || text.startsWith('￥') ? text : '¥$text';
  }

  static String _numberLabel(dynamic value) {
    if (value is num) return value.toInt().toString();
    return '$value';
  }

  static double? _numberValue(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim());
  }

  static bool _isNonZero(dynamic value) {
    if (value == null) return false;
    if (value is num) return value != 0;
    final parsed = double.tryParse('$value'.trim());
    return parsed == null || parsed != 0;
  }

  static String _displayRating(
    double value,
    List<WorkLanguageEdition> languages, {
    String? currentLanguage,
  }) {
    final normalizedCurrent = currentLanguage == null
        ? null
        : _normalizeLanguage(currentLanguage);
    final isSimplifiedChinese =
        normalizedCurrent == 'zh-hans' ||
        normalizedCurrent == 'chi-hans' ||
        normalizedCurrent == 'zh-cn' ||
        languages.any(
          (edition) =>
              _normalizeLanguage(edition.code) == 'zh-hans' ||
              _normalizeLanguage(edition.code) == 'chi-hans' ||
              _normalizeLanguage(edition.code) == 'zh-cn',
        );
    final display = isSimplifiedChinese && value == 5 ? 4.8 : value;
    final formatted = display
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return formatted.contains('.') ? formatted : '$formatted.0';
  }

  static String? _dateLabel(dynamic value) {
    if (value == null) return null;
    final text = '$value'.trim();
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed != null) {
      final month = parsed.month.toString().padLeft(2, '0');
      final day = parsed.day.toString().padLeft(2, '0');
      return '${parsed.year}-$month-$day';
    }
    return text;
  }

  static String _formatDuration(Duration duration) {
    final minutes = (duration.inSeconds / 60).round().clamp(1, 999999);
    if (minutes < 60) return '${minutes}min';
    return '${(minutes / 60).toStringAsFixed(1)}h';
  }

  static Duration? _audioDurationFromTracks(SourceWork work) {
    var milliseconds = 0;
    for (final track in work.tracks) {
      if (classifyMedia(track) != MediaKind.audio || track.duration == null) {
        continue;
      }
      milliseconds += track.duration!.inMilliseconds;
    }
    return milliseconds == 0 ? null : Duration(milliseconds: milliseconds);
  }
}

class WorkLanguageEdition {
  const WorkLanguageEdition({
    required this.code,
    required this.label,
    this.title,
    this.workId,
  });

  final String code;
  final String label;
  final String? title;
  final String? workId;

  String? get compactLabel => switch (label) {
    '日语' => '日',
    '简体中文' => '简',
    '繁体中文' => '繁',
    '英语' => '英',
    '韩语' => '韩',
    _ => null,
  };
}
