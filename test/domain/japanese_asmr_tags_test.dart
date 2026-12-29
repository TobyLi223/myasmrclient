import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/domain/japanese_asmr_tags.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('archive tags use exact readable slugs and verified translations', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [
        JapaneseAsmrTag(slug: 'healing', label: 'Healing 【癒し】'),
        JapaneseAsmrTag(slug: 'whisper', label: 'ささやき'),
        JapaneseAsmrTag(slug: 'sleep', label: 'Sleep'),
        JapaneseAsmrTag(slug: 'adult', label: '18禁'),
        JapaneseAsmrTag(slug: '2026', label: '2026'),
        JapaneseAsmrTag(slug: '8460', label: '耳かき'),
        JapaneseAsmrTag(slug: 'same', label: '耳かき'),
        JapaneseAsmrTag(slug: 'same', label: '添い寝'),
      ],
      chineseNames: const {'癒し': '治愈'},
    );

    final tags = resolver.archiveTags([
      'whisper',
      'healing',
      'heal',
      'sleep',
      'adult',
      '2026',
      '8460',
      'same',
      'healing',
    ]);

    expect(tags.map((tag) => (tag.slug, tag.label)), [
      ('whisper', 'ささやき'),
      ('healing', '治愈'),
      ('heal', 'heal'),
      ('sleep', 'Sleep'),
    ]);
  });

  test('archive tags retain readable slugs missing from the directory', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [JapaneseAsmrTag(slug: 'known', label: 'Known 【既知】')],
    );

    final tags = resolver.archiveTags([
      'known',
      'new-tag',
      '%e8%80%b3%e3%81%8b%e3%81%8d',
    ]);

    expect(tags.map((tag) => (tag.slug, tag.label)), [
      ('known', '既知'),
      ('new-tag', 'new tag'),
      ('耳かき', '耳かき'),
    ]);
  });

  test('detail tags preserve canonical slugs without a directory', () {
    final resolver = JapaneseAsmrTagResolver(chineseNames: const {'耳かき': '掏耳'});

    final tags = resolver.detailTags(const [
      JapaneseAsmrTag(slug: '耳かき', label: 'Ear Cleaning 【耳かき】'),
      JapaneseAsmrTag(slug: '添い寝', label: '添い寝'),
      JapaneseAsmrTag(slug: 'sleep', label: 'Sleep'),
      JapaneseAsmrTag(slug: 'r-15', label: 'R-15'),
      JapaneseAsmrTag(slug: '全年齢', label: '全年齢'),
      JapaneseAsmrTag(slug: '2026', label: '2026'),
    ]);

    expect(tags.map((tag) => (tag.slug, tag.label)), [
      ('耳かき', '掏耳'),
      ('添い寝', '添い寝'),
      ('sleep', 'Sleep'),
    ]);
  });

  test('detail tags use bilingual directory names for English-only labels', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [
        JapaneseAsmrTag(slug: 'healing', label: 'Healing 【癒し】'),
      ],
      chineseNames: const {'癒し': '治愈'},
    );

    final tags = resolver.detailTags(const [
      JapaneseAsmrTag(slug: 'healing', label: 'Healing'),
    ]);

    expect(tags.map((tag) => tag.label), ['治愈']);
  });

  test('archive tags do not translate duplicate Japanese directory names', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [
        JapaneseAsmrTag(slug: 'whisper', label: 'Whisper 【ささやき】'),
        JapaneseAsmrTag(slug: 'ささやき', label: 'ささやき'),
      ],
      chineseNames: const {'ささやき': '轻声'},
    );

    final tags = resolver.archiveTags(['whisper']);

    expect(tags.map((tag) => (tag.slug, tag.label)), [('whisper', 'ささやき')]);
  });

  test('archive tags show an exact repeated UI label once', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [
        JapaneseAsmrTag(slug: 'whisper', label: 'Whisper 【ささやき】'),
        JapaneseAsmrTag(slug: 'ささやき', label: 'ささやき'),
        JapaneseAsmrTag(slug: 'healing', label: '癒し'),
      ],
    );

    final tags = resolver.archiveTags(['whisper', 'healing', 'ささやき']);

    expect(tags.map((tag) => (tag.slug, tag.label)), [
      ('whisper', 'ささやき'),
      ('healing', '癒し'),
    ]);
  });

  test('archive tags deduplicate case-insensitive display names', () {
    final resolver = JapaneseAsmrTagResolver(
      directory: const [
        JapaneseAsmrTag(slug: 'uppercase', label: 'ASMR'),
        JapaneseAsmrTag(slug: 'lowercase', label: 'asmr'),
      ],
    );

    final tags = resolver.archiveTags(['uppercase', 'lowercase']);

    expect(tags.map((tag) => (tag.slug, tag.label)), [('uppercase', 'ASMR')]);
  });

  test('detail tags deduplicate after display names are resolved', () {
    final resolver = JapaneseAsmrTagResolver(
      chineseNames: const {'耳かき': '掏耳', 'みみかき': '掏耳'},
    );
    final rawTags = [
      const JapaneseAsmrTag(slug: 'ear-cleaning', label: '耳かき'),
      const JapaneseAsmrTag(slug: 'sleep', label: '添い寝'),
      const JapaneseAsmrTag(slug: 'みみかき', label: 'みみかき'),
    ];

    final tags = resolver.detailTags(rawTags);

    expect(tags.map((tag) => (tag.slug, tag.label)), [
      ('ear-cleaning', '掏耳'),
      ('sleep', '添い寝'),
    ]);
    expect(rawTags.map((tag) => tag.label), ['耳かき', '添い寝', 'みみかき']);
  });

  test('detail tags deduplicate case-insensitive display names', () {
    final resolver = JapaneseAsmrTagResolver();

    final tags = resolver.detailTags(const [
      JapaneseAsmrTag(slug: 'uppercase', label: 'ASMR'),
      JapaneseAsmrTag(slug: 'lowercase', label: 'asmr'),
    ]);

    expect(tags.map((tag) => (tag.slug, tag.label)), [('uppercase', 'ASMR')]);
  });
}
