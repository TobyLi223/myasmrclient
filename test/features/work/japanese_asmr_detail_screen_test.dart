import 'dart:async';

import 'package:asmr_client/data/local/app_settings_repository.dart';
import 'package:asmr_client/data/local/translation_credential_store.dart';
import 'package:asmr_client/data/remote/japanese_asmr_repository.dart';
import 'package:asmr_client/data/translation_service.dart';
import 'package:asmr_client/domain/japanese_asmr_entry.dart';
import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/translation_provider.dart';
import 'package:asmr_client/domain/work.dart';
import 'package:asmr_client/features/settings/translation_service_scope.dart';
import 'package:asmr_client/features/work/japanese_asmr_detail_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _archive = JapaneseAsmrEntry(postId: '123', title: '归档标题');
const _cached = JapaneseAsmrEntry(
  postId: '123',
  title: '缓存标题',
  description: '缓存简介',
);
const _fresh = JapaneseAsmrEntry(
  postId: '123',
  title: '网络标题',
  description: 'ネットのあらすじ',
  rj: 'RJ000123',
);
const _playable = JapaneseAsmrEntry(
  postId: '123',
  title: '可播放作品',
  audioUrl: 'https://v.weeab0o.xyz/audio/full.m3u8',
  chapters: [
    JapaneseAsmrChapter(title: '开始', start: Duration.zero),
    JapaneseAsmrChapter(title: '第五分二十五秒', start: Duration(seconds: 325)),
  ],
);
const _nextPlayable = JapaneseAsmrEntry(
  postId: '456',
  title: '下一部作品',
  audioUrl: 'https://v.weeab0o.xyz/audio/next.mp3',
  chapters: [JapaneseAsmrChapter(title: '下一部作品章节', start: Duration.zero)],
);

