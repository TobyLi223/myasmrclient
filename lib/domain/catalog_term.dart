enum CatalogTermKind {
  tag('tag', '/api/tags'),
  circle('circle', '/api/circles'),
  voiceActor('voice_actor', '/api/vas');

  const CatalogTermKind(this.storageKey, this.apiPath);

  final String storageKey;
  final String apiPath;
}

const canonicalCatalogSourceKey = 'canonical';
const ageRatingCatalogTermType = 'age_rating';

class CatalogTermName {
  const CatalogTermName({required this.locale, required this.value});

  final String locale;
  final String value;

  String get normalizedValue => value.trim().toLowerCase();
}

class CanonicalAgeRatingTerm {
  const CanonicalAgeRatingTerm({required this.key, required this.names});

  final String key;
  final List<CatalogTermName> names;

  String get includeExpression => r'$age:' + key + r'$';
  String get excludeExpression => r'$-age:' + key + r'$';
}

const canonicalAgeRatingTerms = <CanonicalAgeRatingTerm>[
  CanonicalAgeRatingTerm(
    key: 'general',
    names: [
      CatalogTermName(locale: 'zh-Hans', value: '全年龄'),
      CatalogTermName(locale: 'zh-Hant', value: '全年齡'),
      CatalogTermName(locale: 'ja', value: '全年齢'),
      CatalogTermName(locale: 'en', value: 'All ages'),
      CatalogTermName(locale: 'romaji', value: 'zen nenrei'),
    ],
  ),
  CanonicalAgeRatingTerm(
    key: 'r15',
    names: [
      CatalogTermName(locale: 'zh-Hans', value: 'R-15'),
      CatalogTermName(locale: 'zh-Hant', value: 'R-15'),
      CatalogTermName(locale: 'ja', value: 'R-15'),
      CatalogTermName(locale: 'en', value: 'R-15'),
    ],
  ),
  CanonicalAgeRatingTerm(
    key: 'adult',
    names: [
      CatalogTermName(locale: 'zh-Hans', value: 'R-18'),
      CatalogTermName(locale: 'zh-Hant', value: 'R-18'),
      CatalogTermName(locale: 'ja', value: '成人向け'),
      CatalogTermName(locale: 'en', value: 'Adult'),
      CatalogTermName(locale: 'romaji', value: 'seijin-muke'),
    ],
  ),
];

class CatalogTermRecord {
  const CatalogTermRecord({
    required this.sourceKey,
    required this.kind,
    required this.sourceTermId,
    required this.names,
  });

  final String sourceKey;
  final CatalogTermKind kind;
  final String sourceTermId;
  final List<CatalogTermName> names;
}
