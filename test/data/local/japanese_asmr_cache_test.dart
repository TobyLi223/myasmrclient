import 'dart:io';

import 'package:asmr_client/data/local/app_database.dart';
import 'package:asmr_client/data/local/japanese_asmr_cache.dart';
import 'package:asmr_client/data/local/work_repository.dart';
import 'package:asmr_client/domain/catalog_term.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  Future<AppDatabase> inMemoryDatabase() async {
    final database = await AppDatabase.openInMemory(
      factory: databaseFactoryFfi,
    );
    addTearDown(database.close);
    return database;
  }

  test(
    'reopening keeps independent archive, detail and directory data',
    () async {
      final directory = await Directory.systemTemp.createTemp('japanese-asmr-');
      final path = '${directory.path}${Platform.pathSeparator}catalog.db';
      addTearDown(() async {
        await databaseFactoryFfi.deleteDatabase(path);
        await directory.delete();
      });
      final pageUri = Uri.parse('https://japaneseasmr.com/?s=rain');
      final nextPage = Uri.parse('https://japaneseasmr.com/page/2/?s=rain');
      const tag = JapaneseAsmrTag(slug: 'healing', label: 'Healing 【癒し】');
      const archive = JapaneseAsmrEntry(postId: '42', title: 'Preview');
      const detail = JapaneseAsmrEntry(
        postId: '42',
        title: 'Full title',
        description: 'Full description',
        tags: [tag],
      );
      final database = await AppDatabase.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      try {
        final cache = JapaneseAsmrCache(database: database);
        await cache.writePage(
          pageUri,
          JapaneseAsmrPage(items: [archive], nextPage: nextPage),
        );
        await cache.writeDetail(detail);
        await cache.writeTagDirectory([tag]);
      } finally {
        await database.close();
      }

      final reopened = await AppDatabase.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      addTearDown(reopened.close);
      final cache = JapaneseAsmrCache(database: reopened);
      final page = await cache.readPage(pageUri);
      expect(page!.value.items.single.title, 'Preview');
      expect(page.value.nextPage, nextPage);
      expect(page.storedAt.isUtc, isTrue);
      expect(
        (await cache.readDetail('42'))!.value.description,
        'Full description',
      );
      expect(
        (await cache.readTagDirectory())!.value.single.label,
        'Healing 【癒し】',
      );
      expect(
        await cache.readPage(Uri.parse('https://japaneseasmr.com/?s=sea')),
        isNull,
      );
    },
  );

  test('archive capacity does not evict article details', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    const work = JapaneseAsmrEntry(postId: '42', title: 'Retained detail');
    await cache.writeDetail(work);
    Uri pageUri(int page) => Uri.parse('https://japaneseasmr.com/page/$page/');
    for (var page = 1; page <= 40; page++) {
      await cache.writePage(
        pageUri(page),
        const JapaneseAsmrPage(items: [work]),
      );
    }

    expect(await cache.readPage(pageUri(1)), isNull);
    expect(
      (await cache.readPage(pageUri(40)))!.value.items.single.postId,
      '42',
    );
    expect((await cache.readDetail('42'))!.value.title, 'Retained detail');
  });

  test(
    'management limits apply and cache clearing preserves observations',
    () async {
      final database = await inMemoryDatabase();
      final cache = JapaneseAsmrCache(database: database);
      await cache.setLimits(
        pageEntries: 1,
        detailEntries: 2,
        pageBytes: 1024 * 1024,
        detailBytes: 1024 * 1024,
        directoryBytes: 1024 * 1024,
        observationEntries: 2,
        observationBytes: 1024 * 1024,
      );
      await cache.writePage(
        Uri.parse('https://japaneseasmr.com/page/1/'),
        const JapaneseAsmrPage(
          items: [JapaneseAsmrEntry(postId: '1', title: 'one')],
        ),
      );
      await cache.writePage(
        Uri.parse('https://japaneseasmr.com/page/2/'),
        const JapaneseAsmrPage(
          items: [JapaneseAsmrEntry(postId: '2', title: 'two')],
        ),
      );
      await cache.readPage(Uri.parse('https://japaneseasmr.com/'));
      await database.database.insert('japanese_asmr_cache_v1', {
        'kind': 'observation',
        'cache_key': '314',
        'payload': '{"slug":"sample","post":"1"}',
        'stored_at': DateTime.now().microsecondsSinceEpoch,
      });

      expect(
        await cache.readPage(Uri.parse('https://japaneseasmr.com/page/1/')),
        isNull,
      );
      final removed = await cache.clear();
      expect(removed, 1);
      expect(
        await cache.readPage(Uri.parse('https://japaneseasmr.com/page/2/')),
        isNull,
      );
      expect(
        await database.database.query(
          'japanese_asmr_cache_v1',
          where: 'kind = ?',
          whereArgs: ['observation'],
        ),
        hasLength(1),
      );
      await cache.clear(includeObservations: true);
      expect(
        await database.database.query(
          'japanese_asmr_cache_v1',
          where: 'kind = ?',
          whereArgs: ['observation'],
        ),
        isEmpty,
      );
    },
  );

  test('detail cache capacity evicts oldest rows independently', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    for (var index = 1; index <= 52; index++) {
      await cache.writeDetail(
        JapaneseAsmrEntry(postId: '$index', title: 'Detail $index'),
      );
    }

    expect(await cache.readDetail('1'), isNull);
    expect(await cache.readDetail('4'), isNull);
    expect((await cache.readDetail('5'))!.value.title, 'Detail 5');
    expect((await cache.readDetail('52'))!.value.title, 'Detail 52');
  });

  test('prune enforces the byte budget on legacy observations', () async {
    final database = await inMemoryDatabase();
    final cache = JapaneseAsmrCache(database: database);
    await cache.readPage(Uri.parse('https://japaneseasmr.com/'));
    for (var index = 0; index < 600; index++) {
      await database.database.insert('japanese_asmr_cache_v1', {
        'kind': 'observation',
        'cache_key': '$index',
        'payload': '{"label":"${'x' * 900}"}',
        'stored_at': index,
      });
    }

    expect(await cache.prune(), greaterThan(0));
    final totals = await database.database.rawQuery(
      'SELECT COUNT(*) AS rows, '
      'SUM(LENGTH(CAST(payload AS BLOB))) AS bytes '
      'FROM japanese_asmr_cache_v1 WHERE kind = ?',
      ['observation'],
    );
    expect(totals.single['rows'], lessThan(600));
    expect(totals.single['bytes'], lessThanOrEqualTo(512 * 1024));
  });

  test(
    'invalid directory and oversized entry do not replace usable data',
    () async {
      final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
      await cache.writeTagDirectory(const [
        JapaneseAsmrTag(slug: 'healing', label: 'Healing 【癒し】'),
      ]);
      await cache.writeDetail(
        const JapaneseAsmrEntry(postId: '42', title: 'Retained detail'),
      );

      await cache.writeTagDirectory(const []);
      await cache.writeDetail(
        JapaneseAsmrEntry(postId: '42', title: 'x' * 300000),
      );

      expect((await cache.readTagDirectory())!.value.single.slug, 'healing');
      expect((await cache.readDetail('42'))!.value.title, 'Retained detail');
    },
  );

  test('translations require an exact unique ASMR.ONE tag identity', () async {
    final database = await inMemoryDatabase();
    final repository = WorkRepository(database: database);
    CatalogTermRecord tag(
      String id,
      String ja, {
      String source = 'asmr-one',
      String? hans,
      String? hant,
      String? otherHans,
    }) => CatalogTermRecord(
      sourceKey: source,
      kind: CatalogTermKind.tag,
      sourceTermId: id,
      names: [
        CatalogTermName(locale: 'ja', value: ja),
        if (hans != null) CatalogTermName(locale: 'zh-Hans', value: hans),
        if (hant != null) CatalogTermName(locale: 'zh-Hant', value: hant),
        if (otherHans != null)
          CatalogTermName(locale: 'zh-Hans', value: otherHans),
      ],
    );
    Future<void> put(String source, List<CatalogTermRecord> tags) =>
        repository.upsertCatalogTermCatalog(
          sourceKey: source,
          termsByKind: {
            CatalogTermKind.tag: tags,
            CatalogTermKind.circle: const [],
            CatalogTermKind.voiceActor: const [],
          },
        );
    await put('asmr-one', [
      tag('1', '癒し', hans: '治愈', hant: '治癒'),
      tag('2', '耳かき', hant: '掏耳'),
      tag('3', 'ささやき', hans: '轻声'),
      tag('4', 'ささやき'),
      tag('5', '添い寝', hans: '陪睡', otherHans: '伴眠'),
      tag('name:台詞', '台詞', hans: '台词'),
    ]);
    await put('eara', [tag('1', '癒し', source: 'eara', hans: '别的名字')]);

    final translations = await JapaneseAsmrCache(database: database)
        .loadChineseTagNames([
          'Healing 【癒し】',
          '耳かき',
          'ささやき',
          '添い寝',
          '癒しボイス',
          '台詞',
          'English only',
        ]);

    expect(translations, {'癒し': '治愈', '耳かき': '掏耳'});
  });

  test(
    'English voice actor names resolve only to one ASMR.ONE Japanese name',
    () async {
      final database = await inMemoryDatabase();
      final repository = WorkRepository(database: database);
      CatalogTermRecord voiceActor(String id, List<CatalogTermName> names) =>
          CatalogTermRecord(
            sourceKey: 'asmr-one',
            kind: CatalogTermKind.voiceActor,
            sourceTermId: id,
            names: names,
          );
      await repository.upsertCatalogTermCatalog(
        sourceKey: 'asmr-one',
        termsByKind: {
          CatalogTermKind.tag: const [],
          CatalogTermKind.circle: const [],
          CatalogTermKind.voiceActor: [
            voiceActor('1', const [
              CatalogTermName(locale: 'en', value: 'Sakura Tange'),
              CatalogTermName(locale: 'ja', value: '丹下桜'),
            ]),
            voiceActor('2', const [
              CatalogTermName(locale: 'en', value: 'Shared Voice'),
              CatalogTermName(locale: 'ja', value: '声優A'),
            ]),
            voiceActor('3', const [
              CatalogTermName(locale: 'en', value: 'Shared Voice'),
              CatalogTermName(locale: 'ja', value: '声優B'),
            ]),
            voiceActor('4', const [
              CatalogTermName(locale: 'en', value: 'Multiple Japanese Names'),
              CatalogTermName(locale: 'ja', value: '名前A'),
              CatalogTermName(locale: 'ja', value: '名前B'),
            ]),
            voiceActor('5', const [
              CatalogTermName(locale: 'en', value: 'Name Without Japanese'),
            ]),
          ],
        },
      );

      final names = await JapaneseAsmrCache(database: database)
          .loadJapaneseVoiceActorNames([
            'sakura tange',
            'Shared Voice',
            'Multiple Japanese Names',
            'Name Without Japanese',
            'Unknown Voice',
          ]);

      expect(names, {'sakura tange': '丹下桜'});
    },
  );

  test(
    'numeric observations need an aligned readable or proven anchor',
    () async {
      final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
      final unanchored = await cache.observeDetailTags(
        archive: _archive('42', ['8460']),
        detail: _detail('42', ['癒し']),
      );
      expect(unanchored.unresolved, 1);
      expect(await cache.readTagObservations(['8460']), isEmpty);

      final first = await cache.observeDetailTags(
        archive: _archive('42', ['cats-eye', 'doctor', '8460', '2026']),
        detail: _detail('42', ["cat's-eye", 'doctor', '癒し', '2026']),
      );
      expect(first.written, 1);
      final observations = await cache.readTagObservations(['8460', '2026']);
      expect(observations['8460']?.resolvedSlug, '癒し');
      expect(observations.containsKey('2026'), isFalse);

      final next = await cache.observeDetailTags(
        archive: _archive('43', ['8460', '8461']),
        detail: _detail('43', ['癒し', '耳かき']),
      );
      expect(next.written, 1);
      expect(
        (await cache.readTagObservations(['8461']))['8461']?.resolvedSlug,
        '耳かき',
      );
    },
  );

  test('one positional anchor cannot confirm a numeric tag mapping', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    final result = await cache.observeDetailTags(
      archive: _archive('42', ['8460', 'whispering']),
      detail: _detail('42', ['癒し', 'whispering']),
    );

    expect(result.written, 0);
    expect(result.unresolved, 1);
    expect(await cache.readTagObservations(['8460']), isEmpty);
  });

  test('one aligned detail records every opaque numeric tag including year and rating', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    final tokens = [
      '11638',
      '17162',
      'asmr',
      'coquettish-seduction',
      'doctor',
      'femdom',
      'glans-stimulation',
      'izumi-mikoshiba',
      'nipple-play',
      'nipple-teasing',
      'verbal-humiliation',
      'whispering',
      '5893',
      '3194',
      '17089',
      '11876',
      '7224',
      '8978',
      '5781',
      '5782',
    ];
    final tags = [
      ('18禁', '18禁'),
      ('2026', '2026'),
      ('asmr', 'ASMR'),
      ('coquettish-seduction', 'Coquettish/Seduction 【色仕掛け】'),
      ('doctor', 'Doctor'),
      ('femdom', 'Femdom'),
      ('glans-stimulation', 'Glans Stimulation'),
      ('izumi-mikoshiba', 'Izumi Mikoshiba 【御子柴泉】'),
      ('nipple-play', 'nipple play'),
      ('nipple-teasing', 'Nipple Teasing'),
      ('verbal-humiliation', 'Verbal Humiliation 【言葉責め】'),
      ('whispering', 'Whispering 【ささやき】'),
      ('ささやき', 'ささやき'),
      ('乳首責め', '乳首責め'),
      ('亀頭責め', '亀頭責め'),
      ('医者', '医者'),
      ('女性優位', '女性優位'),
      ('男性向け', '男性向け'),
      ('色仕掛け', '色仕掛け'),
      ('言葉責め', '言葉責め'),
    ];

    final result = await cache.observeDetailTags(
      archive: _archive('153431', tokens),
      detail: JapaneseAsmrEntry(
        postId: '153431',
        title: 'Observed detail',
        tags: [
          for (final (slug, label) in tags)
            JapaneseAsmrTag(slug: slug, label: label),
        ],
      ),
    );

    expect(result.written, 10);
    expect(result.conflicts, 0);
    expect(result.unresolved, 0);
    final observations = await cache.readTagObservations([
      '11638',
      '17162',
      '5893',
      '3194',
      '17089',
      '11876',
      '7224',
      '8978',
      '5781',
      '5782',
    ]);
    expect(
      {
        for (final entry in observations.entries)
          entry.key: entry.value.resolvedSlug,
      },
      {
        '11638': '18禁',
        '17162': '2026',
        '5893': 'ささやき',
        '3194': '乳首責め',
        '17089': '亀頭責め',
        '11876': '医者',
        '7224': '女性優位',
        '8978': '男性向け',
        '5781': '色仕掛け',
        '5782': '言葉責め',
      },
    );
  });

  test('one readable anchor cannot align multiple numeric aliases', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    final result = await cache.observeDetailTags(
      archive: _archive('42', ['healing', '8460', '8461']),
      detail: _detail('42', ['healing', '癒し', '耳かき']),
    );

    expect(result.written, 0);
    expect(result.unresolved, 2);
    expect(await cache.readTagObservations(['8460', '8461']), isEmpty);
  });

  test(
    'different counts and misplaced anchors do not establish observations',
    () async {
      final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
      final archive = _archive('42', ['healing', '8460']);
      await cache.observeDetailTags(
        archive: archive,
        detail: _detail('42', ['healing', '耳かき', '別のタグ']),
      );
      await cache.observeDetailTags(
        archive: archive,
        detail: _detail('42', ['耳かき', 'healing']),
      );
      await cache.observeDetailTags(
        archive: archive,
        detail: _detail('43', ['healing', '耳かき']),
      );

      expect(await cache.readTagObservations(['8460']), isEmpty);
    },
  );

  test('a reordered year cannot become evidence for a numeric alias', () async {
    final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
    await cache.observeDetailTags(
      archive: _archive('42', ['healing', '2026', '8460', '8461']),
      detail: _detail('42', ['healing', '癒し', '耳かき', '2026']),
    );

    expect(await cache.readTagObservations(['2026', '8460', '8461']), isEmpty);
  });

  test(
    'conflicts leave the first evidence unresolved and cannot seed new aliases',
    () async {
      final cache = JapaneseAsmrCache(database: await inMemoryDatabase());
      await cache.observeDetailTags(
        archive: _archive('42', ['healing', 'soft-voice', '8460']),
        detail: _detail(
          '42',
          ['healing', 'soft-voice', '癒し'],
          labels: {'癒し': 'Healing 【癒し】'},
        ),
      );
      final conflict = await cache.observeDetailTags(
        archive: _archive('43', ['healing', 'soft-voice', '8460']),
        detail: _detail('43', ['healing', 'soft-voice', '耳かき']),
      );
      expect(conflict.conflicts, 1);
      expect(conflict.written, 0);

      await cache.observeDetailTags(
        archive: _archive('44', ['healing', 'soft-voice', '8460']),
        detail: _detail('44', ['healing', 'soft-voice', '癒し']),
      );
      final observations = await cache.readTagObservations(['8460', '8461']);
      expect(observations['8460']?.observedSlug, '癒し');
      expect(observations['8460']?.observedLabel, 'Healing 【癒し】');
      expect(observations['8460']?.firstPostId, '42');
      expect(observations['8460']?.conflictPostId, '43');
      expect(observations['8460']?.conflictingSlug, '耳かき');
      expect(observations['8460']?.resolvedSlug, isNull);
      expect(observations.containsKey('8461'), isFalse);
    },
  );

  test('older observation rows do not require newer evidence fields', () async {
    final database = await inMemoryDatabase();
    final cache = JapaneseAsmrCache(database: database);
    await cache.readTagObservations(['8460']);
    await database.database.insert('japanese_asmr_cache_v1', {
      'kind': 'observation',
      'cache_key': '8460',
      'payload': '{"slug":"healing","post":"42"}',
      'stored_at': 0,
    });

    final observations = await cache.readTagObservations(['8460']);
    expect(observations['8460']?.observedSlug, 'healing');
    expect(observations['8460']?.resolvedSlug, isNull);
    expect(observations['8460']?.observedLabel, isNull);
    expect(observations['8460']?.hasPositionEvidence, isFalse);
    expect(observations['8460']?.conflictPostId, isNull);
  });

  test(
    'legacy observations are readable but do not anchor new aliases',
    () async {
      final database = await inMemoryDatabase();
      final cache = JapaneseAsmrCache(database: database);
      await cache.readTagObservations(['8460']);
      await database.database.insert('japanese_asmr_cache_v1', {
        'kind': 'observation',
        'cache_key': '8460',
        'payload': '{"slug":"healing","post":"42"}',
        'stored_at': 0,
      });

      final result = await cache.observeDetailTags(
        archive: _archive('43', ['8460', '8461']),
        detail: _detail('43', ['healing', '癒し']),
      );

      expect(result.written, 0);
      expect(result.unresolved, 2);
      final observations = await cache.readTagObservations(['8460', '8461']);
      expect(observations['8460']?.observedSlug, 'healing');
      expect(observations['8460']?.resolvedSlug, isNull);
      expect(observations.containsKey('8461'), isFalse);
    },
  );
}

JapaneseAsmrEntry _archive(String postId, List<String> tokens) =>
    JapaneseAsmrEntry(
      postId: postId,
      title: 'Archive',
      archiveTagTokens: tokens,
    );

JapaneseAsmrEntry _detail(
  String postId,
  List<String> slugs, {
  Map<String, String> labels = const {},
}) => JapaneseAsmrEntry(
  postId: postId,
  title: 'Detail',
  tags: [
    for (final slug in slugs)
      JapaneseAsmrTag(slug: slug, label: labels[slug] ?? slug),
  ],
);