void main() {
  testWidgets('uses the shared work-detail visual structure', (tester) async {
    const entry = JapaneseAsmrEntry(
      postId: '123',
      title: '统一详情布局',
      rj: 'RJ000123',
      coverUrl: 'https://japaneseasmr.com/cover.webp',
      circle: '测试社团',
      voiceActors: ['测试声优'],
      audioUrl: 'https://v.weeab0o.xyz/audio/full.m3u8',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: entry,
          loadDetail: () async => entry,
          displayTags: (_) => const ['治愈'],
          onPlay: (_, {initialPosition}) async {},
          onDownload: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('japanese-asmr-detail-hero')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('japanese-asmr-detail-cover')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('japanese-asmr-detail-title')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('japanese-asmr-detail-info-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('japanese-asmr-detail-action-bar')),
      findsOneWidget,
    );
    expect(find.text('RJ000123'), findsOneWidget);
    expect(find.text('测试社团'), findsOneWidget);
    expect(find.text('测试声优'), findsOneWidget);
  });

  testWidgets('shows all JA recommendation groups and published comments', (
    tester,
  ) async {
    const entry = JapaneseAsmrEntry(
      postId: '123',
      title: '带推荐和评论',
      randomPost: JapaneseAsmrRelatedPost(
        postId: '456',
        coverUrl: 'https://pic.weeabo0.xyz/random.jpg',
      ),
      featuredPosts: [
        JapaneseAsmrRelatedPost(
          postId: '457',
          coverUrl: 'https://pic.weeabo0.xyz/featured.jpg',
        ),
      ],
      moreLikeThis: [
        JapaneseAsmrRelatedPost(
          postId: '458',
          coverUrl: 'https://pic.weeabo0.xyz/related.jpg',
          title: '相似作品标题',
          updatedAt: '2026-12-10',
        ),
      ],
      comments: [
        JapaneseAsmrComment(
          id: 'comment-1',
          author: '留言者',
          content: '作品评论正文',
          publishedAt: '2026-12-11T10:30:00+09:00',
        ),
      ],
      commentCount: 1,
    );
    final opened = <Uri>[];

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: entry,
          loadDetail: () async => entry,
          displayTags: (_) => const [],
          openInBrowser: (uri) async => opened.add(uri),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('评论（1）'),
      450,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Random post'), findsOneWidget);
    expect(find.text('Featured Posts'), findsOneWidget);
    expect(find.text('More Like This'), findsOneWidget);
    expect(find.text('相似作品标题'), findsOneWidget);
    expect(find.text('更新：2026-12-10'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('japanese-asmr-comments')),
      findsOneWidget,
    );
    expect(find.text('评论（1）'), findsOneWidget);
    expect(find.text('作品评论正文'), findsOneWidget);

    final randomCover = find.byKey(
      const ValueKey('japanese-asmr-related-cover-456'),
    );
    await tester.ensureVisible(randomCover);
    await tester.tap(randomCover);
    await tester.pumpAndSettle();

    expect(opened, [Uri.parse('https://japaneseasmr.com/456/')]);
  });

  testWidgets('submits a comment only after tapping and reports acceptance', (
    tester,
  ) async {
    final submission = Completer<void>();
    final submitted = <({String postId, String author, String comment})>[];
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _archive,
          displayTags: (_) => const [],
          onSubmitComment:
              ({
                required String postId,
                required String author,
                required String comment,
              }) {
                submitted.add((
                  postId: postId,
                  author: author,
                  comment: comment,
                ));
                return submission.future;
              },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final commentField = find.byKey(
      const ValueKey('japanese-asmr-comment-input'),
    );
    await tester.ensureVisible(commentField);
    await tester.enterText(commentField, '作品很棒，特别喜欢结尾。');
    await tester.enterText(
      find.byKey(const ValueKey('japanese-asmr-comment-author')),
      '听众',
    );
    expect(submitted, isEmpty);

    final submitButton = find.byKey(
      const ValueKey('japanese-asmr-submit-comment'),
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(submitButton);
    await tester.pump();
    expect(submitted, [(postId: '123', author: '听众', comment: '作品很棒，特别喜欢结尾。')]);

    submission.complete();
    await tester.pumpAndSettle();
    expect(find.text('评论已提交，等待站点审核。'), findsOneWidget);
  });

  testWidgets('does not submit an empty comment', (tester) async {
    var submissions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _archive,
          displayTags: (_) => const [],
          onSubmitComment:
              ({
                required String postId,
                required String author,
                required String comment,
              }) async {
                submissions++;
              },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final submitButton = find.byKey(
      const ValueKey('japanese-asmr-submit-comment'),
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(submissions, 0);
  });

  testWidgets('warns the user to verify comments after an uncertain failure', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _archive,
          displayTags: (_) => const [],
          onSubmitComment:
              ({required postId, required author, required comment}) async {
                throw const JapaneseAsmrCommentSubmissionException();
              },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('japanese-asmr-comment-input')),
      '请确认评论是否收到了。',
    );
    final submitButton = find.byKey(
      const ValueKey('japanese-asmr-submit-comment'),
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(find.text('提交结果无法确认。请先刷新评论列表，确认后再决定是否重新提交。'), findsOneWidget);
  });

  testWidgets(
    'plays chapters from the selected position and caches one track',
    (tester) async {
      final starts = <Duration?>[];
      final cachedEntries = <JapaneseAsmrEntry>[];
      await tester.pumpWidget(
        MaterialApp(
          home: JapaneseAsmrDetailScreen(
            entry: _playable,
            loadDetail: () async => _playable,
            displayTags: (_) => const [],
            onPlay: (entry, {initialPosition}) async {
              expect(entry, same(_playable));
              starts.add(initialPosition);
            },
            onDownload: (entry) async => cachedEntries.add(entry),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('播放'), findsOneWidget);
      expect(find.text('缓存音频'), findsOneWidget);
      expect(find.text('章节'), findsOneWidget);

      await tester.tap(find.text('开始'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第五分二十五秒'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('缓存音频'));
      await tester.pumpAndSettle();

      expect(starts, [Duration.zero, const Duration(seconds: 325)]);
      expect(cachedEntries, [same(_playable)]);
    },
  );

  testWidgets('shows images included in the work description', (tester) async {
    final entry = JapaneseAsmrEntry.fromJson({
      'postId': '123',
      'title': '带简介图片的作品',
      'description': '简介文字',
      'descriptionImages': [
        'https://japaneseasmr.com/wp-content/uploads/story-image.webp',
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: entry,
          loadDetail: () async => entry,
          displayTags: (_) => const [],
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('japanese-asmr-description-image-0')),
      findsOneWidget,
    );
  });

  testWidgets('keeps description images between their surrounding text', (
    tester,
  ) async {
    final entry = JapaneseAsmrEntry(
      postId: '123',
      title: '简介图片顺序',
      description: '第一段\n第二段',
      descriptionParts: const [
        JapaneseAsmrDescriptionPart.text('第一段'),
        JapaneseAsmrDescriptionPart.image(
          'https://pic.weeabo0.xyz/description/first',
        ),
        JapaneseAsmrDescriptionPart.text('第二段'),
      ],
      descriptionImages: const ['https://pic.weeabo0.xyz/description/first'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: entry,
          loadDetail: () async => entry,
          displayTags: (_) => const [],
        ),
      ),
    );
    await tester.pump();

    final first = tester.getTopLeft(find.text('第一段')).dy;
    final image = tester
        .getTopLeft(
          find.byKey(const ValueKey('japanese-asmr-description-image-1')),
        )
        .dy;
    final second = tester.getTopLeft(find.text('第二段')).dy;
    expect(first, lessThan(image));
    expect(image, lessThan(second));
  });

  testWidgets('renders unique categories and the separate age rating', (
    tester,
  ) async {
    const entry = JapaneseAsmrEntry(
      postId: '123',
      title: '带分类和分级的作品',
      categories: [
        JapaneseAsmrTag(slug: 'rating/r-15', label: 'NSFW (R-15)'),
        JapaneseAsmrTag(slug: 'rating/r-15', label: '重复分级'),
        JapaneseAsmrTag(slug: 'hidden', label: '(/ω＼)'),
      ],
      sourceMetadata: {'ageRating': 'R-15'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: entry,
          loadDetail: () async => entry,
          displayTags: (_) => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('分类'), findsOneWidget);
    expect(find.text('NSFW (R-15)'), findsOneWidget);
    expect(find.text('重复分级'), findsNothing);
    expect(find.text('(/ω＼)'), findsOneWidget);
    expect(find.text('R-15'), findsOneWidget);
  });

  testWidgets('only safe audio urls expose play, chapters, and download', (
    tester,
  ) async {
    const unsafe = JapaneseAsmrEntry(
      postId: '123',
      title: '无安全音源',
      audioUrl: 'https://example.com/audio/full.m3u8',
      chapters: [JapaneseAsmrChapter(title: '不应显示', start: Duration.zero)],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: unsafe,
          loadDetail: () async => unsafe,
          displayTags: (_) => const [],
          onPlay: (_, {initialPosition}) async {},
          onDownload: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('播放'), findsNothing);
    expect(find.text('章节'), findsNothing);
    expect(find.byTooltip('缓存音频'), findsNothing);
  });

  testWidgets('cached audio remains playable and cacheable while refreshing', (
    tester,
  ) async {
    final network = Completer<JapaneseAsmrEntry>();
    final played = <JapaneseAsmrEntry>[];
    final cached = <JapaneseAsmrEntry>[];
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () async => _playable,
          loadDetail: () => network.future,
          displayTags: (_) => const [],
          onPlay: (entry, {initialPosition}) async => played.add(entry),
          onDownload: (entry) async => cached.add(entry),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('缓存详情'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pump();
    await tester.tap(find.text('缓存音频'));
    await tester.pump();

    expect(played, [same(_playable)]);
    expect(cached, [same(_playable)]);
    network.complete(_playable);
    await tester.pumpAndSettle();
  });

  testWidgets('detail refresh does not re-enable pending audio playback', (
    tester,
  ) async {
    final network = Completer<JapaneseAsmrEntry>();
    final playback = Completer<void>();
    final starts = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () async => _playable,
          loadDetail: () => network.future,
          displayTags: (_) => const [],
          onPlay: (entry, {initialPosition}) async {
            starts.add(entry.postId);
            await playback.future;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(find.text('准备中'), findsOneWidget);

    network.complete(_playable);
    await tester.pump();
    await tester.pump();
    expect(find.text('准备中'), findsOneWidget);
    await tester.tap(find.text('准备中'), warnIfMissed: false);
    await tester.pump();
    expect(starts, ['123']);

    playback.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('direct audio uses the download action label', (tester) async {
    const directAudio = JapaneseAsmrEntry(
      postId: '123',
      title: '直接音频',
      audioUrl: 'https://v.weeab0o.xyz/audio/full.mp3',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: directAudio,
          loadDetail: () async => directAudio,
          displayTags: (_) => const [],
          onDownload: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('下载音频'), findsOneWidget);
    expect(find.text('缓存音频'), findsNothing);
  });

  testWidgets('renders the Japanese CV names resolved by the catalog', (
    tester,
  ) async {
    const detail = JapaneseAsmrEntry(
      postId: '123',
      title: 'CV display',
      voiceActors: ['Sakura Tange', 'Korisu', 'Voice Three'],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: detail,
          loadDetail: () async => detail,
          displayTags: (_) => const [],
          displayVoiceActors: (_) => const ['丹下桜', 'こりす', '声優三'],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('丹下桜、こりす、声優三'), findsOneWidget);
    expect(find.text('Sakura Tange、Korisu、Voice Three'), findsNothing);
  });

  testWidgets('disables duplicate playback while its callback is pending', (
    tester,
  ) async {
    final startPlayback = Completer<void>();
    final starts = <Duration?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _playable,
          loadDetail: () async => _playable,
          displayTags: (_) => const [],
          onPlay: (_, {initialPosition}) async {
            starts.add(initialPosition);
            await startPlayback.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('第五分二十五秒'));
    await tester.pump();
    expect(find.text('准备中'), findsOneWidget);
    await tester.tap(find.text('准备中'), warnIfMissed: false);
    await tester.pump();
    expect(starts, [const Duration(seconds: 325)]);

    startPlayback.complete();
    await tester.pumpAndSettle();
    expect(find.text('准备中'), findsNothing);
  });

  testWidgets('reports playback callback failures', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _playable,
          loadDetail: () async => _playable,
          displayTags: (_) => const [],
          onPlay: (_, {initialPosition}) async {
            throw StateError('player unavailable');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();

    expect(find.text('播放失败，请重试'), findsOneWidget);
  });

  testWidgets('reports HLS cache callback failures', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _playable,
          loadDetail: () async => _playable,
          displayTags: (_) => const [],
          onDownload: (_) async {
            throw StateError('cache unavailable');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('缓存音频'));
    await tester.pumpAndSettle();

    expect(find.text('缓存音频失败，请重试'), findsOneWidget);
  });

  testWidgets('a previous work playback cannot reset the next work state', (
    tester,
  ) async {
    final oldPlayback = Completer<void>();
    final requests = <(String, Duration?)>[];
    Future<void> onPlay(
      JapaneseAsmrEntry entry, {
      Duration? initialPosition,
    }) async {
      requests.add((entry.postId, initialPosition));
      if (entry.postId == '123') await oldPlayback.future;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _playable,
          loadDetail: () async => _playable,
          displayTags: (_) => const [],
          onPlay: onPlay,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(find.text('准备中'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _nextPlayable,
          loadDetail: () async => _nextPlayable,
          displayTags: (_) => const [],
          onPlay: onPlay,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('下一部作品章节'));
    await tester.pumpAndSettle();
    oldPlayback.complete();
    await tester.pumpAndSettle();

    expect(requests, [('123', null), ('456', Duration.zero)]);
    expect(find.text('准备中'), findsNothing);
    expect(find.text('播放失败，请重试'), findsNothing);
  });

  testWidgets('keeps archive and then cached metadata visible during refresh', (
    tester,
  ) async {
    final cache = Completer<JapaneseAsmrEntry?>();
    final network = Completer<JapaneseAsmrEntry>();
    var networkCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () => cache.future,
          loadDetail: () {
            networkCalls++;
            return network.future;
          },
          displayTags: (entry) => switch (entry.title) {
            '缓存标题' => ['缓存解析标签'],
            '网络标题' => ['网络解析标签'],
            _ => ['归档标签'],
          },
        ),
      ),
    );

    expect(find.text('归档标签'), findsOneWidget);
    expect(find.text('缓存详情'), findsNothing);
    expect(networkCalls, 0);

    cache.complete(_cached);
    await tester.pump();
    expect(find.text('缓存详情'), findsOneWidget);
    expect(find.text('缓存简介'), findsOneWidget);
    expect(find.text('缓存解析标签'), findsOneWidget);
    expect(networkCalls, 1);

    network.complete(_fresh);
    await tester.pumpAndSettle();
    expect(find.text('缓存详情'), findsNothing);
    expect(find.text('网络解析标签'), findsOneWidget);
    expect(find.text('ネットのあらすじ'), findsOneWidget);
  });

  testWidgets('a challenge retains cached metadata and offers retry', (
    tester,
  ) async {
    final launched = <Uri>[];
    var networkCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () async => _cached,
          loadDetail: () async {
            if (networkCalls++ == 0) {
              throw const JapaneseAsmrChallengeException();
            }
            return _fresh;
          },
          displayTags: (_) => const [],
          openInBrowser: (uri) async => launched.add(uri),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('缓存简介'), findsOneWidget);
    expect(find.text('缓存详情'), findsOneWidget);
    expect(find.textContaining('自动验证未完成'), findsOneWidget);
    expect(launched, isEmpty);
    expect(find.byTooltip('浏览器打开作品原页'), findsOneWidget);

    expect(find.widgetWithText(TextButton, '浏览器打开作品原页'), findsNothing);
    expect(networkCalls, 1);

    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    expect(networkCalls, 2);
    expect(find.text('ネットのあらすじ'), findsOneWidget);
    expect(find.textContaining('自动验证未完成'), findsNothing);
  });

  testWidgets('an ordinary error does not claim the archive is cached', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () async => throw StateError('unreadable cache'),
          loadDetail: () async => throw StateError('unavailable'),
          displayTags: (_) => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('归档标题'), findsOneWidget);
    expect(find.text('缓存详情'), findsNothing);
    expect(find.text('详情加载失败'), findsOneWidget);
    expect(find.text('标签'), findsNothing);
  });

  testWidgets('browser failure is reported without a second launch', (
    tester,
  ) async {
    const channel = MethodChannel(
      'com.asmrclient.asmr_client/japanese_asmr_browser',
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    var launchAttempts = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      launchAttempts++;
      throw PlatformException(code: 'browser_unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _fresh,
          displayTags: (_) => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('浏览器打开作品原页'));
    await tester.pumpAndSettle();
    expect(find.text('无法启动系统浏览器'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    expect(launchAttempts, 1);
  });

  testWidgets('an unrelated post with the same RJ never links locally', (
    tester,
  ) async {
    final unrelated = _workFor('999');
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _fresh,
          displayTags: (_) => const [],
          resolveLocalWork: (_) async => unrelated,
          onOpenLocalWork: (_) async => fail('Unexpected navigation'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('RJ000123'), findsOneWidget);
    expect(find.text('打开本地作品'), findsNothing);
  });

  testWidgets('missing or malformed RJ never triggers a local lookup', (
    tester,
  ) async {
    const invalid = JapaneseAsmrEntry(
      postId: '123',
      title: '来源作品',
      rj: 'not-an-rj',
    );
    var lookups = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => invalid,
          displayTags: (_) => const [],
          resolveLocalWork: (_) async {
            lookups++;
            return _workFor('123');
          },
          onOpenLocalWork: (_) async => fail('Unexpected navigation'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(lookups, 0);
    expect(find.text('打开本地作品'), findsNothing);
  });

  testWidgets('opens the precise linked local work on user request', (
    tester,
  ) async {
    final work = _workFor('123');
    final opened = <Work>[];
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadDetail: () async => _fresh,
          displayTags: (_) => const [],
          resolveLocalWork: (entry) async =>
              entry.rj == 'RJ000123' ? work : null,
          onOpenLocalWork: (work) async => opened.add(work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.tap(find.text('打开本地作品'));
    await tester.pumpAndSettle();
    expect(opened.single, same(work));
  });

  testWidgets('a late cached RJ lookup cannot restore an older association', (
    tester,
  ) async {
    final network = Completer<JapaneseAsmrEntry>();
    final staleWork = Completer<Work?>();
    await tester.pumpWidget(
      MaterialApp(
        home: JapaneseAsmrDetailScreen(
          entry: _archive,
          loadCachedDetail: () async => const JapaneseAsmrEntry(
            postId: '123',
            title: '旧作品',
            rj: 'RJ000123',
          ),
          loadDetail: () => network.future,
          displayTags: (_) => const [],
          resolveLocalWork: (entry) =>
              entry.title == '旧作品' ? staleWork.future : Future.value(),
          onOpenLocalWork: (_) async => fail('A stale work is not linked'),
        ),
      ),
    );
    await tester.pump();

    network.complete(_fresh);
    await tester.pumpAndSettle();
    expect(find.text('打开本地作品'), findsNothing);
    staleWork.complete(_workFor('123'));
    await tester.pumpAndSettle();
    expect(find.text('打开本地作品'), findsNothing);
  });

  testWidgets('translates only after a tap and lets the user show original', (
    tester,
  ) async {
    final provider = _TranslationProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: TranslationService(
            settingsReader: () => const AppSettings(),
            credentials: TranslationCredentialStore(),
            providerFactory: (_) async => provider,
          ),
          child: JapaneseAsmrDetailScreen(
            entry: _archive,
            loadDetail: () async => _fresh,
            displayTags: (_) => const [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(provider.requests, isEmpty);

    await tester.tap(find.byTooltip('翻译简介'));
    await tester.pumpAndSettle();
    expect(provider.requests.single, ('ネットのあらすじ', 'ja'));
    expect(find.text('作品简介译文'), findsOneWidget);

    await tester.tap(find.byTooltip('显示原文'));
    await tester.pumpAndSettle();
    expect(find.text('ネットのあらすじ'), findsOneWidget);
    expect(provider.requests, hasLength(1));
  });

  testWidgets('a late translation cannot replace a refreshed description', (
    tester,
  ) async {
    final network = Completer<JapaneseAsmrEntry>();
    final staleTranslation = Completer<String>();
    final provider = _TranslationProvider(result: staleTranslation.future);
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationServiceScope(
          service: TranslationService(
            settingsReader: () => const AppSettings(),
            credentials: TranslationCredentialStore(),
            providerFactory: (_) async => provider,
          ),
          child: JapaneseAsmrDetailScreen(
            entry: _archive,
            loadCachedDetail: () async => _cached,
            loadDetail: () => network.future,
            displayTags: (_) => const [],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('翻译简介'));
    await tester.pump();
    expect(provider.requests.single, ('缓存简介', 'ja'));

    network.complete(_fresh);
    await tester.pump();
    staleTranslation.complete('旧译文');
    await tester.pumpAndSettle();
    expect(find.text('ネットのあらすじ'), findsOneWidget);
    expect(find.text('旧译文'), findsNothing);
  });
}

Work _workFor(String postId) => Work(
  rj: 'RJ000123',
  title: '本地作品',
  isFavorite: false,
  sourceWorks: [
    SourceWork(
      sourceKey: 'japanese-asmr',
      sourceId: postId,
      rj: 'RJ000123',
      title: '来源作品',
    ),
  ],
);

class _TranslationProvider implements TranslationProvider {
  _TranslationProvider({this.result});

  final Future<String>? result;
  final requests = <(String, String?)>[];

  @override
  Future<String> translate(
    String text, {
    required String targetLanguage,
    String? sourceLanguage,
  }) async {
    requests.add((text, sourceLanguage));
    return result ?? '作品简介译文';
  }
}
