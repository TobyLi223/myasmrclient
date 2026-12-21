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
    expect(metadata.languageLabels, ['日语']);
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
    expect(
      metadata.languages
          .singleWhere((edition) => edition.code == 'CHI_HANS')
          .label,
      '简体中文',
    );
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

    expect(metadata.languageLabels, ['日语', '繁体中文', '英语', '韩语']);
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
    expect(metadata.languageLabels, isEmpty);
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
    expect(metadata.valueFor(CardTagCategory.age), '成人向');
    expect(metadata.valueFor(CardTagCategory.subtitle), isNull);
    expect(metadata.valueFor(CardTagCategory.price), isNull);
    expect(metadata.valueFor(CardTagCategory.downloads), isNull);
    expect(metadata.valueFor(CardTagCategory.averageRating), isNull);
    expect(metadata.valueFor(CardTagCategory.reviewCount), isNull);
    expect(metadata.languageLabels, isEmpty);
    expect(metadata.valueFor(CardTagCategory.duration), isNull);
  });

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
    expect(metadata.valueFor(CardTagCategory.age), '成人向');
  });

  test('preserves an explicit age category label', () {
    final work = SourceWork(
      sourceKey: 'asmr-one',
      sourceId: '19',
      rj: 'RJ001236',
      title: 'Rain',
      metadataJson: jsonEncode({'age_category_string': 'R18G'}),
    );

    final metadata = WorkCardMetadata.fromSourceWork(work);

    expect(metadata.valueFor(CardTagCategory.age), 'R18G');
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

  test(
    'reads stable IDs for Kikoeru language editions without title guessing',
    () {
      const work = SourceWork(
        sourceKey: 'asmr-one',
        sourceId: 'root',
        rj: 'RJ000022',
        title: 'Japanese title',
        metadataJson:
            '{"language":"ja","language_editions":['
            '{"lang":"ja","id":101,"title":"Japanese title"},'
            '{"lang":"zh-CN","work_id":"RJ000022-CN","title":"中文标题"}]}',
      );

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.languages, hasLength(1));
      expect(metadata.languages.single.workId, 'RJ000022-CN');
      expect(metadata.languageLabels, ['简体中文']);
    },
  );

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

  test('normalizes mixed language names and hides the current language', () {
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
}
