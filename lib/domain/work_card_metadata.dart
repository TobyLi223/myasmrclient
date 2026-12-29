import 'dart:convert';

import 'card_tag_category.dart';
import 'media_kind.dart';
import 'rj_number.dart';
import 'source_work.dart';

Map<CardTagCategory, String> _optionalMetadataValue(
  CardTagCategory category,
  String? value,
) => value == null ? const {} : {category: value};

class WorkCardMetadata {
  const WorkCardMetadata(
    this._values, {
    this.languages = const [],
    this.relatedEditions = const [],
    this.contentLanguages = const [],
    this.circleNames = const [],
    this.voiceActors = const [],
    this.isTranslation = false,
    this.currentLanguage,
    this.averageRatingRaw,
  });

  final Map<CardTagCategory, String> _values;
  final List<WorkLanguageEdition> languages;
  final List<WorkLanguageEdition> relatedEditions;
  final List<String> contentLanguages;
  final List<String> circleNames;
  final List<String> voiceActors;
  final bool isTranslation;
  final String? currentLanguage;
  final double? averageRatingRaw;

  String? valueFor(CardTagCategory category) => _values[category];
  String? get currentLanguageLabel =>
      currentLanguage == null ? null : _languageLabel(currentLanguage!);
  List<String> get languageLabels {
    final labels = <String>[];
    final seen = <String>{};
    final current = currentLanguageLabel;
    if (current != null && seen.add(current)) labels.add(current);
    for (final edition in languages) {
      if (seen.add(edition.label)) labels.add(edition.label);
    }
    return List.unmodifiable(labels);
  }

