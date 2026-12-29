import 'dart:convert';

import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps Kikoeru card fields categorized instead of flattening them', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '17',
      rj: 'RJ001234',
      title: 'Rain',
      tags: const ['Whisper'],
      metadataJson: jsonEncode({
        'circle': {'name': 'Rain Circle'},
        'vas': [
          {'name': 'Voice A'},
          {'name': 'Voice B'},
        ],
        'language_editions': [
          {'lang': 'ja'},
          {'lang': 'zh'},
        ],
        'translation_info': {'is_original': false, 'lang': 'zh'},
        'subtitle': 1,
        'nsfw': 0,
        'age_category_string': '全年齢',
        'price': 500,
        'dl_count': 1200,
        'rate_average_2dp': 4.85,
        'review_count': 327,
        'userRating': 4,
        'other_language_editions_in_db': [
          {'lang': 'zh', 'title': '中文版本', 'is_original': false},
        ],
      }),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.tags), 'Whisper');
    expect(metadata.valueFor(CardTagCategory.classification), isNull);
    expect(metadata.valueFor(CardTagCategory.circle), 'Rain Circle');
    expect(metadata.valueFor(CardTagCategory.voiceActors), 'Voice A, Voice B');
    expect(metadata.valueFor(CardTagCategory.multilingual), contains('日语'));
    expect(metadata.valueFor(CardTagCategory.multilingual), contains('翻译版'));
    expect(metadata.valueFor(CardTagCategory.subtitle), '有字幕');
    expect(metadata.valueFor(CardTagCategory.age), '全年龄');
    expect(metadata.valueFor(CardTagCategory.price), '¥500');
    expect(metadata.valueFor(CardTagCategory.downloads), '1200');
    expect(metadata.valueFor(CardTagCategory.averageRating), '4.85');
    expect(metadata.valueFor(CardTagCategory.reviewCount), '327');
    expect(metadata.valueFor(CardTagCategory.userRating), '4');
    expect(metadata.languageLabels, ['中文（简繁未区分）', '日语']);
    expect(
      metadata.languages.map((edition) => edition.title).whereType<String>(),
      isEmpty,
    );
  });

  test('maps common language codes to compact parallel labels', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '20',
      rj: 'RJ001237',
      title: 'Rain',
      metadataJson: jsonEncode({
        'language_editions': [
          {'lang': 'ja-JP'},
          {'lang': 'zh-Hans'},
          {'lang': 'CHI_HANS'},
          {'lang': 'zh-TW'},
          {'lang': 'en'},
        ],
      }),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.languageLabels, ['日语', '简体中文', '繁体中文', '英语']);
  });

  test('does not guess simplified Chinese from an ambiguous zh code', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'ambiguous-chinese',
      rj: 'RJ001237',
      title: 'Chinese edition',
      metadataJson: '{"language":"ja","language_editions":["zh"]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.currentLanguage, 'ja');
    expect(metadata.languages.single.label, '中文（简繁未区分）');
  });

  test(
    'translation language identifies the current edition before broad fields',
    () {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'simplified-current',
        rj: 'RJ001238',
        title: '简体中文标题',
        metadataJson:
            '{"language":"ja","translation_info":'
            '{"is_original":false,"lang":"zh-CN"}}',
      );

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.currentLanguage, 'zh-CN');
    },
  );

  test(
    'does not guess Japanese from an original flag with only Chinese editions',
    () {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'unknown-current',
        rj: 'RJ001238',
        title: 'Chinese title',
        metadataJson:
            '{"translation_info":{"is_original":true},'
            '"language_editions":["CHI_HANT"]}',
      );

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.currentLanguage, isNull);
      expect(metadata.currentLanguageLabel, isNull);
      expect(metadata.languageLabels, ['繁体中文']);
      expect(metadata.relatedEditions, isEmpty);
    },
  );

  test('uses the edition matching the current RJ to identify its language', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'simplified-current',
      rj: 'RJ001238',
      title: '简体中文标题',
      metadataJson: '''
        {
          "language":"ja",
          "language_editions":[
            {"lang":"JPN","workno":"RJ001237"},
            {"lang":"CHI_HANS","workno":"RJ001238"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.currentLanguage, 'CHI_HANS');
    expect(metadata.currentLanguageLabel, '简体中文');
    expect(
      metadata.relatedEditions.map(
        (edition) => (edition.label, edition.displayId),
      ),
      [('日语', 'RJ001237')],
    );
  });

  test('only edition-specific valid RJ fields can become related links', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'traditional-current',
      rj: 'RJ001239',
      title: '繁體中文標題',
      metadataJson: '''
        {
          "translation_info":{"is_original":false,"lang":"zh-TW"},
          "other_language_editions_in_db":[
            {"lang":"ja","id":101,"original_workno":"RJ001240"},
            {"lang":"en","id":102},
            {"lang":"ja","source_id":"rj001241"},
            {"lang":"zh-TW","source_id":"RJ001239"},
            {"lang":"zh-CN","source_id":"RJ001242"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);
    expect(metadata.currentLanguage, 'zh-TW');
    expect(
      metadata.relatedEditions.map(
        (edition) => (edition.label, edition.displayId),
      ),
      [('简体中文', 'RJ001242'), ('日语', 'RJ001241')],
    );
    expect(
      metadata.relatedEditions.every((edition) => edition.isSearchable),
      isTrue,
    );
  });

  test('prefers searchable website edition RJ over its known edition RJ', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '1683351',
      rj: 'RJ01683351',
      title: 'Simplified Chinese edition',
      metadataJson: '''
        {
          "language_editions":[
            {"lang":"JPN","label":"日本語","workno":"RJ01671143"},
            {"lang":"CHI_HANS","label":"簡体中文","workno":"RJ01683350"},
            {"lang":"CHI_HANT","label":"繁体中文","workno":"RJ01683352"}
          ],
          "translation_info":{"lang":"CHI_HANS","is_original":false},
          "other_language_editions_in_db":[
            {"id":1671143,"lang":"日本語","source_id":"RJ01671143"},
            {"id":1683353,"lang":"繁體中文","source_id":"RJ01683353"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(
      metadata.relatedEditions.map(
        (edition) => (edition.label, edition.displayId),
      ),
      [('繁体中文', 'RJ01683353'), ('日语', 'RJ01671143')],
    );
    expect(
      metadata.relatedEditions.map((edition) => edition.displayId),
      isNot(contains('RJ01683350')),
    );
    expect(
      metadata.relatedEditions.map((edition) => edition.displayId),
      isNot(contains('RJ01683352')),
    );
  });

  test(
    'keeps the Japanese RJ for copy fallback but omits missing Chinese pair',
    () {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'simplified-current',
        rj: 'RJ000025',
        title: 'Simplified Chinese edition',
        metadataJson: '''
        {
          "translation_info":{"lang":"CHI_HANS"},
          "language_editions":[
            {"lang":"JPN","workno":"RJ000026"},
            {"lang":"CHI_HANS","workno":"RJ000025"},
            {"lang":"CHI_HANT","workno":"RJ000027"}
          ],
          "other_language_editions_in_db":[]
        }
      ''',
      );

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.relatedEditions.map((edition) => edition.displayId), [
        'RJ000026',
      ]);
      expect(metadata.relatedEditions.single.isSearchable, isFalse);
    },
  );

  test('applies the same fallback and hide rules to a traditional edition', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'traditional-current',
      rj: 'RJ000040',
      title: 'Traditional Chinese edition',
      metadataJson: '''
        {
          "translation_info":{"lang":"CHI_HANT"},
          "language_editions":[
            {"lang":"JPN","workno":"RJ000041"},
            {"lang":"CHI_HANS","workno":"RJ000042"},
            {"lang":"CHI_HANT","workno":"RJ000040"}
          ],
          "other_language_editions_in_db":[]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.relatedEditions.map((edition) => edition.displayId), [
      'RJ000041',
    ]);
    expect(metadata.relatedEditions.single.isSearchable, isFalse);
  });

  test('uses the original Japanese RJ when a Chinese edition omits it', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'simplified-current',
      rj: 'RJ000025',
      title: 'Simplified Chinese edition',
      metadataJson: '''
        {
          "translation_info":{
            "lang":"CHI_HANS",
            "is_original":false,
            "original_workno":"RJ000026"
          },
          "language_editions":[
            {"lang":"CHI_HANS","workno":"RJ000025"}
          ],
          "other_language_editions_in_db":[]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.relatedEditions.single.displayId, 'RJ000026');
    expect(metadata.relatedEditions.single.isSearchable, isFalse);
  });

  test('keeps both known Chinese RJ numbers for a Japanese edition', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'japanese-current',
      rj: 'RJ000030',
      title: 'Japanese edition',
      metadataJson: '''
        {
          "language":"JPN",
          "language_editions":[
            {"lang":"JPN","workno":"RJ000030"},
            {"lang":"CHI_HANS","workno":"RJ000031"},
            {"lang":"CHI_HANT","workno":"RJ000032"}
          ],
          "other_language_editions_in_db":[]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(
      metadata.relatedEditions.map(
        (edition) => (edition.label, edition.displayId),
      ),
      [('简体中文', 'RJ000031'), ('繁体中文', 'RJ000032')],
    );
    expect(
      metadata.relatedEditions.every((edition) => !edition.isSearchable),
      isTrue,
    );
  });

  test('does not create ASMR.ONE links from generic edition aliases', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'current',
      rj: 'RJ001238',
      title: 'Japanese edition',
      metadataJson: '''
        {
          "language":"ja",
          "other_language_editions":[
            {"lang":"zh-CN","source_id":"RJ009999"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.languageLabels, ['日语', '简体中文']);
    expect(metadata.relatedEditions, isEmpty);
  });

  test('normalizes mixed language aliases and hides the current language', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'mixed-languages',
      rj: 'RJ001238',
      title: 'Mixed language metadata',
      metadataJson: jsonEncode({
        'language': 'zh-CN',
        'language_editions':
            '日本語 / ja-JP, 简体中文; CHI_HANS | 繁體中文 / English / KO / kor',
      }),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.languageLabels, ['简体中文', '日语', '繁体中文', '英语', '韩语']);
  });

  test('hides the language marker when only the current edition exists', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'single-language',
      rj: 'RJ001239',
      title: 'Single language edition',
      metadataJson: '{"language":"日本語","language_editions":["ja-JP","日本語"]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.languages, isEmpty);
    expect(metadata.languageLabels, ['日语']);
    expect(metadata.compactLanguageLabels, isEmpty);
    expect(metadata.valueFor(CardTagCategory.multilingual), isNull);
  });

  test('maps Kikoeru fields and distinguishes hidden zero values', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '1714306',
      rj: 'RJ01714306',
      title: 'Kikoeru response',
      duration: Duration(seconds: 90),
      metadataJson:
          '{"vas":[{"name":"Voice A"}],"price":0,"dl_count":0,'
          '"rate_average_2dp":0,"review_count":0,"release":"2026-10-02",'
          '"has_subtitle":true,"language_editions":['
          '{"lang":"JPN","label":"日本語"},'
          '{"lang":"CHI_HANT","label":"繁体中文"}]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.voiceActors), 'Voice A');
    expect(metadata.valueFor(CardTagCategory.price), isNull);
    expect(metadata.valueFor(CardTagCategory.downloads), '0');
    expect(metadata.valueFor(CardTagCategory.averageRating), '0.0');
    expect(metadata.valueFor(CardTagCategory.reviewCount), isNull);
    expect(metadata.valueFor(CardTagCategory.userRating), isNull);
    expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-10-02');
    expect(metadata.valueFor(CardTagCategory.subtitle), '有字幕');
    expect(metadata.languageLabels, ['日语', '繁体中文']);
    expect(metadata.valueFor(CardTagCategory.duration), '2min');
  });

  test('omits missing Kikoeru values instead of substituting zero', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '18',
      rj: 'RJ000018',
      title: 'Missing metadata',
      metadataJson: '{}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.price), isNull);
    expect(metadata.valueFor(CardTagCategory.downloads), isNull);
    expect(metadata.valueFor(CardTagCategory.averageRating), isNull);
    expect(metadata.valueFor(CardTagCategory.reviewCount), isNull);
    expect(metadata.valueFor(CardTagCategory.duration), isNull);
  });

  test('reads Eara fields without treating Kikoeru keys as Eara metadata', () {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: '731',
      rj: 'RJ01234567',
      title: 'Eara response',
      metadataJson:
          '{"circle":"Quiet Circle","cvs":["Eara Voice"],'
          '"releaseDate":"2026-12-16","allAges":false,'
          '"rating":"NSFW","request":"Requested",'
          '"has_subtitle":true,'
          '"vas":[{"name":"Wrong source voice"}],"price":0,'
          '"dl_count":0,"rate_average_2dp":0,"review_count":0,'
          '"release":"1900-01-01","language_editions":[{"lang":"CHI_HANT"}]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.circle), 'Quiet Circle');
    expect(metadata.valueFor(CardTagCategory.voiceActors), 'Eara Voice');
    expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-12-16');
    expect(
      metadata.valueFor(CardTagCategory.classification),
      'NSFW · Requested',
    );
    expect(metadata.valueFor(CardTagCategory.age), 'R-18');
    expect(metadata.valueFor(CardTagCategory.subtitle), isNull);
    expect(metadata.valueFor(CardTagCategory.price), isNull);
    expect(metadata.valueFor(CardTagCategory.downloads), isNull);
    expect(metadata.valueFor(CardTagCategory.averageRating), isNull);
    expect(metadata.valueFor(CardTagCategory.reviewCount), isNull);
    expect(metadata.languageLabels, isEmpty);
    expect(metadata.valueFor(CardTagCategory.duration), isNull);
  });

  test('reads snake-case Eara release dates', () {
    const work = SourceWork(
      sourceKey: 'eara',
      sourceId: '732',
      rj: 'RJ01234568',
      title: 'Eara response with snake-case date',
      metadataJson: '{"release_date":"2026-12-17"}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-12-17');
  });

  test('uses Japanese ASMR site date when release date is unavailable', () {
    const work = SourceWork(
      sourceKey: 'japanese-asmr',
      sourceId: '153271',
      rj: 'RJ01794071',
      title: 'Quiet room',
      metadataJson: '{"site_published_at":"2026-12-14T09:00:00+09:00"}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-12-14');
  });

  test(
    'Japanese ASMR cards prefer site date when release date is also present',
    () {
      const work = SourceWork(
        sourceKey: 'japanese-asmr',
        sourceId: '153115',
        rj: 'RJ01784736',
        title: 'Quiet evening',
        metadataJson:
            '{"release_date":"2026-11-30",'
            '"site_published_at":"2026-12-10T09:00:00+09:00"}',
      );

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-12-10');
    },
  );

  test('does not treat non-boolean subtitle codes as subtitle metadata', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '18',
      rj: 'RJ001235',
      title: 'Rain',
      metadataJson: jsonEncode({'has_subtitle': 2, 'nsfw': true}),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.subtitle), isNull);
    expect(metadata.valueFor(CardTagCategory.age), 'R-18');
  });

  test('normalizes age categories to the four compact labels', () {
    for (final (raw, expected) in [
      ('全年齢対象', '全年龄'),
      ('全年齡', '全年龄'),
      ('全年齢', '全年龄'),
      ('成人向け', 'R-18'),
      (' All ages ', '全年龄'),
      ('ALL-AGES', '全年龄'),
      ('general', '全年龄'),
      ('R15', 'R-15'),
      ('R-18', 'R-18'),
      ('R18G', 'R-18G'),
    ]) {
      final work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'age-$raw',
        rj: 'RJ001236',
        title: 'Rain',
        metadataJson: jsonEncode({'age_category_string': raw}),
      );

      expect(
        WorkCardMetadata.fromSourceWork(work).valueFor(CardTagCategory.age),
        expected,
        reason: '$raw is normalized',
      );
    }
  });

  test('maps the Kikoeru release field to the date tag', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '22',
      rj: 'RJ000022',
      title: 'Rain',
      metadataJson: jsonEncode({'release': '2026-12-18'}),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.releaseDate), '2026-12-18');
  });

  test('keeps a known but unavailable language edition as a copy target', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'root',
      rj: 'RJ000022',
      title: 'Japanese title',
      metadataJson:
          '{"language":"ja","language_editions":['
          '{"lang":"ja","id":101,"title":"Japanese title"},'
          '{"lang":"zh-CN","workno":"RJ000023","title":"中文标题"}]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.relatedEditions.single.displayId, 'RJ000023');
    expect(metadata.relatedEditions.single.isSearchable, isFalse);
    expect(metadata.languageLabels, ['日语', '简体中文']);
  });

  test('uses source_id rather than the database ID for website links', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'root',
      rj: 'RJ000022',
      title: 'Japanese title',
      metadataJson:
          '{"other_language_editions_in_db":['
          '{"lang":"zh-CN","id":101,"source_id":"RJ000023",'
          '"title":"中文标题"}]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.relatedEditions.single.displayId, 'RJ000023');
  });

  test('does not promote a numeric source id to an unrelated RJ link', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'root',
      rj: 'RJ0168885',
      title: 'Japanese title',
      metadataJson:
          '{"language":"ja","other_language_editions_in_db":['
          '{"lang":"zh-CN","id":1717221,"source_id":"1717221",'
          '"title":"Unrelated numeric source"}]}',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.languages.single.label, '简体中文');
    expect(metadata.relatedEditions, isEmpty);
  });

  test('formats duration using compact minute and hour units', () {
    SourceWork work(Duration? duration) => SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '23',
      rj: 'RJ000023',
      title: 'Duration',
      duration: duration,
    );

    expect(
      WorkCardMetadata.fromSourceWork(work(const Duration(seconds: 45)))
          .valueFor(CardTagCategory.duration),
      '1min',
    );
    expect(
      WorkCardMetadata.fromSourceWork(work(const Duration(seconds: 90)))
          .valueFor(CardTagCategory.duration),
      '2min',
    );
    expect(
      WorkCardMetadata.fromSourceWork(work(const Duration(minutes: 45)))
          .valueFor(CardTagCategory.duration),
      '45min',
    );
    expect(
      WorkCardMetadata.fromSourceWork(
        work(const Duration(hours: 1, minutes: 2)),
      ).valueFor(CardTagCategory.duration),
      '1.0h',
    );
    expect(
      WorkCardMetadata.fromSourceWork(work(const Duration(seconds: 3601)))
          .valueFor(CardTagCategory.duration),
      '1.0h',
    );
    expect(
      WorkCardMetadata.fromSourceWork(work(Duration.zero))
          .valueFor(CardTagCategory.duration),
      isNull,
    );
    expect(
      WorkCardMetadata.fromSourceWork(work(null))
          .valueFor(CardTagCategory.duration),
      isNull,
    );
  });

  test('keeps rating hundredths when they carry information', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'rating-precision',
      rj: 'RJ000024',
      title: 'Rating precision',
      metadataJson: '{"rate_average_2dp":4.76}',
    );

    expect(
      WorkCardMetadata.fromSourceWork(work)
          .valueFor(CardTagCategory.averageRating),
      '4.76',
    );
  });

  test('normalizes mixed language names and omits the current language', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'mixed-languages',
      rj: 'RJ000025',
      title: '中文标题',
      metadataJson: '''
        {
          "language":"KO",
          "language_editions":"日本語,简体中文,繁體中文,英语,KO",
          "other_language_editions":[
            {"lang":"ja","title":"日本語"},
            {"language":"韩语","title":"한국어"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.compactLanguageLabels, ['日', '简', '繁', '英']);
  });

  test('compact labels omit the current work language', () {
    const work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: 'current-simplified',
      rj: 'RJ000026',
      title: 'Simplified Chinese work',
      metadataJson: '''
        {
          "translation_info":{"lang":"CHI_HANS"},
          "language_editions":[
            {"lang":"JPN"},
            {"lang":"CHI_HANS"},
            {"lang":"CHI_HANT"}
          ]
        }
      ''',
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.currentLanguageLabel, '简体中文');
    expect(metadata.compactLanguageLabels, ['日', '繁']);
  });
}
