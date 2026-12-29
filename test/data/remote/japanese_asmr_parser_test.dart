import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/data/remote/japanese_asmr_parser.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

String _fixture(String name) =>
    File('test/fixtures/japanese_asmr_$name.html').readAsStringSync();

void main() {
  const parser = JapaneseAsmrParser();

  test('archive keeps article identity, unverified tokens, and page link', () {
    final page = parser.parseArchive(
      _fixture('archive'),
      pageUri: Uri.parse('https://japaneseasmr.com/tag/girl/'),
    );

    expect(page.items.map((entry) => entry.postId), [
      '153271',
      '153272',
      '153273',
    ]);
    final item = page.items.first;
    expect(item.pageUri, Uri.parse('https://japaneseasmr.com/153271/'));
    expect(item.rj, 'RJ01794071');
    expect(item.title, '[261214] [Sample Circle] Quiet room (RJ01794071)');
    expect(item.sitePublishedAt, '2026-12-14T09:00:00+09:00');
    expect(item.releaseDate, isNull);
    expect(item.circle, 'Sample Circle');
    expect(item.voiceActors, ['Rio Fujimura', '赤井るーと']);
    expect(item.coverUrl, 'https://pic.weeabo0.xyz/RJ01794071_img_main.jpg');
    expect(item.categories.map((tag) => tag.slug), ['rating/r-15', '072labo']);
    expect(item.categories.map((tag) => tag.label), [
      'NSFW (R-15)',
      'Sample Circle',
    ]);
    expect(page.items[1].categories.map((tag) => tag.slug), ['rating/extreme']);
    expect(page.items[1].categories.map((tag) => tag.label), ['Extreme']);
    expect(item.tags, isEmpty);
    expect(item.archiveTagTokens, [
      '956',
      'asmr',
      '2024',
      '%e8%80%b3%e3%81%8b%e3%81%8d',
    ]);
    expect(page.items[1].rj, isNull);
    expect(page.items[2].rj, isNull);
    expect(
      page.nextPage,
      Uri.parse('https://japaneseasmr.com/tag/girl/page/2/'),
    );
  });

  test('an archive does not follow a next link into another rating', () {
    final page = parser.parseArchive(
      _fixture(
        'archive',
      ).replaceFirst('/tag/girl/page/2/', '/category/rating/extreme/page/2/'),
      pageUri: Uri.parse('https://japaneseasmr.com/category/rating/sfw/'),
    );

    expect(page.items, isNotEmpty);
    expect(page.nextPage, isNull);
  });

  test('an archive does not follow a next link changing the search term', () {
    final page = parser.parseArchive(
      _fixture('archive').replaceFirst('/tag/girl/page/2/', '/page/2/?s=other'),
      pageUri: Uri.parse('https://japaneseasmr.com/?s=original'),
    );

    expect(page.items, isNotEmpty);
    expect(page.nextPage, isNull);
  });

  test('new detail separates public tags from database and DLsite metadata', () {
    final item = parser.parseDetail(_fixture('detail_new'), postId: '153115');

    expect(item.rj, 'RJ01784736');
    expect(item.title, 'Quiet evening');
    expect(item.coverUrl, 'https://pic.weeabo0.xyz/RJ01784736_img_main.jpg');
    expect(item.sitePublishedAt, '2026-12-10');
    expect(item.releaseDate, '2026-11-30');
    expect(item.voiceActors, ['Sakura Tange', 'Korisu']);
    expect(item.circle, 'Sample Circle');
    expect(item.categories.map((tag) => tag.label), ['SFW', 'Sample Circle']);
    expect(item.tags.map((tag) => tag.slug), ['asmr', '耳かき', '2026']);
    expect(item.tags.map((tag) => tag.label), ['ASMR', '耳かき', '2026']);
    expect(item.sourceMetadata['dbTags'], 'Database ASMR, Database rest');
    expect(item.sourceMetadata['dlsiteEnTags'], 'ASMR, Ear Cleaning');
    expect(item.sourceMetadata['dlsiteJpTags'], 'ASMR, 耳かき');
    expect(item.sourceMetadata['ageRating'], '全年齢');
    expect(item.description, 'STORY\n夜の物語。\n短い紹介。\n静かな場所。');
    expect(item.toJson()['descriptionImages'], [
      'https://japaneseasmr.com/wp-content/uploads/2026/12/story-image.webp',
    ]);
    expect(
      JapaneseAsmrEntry.fromJson(item.toJson()).toJson()['descriptionImages'],
      ['https://japaneseasmr.com/wp-content/uploads/2026/12/story-image.webp'],
    );
    expect(item.audioUrl, 'https://v.weeab0o.xyz/fixture-track.m3u8');
    expect(
      item.chapters.map((chapter) => (chapter.title, chapter.start.inSeconds)),
      [('Track Zero', 0), ('Track One', 325)],
    );
  });

  test('detail reads bilingual CV tags outside the entry content', () {
    const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/153115/"></head>
<body><main><h1>Quiet evening</h1>
  <div class="entry-content"><p id="voice_actors">CV: Haruru Akiyama</p></div>
  <p class="post-meta post-tags"><strong>Tags:</strong>
    <a href="/tag/haruru-akiyama/" rel="tag">Haruru Akiyama 【秋山はるる】</a>
  </p>
  <div id="yarpp_widget-3"><a href="/tag/unrelated/" rel="tag">Unrelated</a></div>
</main></body></html>
''';

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.voiceActors, ['Haruru Akiyama']);
    expect(item.tags.map((tag) => (tag.slug, tag.label)), [
      ('haruru-akiyama', 'Haruru Akiyama 【秋山はるる】'),
    ]);
  });

  test('detail parses sidebar recommendations and published comments only', () {
    const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/153115/"></head>
<body><main><h1>Work title</h1>
  <div class="entry-content">
    <div id="desc" itemprop="description" class="work_parts_container">
      <p>Work description</p>
    </div>
  </div>
  <p style="text-align:center">Random post</p>
  <a href="/68923/" title="Random post">
    <img data-src="https://pic.weeabo0.xyz/RJ410067_img_main.jpg">
  </a>
  <aside class="site-column-aside">
    <div class="widget widget_text">
      <p class="widget-title">Featured Posts</p>
      <div class="textwidget">
        <p><a href="/138259/"><img data-src="https://pic.weeabo0.xyz/RJ01473335_img_main.jpg"></a></p>
        <p><a href="/150849/"><img data-src="https://pic.weeabo0.xyz/RJ01680973_img_main.jpg"></a></p>
      </div>
    </div>
    <div id="yarpp_widget-3" class="widget widget_yarpp_widget">
      <div class="yarpp-related">
        <p class="widget-title">More Like This</p>
        <ul>
          <li><a href="/97797/" title="Related first">
            <span class="crp_title">Related first</span>
            <img data-src="https://pic.weeabo0.xyz/RJ01030355_img_main.jpg">
          </a><span class="crp_date">July 21, 2023</span></li>
          <li><a href="/6164/" title="Related second">
            <span class="crp_title">Related second</span>
            <img data-src="https://pic.weeabo0.xyz/RJ254084_img_main.jpg">
          </a><span class="crp_date">May 30, 2019</span></li>
        </ul>
      </div>
    </div>
  </aside>
  <div id="ilovewp-comments" class="comments-area">
    <form id="commentform"><textarea name="comment">Do not import this form</textarea></form>
    <h2 class="comments-title">2 comments</h2>
    <ol class="comment-list">
      <li id="comment-1" class="comment depth-1">
        <cite class="fn">Guest One</cite>
        <div class="comment-metadata"><time datetime="2026-12-01T03:04:00+09:00">Dec 1</time></div>
        <div class="comment-content"><p>First paragraph.</p><p>Second paragraph.</p></div>
        <ul class="children"><li id="comment-2" class="comment depth-2">
          <cite class="fn">Guest Two</cite>
          <div class="comment-content"><p>A reply.</p></div>
        </li></ul>
      </li>
    </ol>
  </div>
</main></body></html>
''';

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.randomPost?.postId, '68923');
    expect(
      item.randomPost?.coverUrl,
      'https://pic.weeabo0.xyz/RJ410067_img_main.jpg',
    );
    expect(item.featuredPosts.map((post) => post.postId), ['138259', '150849']);
    expect(item.moreLikeThis.map((post) => post.postId), ['97797', '6164']);
    expect(item.moreLikeThis.first.title, 'Related first');
    expect(item.moreLikeThis.first.updatedAt, 'July 21, 2023');
    expect(item.commentCount, 2);
    expect(
      item.comments.map(
        (comment) =>
            (comment.id, comment.author, comment.content, comment.depth),
      ),
      [
        ('comment-1', 'Guest One', 'First paragraph.\nSecond paragraph.', 1),
        ('comment-2', 'Guest Two', 'A reply.', 2),
      ],
    );
    expect(item.description, 'Work description');

    final restored = JapaneseAsmrEntry.fromJson(item.toJson());
    expect(restored.randomPost?.postId, '68923');
    expect(restored.featuredPosts.map((post) => post.postId), [
      '138259',
      '150849',
    ]);
    expect(restored.moreLikeThis.first.updatedAt, 'July 21, 2023');
    expect(restored.comments.last.depth, 2);
  });

  test('detail resolves RJ from an exact main-cover filename', () {
    const body = '''
<html><head>
  <link rel="canonical" href="https://japaneseasmr.com/153115/">
  <meta property="og:image" content="https://pic.weeabo0.xyz/RJ01784736_img_main.jpg">
</head><body><main><h1>Quiet evening</h1>
  <div class="entry-content"><p>作品紹介</p></div>
</main></body></html>
''';

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.rj, 'RJ01784736');
  });

  test(
    'detail resolves RJ from the fallback cover when og:image is absent',
    () {
      const body = '''
<html><head>
  <link rel="canonical" href="https://japaneseasmr.com/153115/">
</head><body><main><h1>Quiet evening</h1>
  <img class="wp-post-image" src="https://pic.weeabo0.xyz/RJ01784736_img_main.jpg">
  <div class="entry-content"><p>作品紹介</p></div>
</main></body></html>
''';

      final item = parser.parseDetail(body, postId: '153115');

      expect(item.coverUrl, 'https://pic.weeabo0.xyz/RJ01784736_img_main.jpg');
      expect(item.rj, 'RJ01784736');
    },
  );

  test('detail parser retains CV lists with more than two names', () {
    final body = _fixture('detail_new').replaceAll(
      'Sakura Tange, Korisu',
      'Voice One, Voice Two、Voice Three，Voice Four; Voice Five；Voice Six',
    );

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.voiceActors, [
      'Voice One',
      'Voice Two',
      'Voice Three',
      'Voice Four',
      'Voice Five',
      'Voice Six',
    ]);
  });

  test('classic detail follows the default player option', () {
    final item = parser.parseDetail(_fixture('detail_old'), postId: '35977');

    expect(item.rj, 'RJ303488');
    expect(item.sitePublishedAt, '2020-11-16T00:00:00+09:00');
    expect(item.releaseDate, isNull);
    expect(item.voiceActors, ['Korisu']);
    expect(item.tags.map((tag) => tag.label), ['Binaural', 'R-15']);
    expect(item.description, '静かな作品です。\nもう一つの段落。');
    expect(item.audioUrl, 'https://v.weeab0o.xyz/fallback-track.m4a');
    expect(item.chapters, isEmpty);
  });

  test('classic player resolves audio sources lazy-loaded into data-src', () {
    const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Classic fixture</h1><div class="entry-content">
  <select id="selectSource">
    <option value="0" disabled selected>Select</option>
    <option value="audioplayer">Audio</option>
    <option value="cleanp_audio">Audio | Alt Player</option>
  </select>
  <div id="audioplayer"><audio controls>
    <source id="a_mp3" data-src="https://v.weeab0o.xyz/classic-lazy.mp3" type="audio/mpeg">
    <source id="a_m4a" data-src="https://v.weeab0o.xyz/classic-lazy.m4a" type="audio/mp4">
  </audio></div>
</div></main></body></html>
''';

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.audioUrl, 'https://v.weeab0o.xyz/classic-lazy.mp3');
    expect(item.hasUnresolvedAudioSource, isFalse);
  });

  test(
    'classic detail skips the disabled placeholder and collapses audio formats',
    () {
      const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Classic fixture</h1><div class="entry-content">
  <select id="selectSource">
    <option value="0" disabled selected>Select</option>
    <option value="audioplayer">Audio</option>
    <option value="cleanp_audio">Audio | Alt Player</option>
    <option value="dl_links">Download</option>
  </select>
  <div id="cleanp_audio"><video>
    <source src="https://v.weeab0o.xyz/alt-track.mp3" type="audio/mpeg">
    <source src="https://v.weeab0o.xyz/alt-track.m4a" type="audio/mp4">
  </video></div>
  <div id="audioplayer"><audio controls>
    <source id="a_mp3" src="https://v.weeab0o.xyz/classic-track.mp3" type="audio/mpeg">
    <source id="a_m4a" src="https://v.weeab0o.xyz/classic-track.m4a" type="audio/mp4">
  </audio></div>
</div></main></body></html>
''';

      final item = parser.parseDetail(body, postId: '35977');

      expect(item.audioUrl, 'https://v.weeab0o.xyz/classic-track.mp3');
      expect(item.chapters, isEmpty);
    },
  );

  test('classic detail keeps the full description and its images', () {
    final longDescription = 'あ' * 1400;
    final body =
        '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Classic fixture</h1><div class="entry-content">
  <div id="englishDesc"><p>Not the Japanese description.</p></div>
  <div id="desc"><div itemprop="description" class="work_parts_container">
    <div class="work_parts type_text"><div class="work_parts_area">
      <p>$longDescription</p>
      <p><img data-src="/wp-content/uploads/classic-story.webp"></p>
    </div></div>
  </div></div>
</div></main></body></html>
''';

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.description, longDescription);
    expect(item.descriptionImages, [
      'https://japaneseasmr.com/wp-content/uploads/classic-story.webp',
    ]);
  });

  test(
    'detail prefers complete description content and lazy srcset images',
    () {
      const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Classic fixture</h1><div class="entry-content">
  <div id="desc"><p>Short placeholder.</p></div>
  <section class="c-productContent">
    <p>The full Japanese work description.</p>
    <figure><picture>
      <source data-lazy-srcset="/wp-content/uploads/story-full.webp 1x">
      <img src="/wp-content/uploads/loading-placeholder.jpg">
    </picture></figure>
  </section>
</div></main></body></html>
''';

      final item = parser.parseDetail(body, postId: '35977');

      expect(item.description, 'The full Japanese work description.');
      expect(item.descriptionImages, [
        'https://japaneseasmr.com/wp-content/uploads/story-full.webp',
      ]);
    },
  );

  test('detail merges separate description sections and their images', () {
    const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Classic fixture</h1><div class="entry-content">
  <section class="c-productContent">
    <p>First description section.</p>
    <img data-src="/wp-content/uploads/first.webp">
  </section>
  <section class="c-productContent">
    <p>Second description section.</p>
    <picture><source data-srcset="/wp-content/uploads/second.webp 1x"></picture>
  </section>
  <section class="c-productContent"><p>Final description section.</p>
    <img data-lazy-src="/wp-content/uploads/final.webp">
  </section>
</div></main></body></html>
''';

    final item = parser.parseDetail(body, postId: '35977');

    expect(
      item.description,
      'First description section.\n'
      'Second description section.\n'
      'Final description section.',
    );
    expect(item.descriptionImages, [
      'https://japaneseasmr.com/wp-content/uploads/first.webp',
      'https://japaneseasmr.com/wp-content/uploads/second.webp',
      'https://japaneseasmr.com/wp-content/uploads/final.webp',
    ]);
  });

  test('detail preserves inline description image order and accepts image URLs without extensions', () {
    const body = '''
<html><head><link rel="canonical" href="https://japaneseasmr.com/35977/"></head>
<body><main><h1>Inline description</h1><div class="entry-content">
  <div id="desc">
    <p>First paragraph.</p>
    <p><img data-src="https://pic.weeabo0.xyz/description/first"></p>
    <p>Second paragraph.</p>
  </div>
</div></main></body></html>
''';

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.description, 'First paragraph.\nSecond paragraph.');
    expect(item.descriptionImages, [
      'https://pic.weeabo0.xyz/description/first',
    ]);
    expect(
      item.descriptionParts.map(
        (part) => part.text ?? '[image:${part.imageUrl}]',
      ),
      [
        'First paragraph.',
        '[image:https://pic.weeabo0.xyz/description/first]',
        'Second paragraph.',
      ],
    );
  });

  test('classic detail follows an explicitly selected player option', () {
    final body = _fixture('detail_old').replaceFirst(
      '<option value="cleanp_audio">Audio | Alt Player</option>',
      '<option value="cleanp_audio" selected>Audio | Alt Player</option>',
    );

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.audioUrl, 'https://v.weeab0o.xyz/fixture-track.mp3');
  });

  test('classic detail accepts HLS in its chosen audio player', () {
    final body = _fixture('detail_old')
        .replaceFirst('fallback-track.m4a', 'classic-track.m3u8')
        .replaceFirst(
          'type="audio/mp4"',
          'type="application/vnd.apple.mpegurl"',
        );

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.audioUrl, 'https://v.weeab0o.xyz/classic-track.m3u8');
  });

  test('conflicting new player sources do not guess or retain chapters', () {
    final body = _fixture('detail_new').replaceFirst(
      '<audio id="audio" controls src="https://v.weeab0o.xyz/fixture-track.m3u8"></audio>',
      '<audio id="audio" controls src="https://v.weeab0o.xyz/other-track.m3u8"></audio>',
    );

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.audioUrl, isNull);
    expect(item.chapters, isEmpty);
  });

  test('new player rejects competing HLS declarations in one wrapper', () {
    final body = _fixture('detail_new').replaceFirst(
      '</video>',
      '<source src="https://v.weeab0o.xyz/competing-fixture.m3u8"></video>',
    );

    final item = parser.parseDetail(body, postId: '153115');

    expect(item.audioUrl, isNull);
    expect(item.chapters, isEmpty);
  });

  test('new player switch buttons normalize to one unified audio source', () {
    final item = parser.parseDetail(_fixture('detail_new'), postId: '153115');

    expect(item.audioUrl, 'https://v.weeab0o.xyz/fixture-track.m3u8');
    expect(item.chapters.map((chapter) => chapter.title), [
      'Track Zero',
      'Track One',
    ]);
  });

  test('new player media remains available without the web switch buttons', () {
    final document = html.parse(_fixture('detail_new'));
    document.querySelector('#select-id')!.remove();

    final item = parser.parseDetail(
      document.documentElement!.outerHtml,
      postId: '153115',
    );

    expect(item.audioUrl, 'https://v.weeab0o.xyz/fixture-track.m3u8');
    expect(item.chapters.map((chapter) => chapter.start.inSeconds), [0, 325]);
  });

  test('classic player skips an unsafe source before the valid fallback', () {
    final body = _fixture('detail_old').replaceFirst(
      'https://v.weeab0o.xyz/fixture-track.mp3',
      'https://other.example/fixture-track.mp3',
    );

    final item = parser.parseDetail(body, postId: '35977');

    expect(item.audioUrl, 'https://v.weeab0o.xyz/fallback-track.m4a');
  });

  test('does not trust a detail page for a different article', () {
    expect(
      () => parser.parseDetail(_fixture('detail_new'), postId: '35977'),
      throwsFormatException,
    );
  });

  test(
    'directory deduplicates tag groups but preserves numeric year slugs',
    () {
      final tags = parser.parseTagDirectory(_fixture('tag_directory'));

      expect(tags.map((tag) => (tag.slug, tag.label)), [
        ('2024', '2024'),
        ('全年齢', '全年齢'),
        ('asmr', 'ASMR'),
      ]);
    },
  );

  test('cache JSON round trips source provenance and the next page cursor', () {
    final page = JapaneseAsmrPage(
      items: [parser.parseDetail(_fixture('detail_new'), postId: '153115')],
      nextPage: Uri.parse('https://japaneseasmr.com/page/2/'),
    );
    final json = jsonDecode(jsonEncode(page.toJson())) as Map<String, dynamic>;
    final restored = JapaneseAsmrPage.fromJson(json);

    expect(restored.nextPage, Uri.parse('https://japaneseasmr.com/page/2/'));
    expect(restored.items.single.postId, '153115');
    expect(restored.items.single.tags.first.label, 'ASMR');
    expect(restored.items.single.sourceMetadata['ageRating'], '全年齢');
    expect(restored.items.single.description, contains('夜の物語。'));
    expect(
      restored.items.single.audioUrl,
      'https://v.weeab0o.xyz/fixture-track.m3u8',
    );
    expect(
      restored.items.single.chapters.map(
        (chapter) => (chapter.title, chapter.start.inSeconds),
      ),
      [('Track Zero', 0), ('Track One', 325)],
    );
  });

  test('cache JSON rejects unsafe audio URLs and dependent chapters', () {
    final unsafeUrls = [
      42,
      Uri.https('other.example', '/fixture-track.m3u8').toString(),
      Uri.http('v.weeab0o.xyz', '/fixture-track.m3u8').toString(),
      Uri.https('v.weeab0o.xyz', '/fixture-track.m3u8', {
        'placeholder': '1',
      }).toString(),
      'https://user@v.weeab0o.xyz/fixture-track.m3u8',
      'https://@v.weeab0o.xyz/fixture-track.m3u8',
      'https://v.weeab0o.xyz:444/fixture-track.m3u8',
      'https://v.weeab0o.xyz/fixture-track.m3u8#0',
      Uri.https('v.weeab0o.xyz', '/fixture-track.mp4').toString(),
    ];

    for (final audioUrl in unsafeUrls) {
      final restored = JapaneseAsmrEntry.fromJson({
        'postId': '42',
        'title': 'Fixture',
        'audioUrl': audioUrl,
        'chapters': [
          {'title': 'Track Zero', 'startMilliseconds': 0},
        ],
      });

      expect(restored.audioUrl, isNull, reason: '$audioUrl');
      expect(restored.chapters, isEmpty, reason: '$audioUrl');
    }
  });

  test('cache JSON keeps only valid ordered unique chapter times', () {
    final restored = JapaneseAsmrEntry.fromJson({
      'postId': '42',
      'title': 'Fixture',
      'audioUrl': 'https://v.weeab0o.xyz/fixture-track.m3u8',
      'chapters': [
        {'title': 'Track Zero', 'startMilliseconds': 0},
        {'title': 'Duplicate', 'startMilliseconds': 0},
        {'title': 'Out of order', 'startMilliseconds': -1},
        {'title': 'Overflow', 'startMilliseconds': 9223372036854775807},
        {'title': 'Track One', 'startMilliseconds': 325000},
        {'title': 'Earlier', 'startMilliseconds': 200000},
        {'title': 'Track Two', 'startMilliseconds': 500000},
        {'title': '', 'startMilliseconds': 600000},
      ],
    });

    expect(
      restored.chapters.map(
        (chapter) => (chapter.title, chapter.start.inSeconds),
      ),
      [('Track Zero', 0), ('Track One', 325), ('Track Two', 500)],
    );
  });
}