  List<String> get compactLanguageLabels {
    final labels = <String>[];
    final seen = <String>{};
    for (final edition in languages) {
      final compact = edition.compactLabel;
      if (compact != null && seen.add(compact)) {
        labels.add(compact);
      }
    }
    return List.unmodifiable(labels);
  }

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
    final otherLanguageEditions = _first(raw, const [
      'other_language_editions_in_db',
      'otherLanguageEditionsInDb',
      'other_language_editions',
      'otherLanguageEditions',
    ]);
    final websiteLinkedEditions = raw['other_language_editions_in_db'];
    final translation =
        raw['translation_info'] ??
        raw['translationInfo'] ??
        raw['is_translation'] ??
        raw['isTranslation'];
    final currentLanguage = _currentLanguageCode(
      raw,
      translation,
      workRj: work.rj,
    );
    final translated = _isTranslation(translation);
    final editionData = _languageEditions(
      rawLanguages,
      otherLanguageEditions,
      translation,
      linkedEditions: websiteLinkedEditions,
      currentLanguage: currentLanguage,
      workRj: work.rj,
      isAsmrOne: !isEara,
    );
    final languages = editionData.languages;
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
    final dateKeys = isEara
        ? const [
            'releaseDate',
            'release_date',
            'publishedAt',
            'published_at',
            'date',
            'published',
          ]
        : work.sourceKey == 'japanese-asmr'
        ? const [
            'site_published_at',
            'sitePublishedAt',
            'releaseDate',
            'release_date',
            'release',
            'publishedAt',
            'published_at',
            'date',
            'published',
          ]
        : const [
            'releaseDate',
            'release_date',
            'release',
            'site_published_at',
            'sitePublishedAt',
            'publishedAt',
            'published_at',
            'date',
            'published',
          ];
    final releaseDate = _first(raw, dateKeys);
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
      if ((languages.isNotEmpty || translated) && currentLanguage != null)
        _languageLabel(currentLanguage),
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
            currentLanguage: currentLanguage,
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
      ..._optionalMetadataValue(CardTagCategory.price, priceLabel),
      ..._optionalMetadataValue(
        CardTagCategory.downloads,
        downloads == null ? null : _numberLabel(downloads),
      ),
      ..._optionalMetadataValue(CardTagCategory.averageRating, displayRating),
      ..._optionalMetadataValue(CardTagCategory.reviewCount, reviewCountLabel),
      ..._optionalMetadataValue(CardTagCategory.userRating, userRatingLabel),
    };
    return WorkCardMetadata(
      values,
      languages: languages,
      relatedEditions: editionData.relatedEditions,
      contentLanguages: editionData.contentLanguages,
      circleNames: _namesList(circle),
      voiceActors: voiceActorNames,
      isTranslation: translated,
      currentLanguage: currentLanguage,
      averageRatingRaw: rawRating,
    );
  }

  static _LanguageEditionData _languageEditions(
    dynamic languages,
    dynamic otherEditions,
    dynamic translation, {
    dynamic linkedEditions,
    String? currentLanguage,
    required String workRj,
    required bool isAsmrOne,
  }) {
    final reported = <WorkLanguageEdition>[];
    final relatedByRj = <String, WorkLanguageEdition>{};
    final conflictingRjs = <String>{};
    final asmrOneEditionsByLanguage = <String, WorkLanguageEdition>{};
    final contentLanguages = <String>[];
    final seenLanguages = <String>{};
    final currentRj = _validRj(workRj);

    void addLanguage(
      dynamic raw, {
      bool allowRelation = false,
      bool isSearchable = false,
    }) {
      final code = _languageCode(raw);
      if (code == null) return;
      final languageKey =
          _canonicalLanguageCode(code) ?? _normalizeLanguage(code);
      if (seenLanguages.add(languageKey)) contentLanguages.add(code);
      if (_sameLanguage(code, currentLanguage)) return;
      if (reported.every((edition) => !_sameLanguage(edition.code, code))) {
        reported.add(
          WorkLanguageEdition(code: code, label: _languageLabel(code)),
        );
      }
      if (!allowRelation || raw is! Map) return;
      if (isAsmrOne) {
        final sourceId = raw['source_id'] ?? raw['sourceId'];
        final rj = isSearchable
            ? (sourceId is String ? _validRj(sourceId) : null)
            : _editionRj(raw);
        if (rj == null || rj == currentRj) return;
        final edition = WorkLanguageEdition(
          code: code,
          label: _languageLabel(code),
          title: _languageTitle(raw),
          workId: _languageWorkId(raw),
          sourceId: _languageSourceId(raw),
          workNo: rj,
          isSearchable: isSearchable,
        );
        final key = _canonicalLanguageCode(code) ?? _normalizeLanguage(code);
        final existing = asmrOneEditionsByLanguage[key];
        if (existing == null || (isSearchable && !existing.isSearchable)) {
          asmrOneEditionsByLanguage[key] = edition;
        }
        return;
      }
      final rj = _editionRj(raw);
      if (rj == null || rj == currentRj) return;
      final edition = WorkLanguageEdition(
        code: code,
        label: _languageLabel(code),
        title: _languageTitle(raw),
        workId: _languageWorkId(raw),
        sourceId: _languageSourceId(raw),
        workNo: rj,
        isSearchable: true,
      );
      final existing = relatedByRj[rj];
      if (existing == null) {
        relatedByRj[rj] = edition;
      } else if (!_sameLanguage(existing.code, edition.code)) {
        conflictingRjs.add(rj);
      }
    }

    for (final language in _entries(languages)) {
      addLanguage(language, allowRelation: true, isSearchable: !isAsmrOne);
    }
    for (final edition in _entries(otherEditions)) {
      addLanguage(edition, allowRelation: !isAsmrOne);
    }
    if (isAsmrOne) {
      for (final edition in _entries(linkedEditions)) {
        addLanguage(edition, allowRelation: true, isSearchable: true);
      }
      if (translation is Map &&
          currentLanguage != null &&
          (_sameLanguage(currentLanguage, 'zh-Hans') ||
              _sameLanguage(currentLanguage, 'zh-Hant'))) {
        final originalWorkno =
            translation['original_workno'] ?? translation['originalWorkno'];
        if (originalWorkno is String) {
          final originalRj = _validRj(originalWorkno);
          if (originalRj != null && originalRj != currentRj) {
            asmrOneEditionsByLanguage.putIfAbsent(
              'ja',
              () => WorkLanguageEdition(
                code: 'JPN',
                label: _languageLabel('JPN'),
                workNo: originalRj,
                isSearchable: false,
              ),
            );
          }
        }
      }
    }

    if (translation is Map) {
      addLanguage(translation);
    }
    if (currentLanguage != null) {
      final key =
          _canonicalLanguageCode(currentLanguage) ??
          _normalizeLanguage(currentLanguage);
      if (seenLanguages.add(key)) contentLanguages.insert(0, currentLanguage);
    }
    return _LanguageEditionData(
      languages: reported,
      relatedEditions: isAsmrOne
          ? _visibleAsmrOneEditions(asmrOneEditionsByLanguage, currentLanguage)
          : relatedByRj.entries
                .where((entry) => !conflictingRjs.contains(entry.key))
                .map((entry) => entry.value)
                .toList(growable: false),
      contentLanguages: contentLanguages,
    );
  }

  static List<WorkLanguageEdition> _visibleAsmrOneEditions(
    Map<String, WorkLanguageEdition> editions,
    String? currentLanguage,
  ) {
    final current = currentLanguage == null
        ? null
        : _canonicalLanguageCode(currentLanguage);
    final simplified = editions['zh-hans'];
    final traditional = editions['zh-hant'];
    final japanese = editions['ja'];

    // Chinese-to-Chinese chips are shown only for searchable ASMR.ONE records.
    // Known Japanese and Japanese-to-Chinese RJ numbers remain copy targets.
    if (current == 'zh-hans') {
      final searchableTraditional = traditional?.isSearchable == true
          ? traditional
          : null;
      return [?searchableTraditional, ?japanese];
    }
    if (current == 'zh-hant') {
      final searchableSimplified = simplified?.isSearchable == true
          ? simplified
          : null;
      return [?searchableSimplified, ?japanese];
    }
    if (current == 'ja') {
      return [?simplified, ?traditional];
    }
    return editions.values.toList(growable: false);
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
      'rj',
      'source_id',
      'sourceId',
      'work_id',
      'workId',
    ]) {
      final candidate = value[key];
      if (candidate is String || candidate is num) {
        final text = '$candidate'.trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  static String? _languageSourceId(dynamic value) {
    if (value is! Map) return null;
    for (final key in const [
      'id',
      'source_id',
      'sourceId',
      'work_id',
      'workId',
    ]) {
      final candidate = value[key];
      if (candidate is String || candidate is num) {
        final text = '$candidate'.trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  static String? _editionRj(Map value) {
    for (final key in const [
      'rj',
      'workno',
      'workNo',
      'work_no',
      'work_number',
      'workNumber',
      'source_id',
      'sourceId',
    ]) {
      final candidate = value[key];
      // Database ids are often numeric and must not be guessed as RJ numbers.
      // Only an explicit RJ-prefixed string is a safe cross-edition link.
      if (candidate is! String) continue;
      final rj = _validRj(candidate);
      if (rj != null) return rj;
    }
    return null;
  }

  static String? _validRj(String value) {
    try {
      return normalizeRj(value);
    } on ArgumentError {
      return null;
    }
  }

  static bool _sameLanguage(String first, String? second) {
    if (second == null) return false;
    final firstCanonical = _canonicalLanguageCode(first);
    final secondCanonical = _canonicalLanguageCode(second);
    return firstCanonical != null && secondCanonical != null
        ? firstCanonical == secondCanonical
        : _normalizeLanguage(first) == _normalizeLanguage(second);
  }

  static String? _currentLanguageCode(
    Map<String, dynamic> raw,
    dynamic translation, {
    required String workRj,
  }) {
    final currentRj = _validRj(workRj);
    for (final source in [
      raw['language_editions'],
      raw['other_language_editions_in_db'],
      raw['otherLanguageEditionsInDb'],
      raw['other_language_editions'],
      raw['otherLanguageEditions'],
    ]) {
      for (final entry in _entries(source)) {
        if (entry is Map && _editionRj(entry) == currentRj) {
          final exactLanguage = _languageCode(entry);
          if (exactLanguage != null) return exactLanguage;
        }
      }
    }
    if (translation is Map) {
      final declaredLanguage = _languageCode(
        translation['lang'] ??
            translation['language'] ??
            translation['code'] ??
            translation['locale'],
      );
      if (declaredLanguage != null) return declaredLanguage;
    }
    final direct = _first(raw, const [
      'current_language',
      'currentLanguage',
      'current_language_code',
      'currentLanguageCode',
      'language',
      'lang',
      'language_code',
      'languageCode',
      'locale',
    ]);
    final directCode = _languageCode(direct);
    if (directCode != null) return directCode;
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
      '日本',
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
      'chi-hans',
      'cn',
      'chs',
      'simplified',
      'simplified chinese',
      '简中',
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
      '繁中',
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
    final normalized = _normalizeLanguage(code);
    if (const {'zh', 'chinese', '中文'}.contains(normalized)) {
      return '中文（简繁未区分）';
    }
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
    final normalized = '$value'.trim().toLowerCase();
    if (value is String && value.trim().isNotEmpty) {
      if (const [
        '全年齢',
        '全年齡',
        '全年齢対象',
        '全年齢向け',
        '全年龄',
        '全年龄向',
        'all',
        'all ages',
        'all-ages',
        'general',
      ].contains(normalized)) {
        return '全年龄';
      }
      if (const ['成年向け', '成人向け', 'adult'].contains(normalized)) {
        return 'R-18';
      }
      final compact = normalized.replaceAll(RegExp(r'[\s_-]'), '');
      if (RegExp(r'^r15(?:\+)?$').hasMatch(compact)) return 'R-15';
      if (RegExp(r'^r18g(?:\+)?$').hasMatch(compact)) return 'R-18G';
      if (RegExp(r'^r18(?:\+)?$').hasMatch(compact)) return 'R-18';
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
      return 'R-18';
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
    this.sourceId,
    this.workNo,
    this.isSearchable = true,
  });

  final String code;
  final String label;
  final String? title;
  final String? workId;
  final String? sourceId;
  final String? workNo;

  /// Search the RJ in the selected source when true; otherwise copy it.
  final bool isSearchable;

  String? get displayId => workNo;

  String? get compactLabel => switch (label) {
    '日语' => '日',
    '简体中文' => '简',
    '繁体中文' => '繁',
    '英语' => '英',
    '韩语' => '韩',
    '中文（简繁未区分）' => '中',
    _ => null,
  };
}

class _LanguageEditionData {
  const _LanguageEditionData({
    required this.languages,
    required this.relatedEditions,
    required this.contentLanguages,
  });

  final List<WorkLanguageEdition> languages;
  final List<WorkLanguageEdition> relatedEditions;
  final List<String> contentLanguages;
}
