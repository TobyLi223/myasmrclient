const japaneseAsmrSourceKey = 'japanese-asmr';
final japaneseAsmrHomeUri = Uri.https('japaneseasmr.com', '/');
const japaneseAsmrMaxChapterStart = Duration(days: 7);
final _audioOrigin = RegExp(
  r'^https://v\.weeab0o\.xyz(?::443)?/',
  caseSensitive: false,
);

String? japaneseAsmrSafeAudioUrl(String? raw) {
  final value = raw?.trim();
  // Uri canonicalization would hide some spellings like an empty userinfo.
  if (value == null || !_audioOrigin.hasMatch(value)) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'v.weeab0o.xyz' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final path = uri.path.toLowerCase();
  if (!path.endsWith('.m3u8') &&
      !path.endsWith('.mp3') &&
      !path.endsWith('.m4a')) {
    return null;
  }
  return uri.toString();
}

class JapaneseAsmrEntry {
  const JapaneseAsmrEntry({
    required this.postId,
    required this.title,
    this.rj,
    this.rjCandidates = const [],
    this.coverUrl,
    this.description,
    this.descriptionParts = const [],
    this.descriptionImages = const [],
    this.circle,
    this.voiceActors = const [],
    this.archiveTagTokens = const [],
    this.tags = const [],
    this.categories = const [],
    this.sitePublishedAt,
    this.releaseDate,
    this.sourceMetadata = const {},
    this.duration,
    this.audioUrl,
    this.hasUnresolvedAudioSource = false,
    this.chapters = const [],
    this.randomPost,
    this.featuredPosts = const [],
    this.moreLikeThis = const [],
    this.comments = const [],
    this.commentCount,
  });

  final String postId;
  final String title;
  final String? rj;
  final List<String> rjCandidates;
  final String? coverUrl;
  final String? description;
  final List<JapaneseAsmrDescriptionPart> descriptionParts;
  final List<String> descriptionImages;
  final String? circle;
  final List<String> voiceActors;
  final List<String> archiveTagTokens;
  final List<JapaneseAsmrTag> tags;
  final List<JapaneseAsmrTag> categories;
  final String? sitePublishedAt;
  final String? releaseDate;
  final Map<String, String> sourceMetadata;
  final Duration? duration;
  final String? audioUrl;
  final bool hasUnresolvedAudioSource;
  final List<JapaneseAsmrChapter> chapters;
  final JapaneseAsmrRelatedPost? randomPost;
  final List<JapaneseAsmrRelatedPost> featuredPosts;
  final List<JapaneseAsmrRelatedPost> moreLikeThis;
  final List<JapaneseAsmrComment> comments;
  final int? commentCount;

  Uri get pageUri => japaneseAsmrHomeUri.replace(pathSegments: [postId, '']);

  JapaneseAsmrEntry copyWith({Duration? duration}) => JapaneseAsmrEntry(
    postId: postId,
    title: title,
    rj: rj,
    rjCandidates: rjCandidates,
    coverUrl: coverUrl,
    description: description,
    descriptionParts: descriptionParts,
    descriptionImages: descriptionImages,
    circle: circle,
    voiceActors: voiceActors,
    archiveTagTokens: archiveTagTokens,
    tags: tags,
    categories: categories,
    sitePublishedAt: sitePublishedAt,
    releaseDate: releaseDate,
    sourceMetadata: sourceMetadata,
    duration: duration ?? this.duration,
    audioUrl: audioUrl,
    hasUnresolvedAudioSource: hasUnresolvedAudioSource,
    chapters: chapters,
    randomPost: randomPost,
    featuredPosts: featuredPosts,
    moreLikeThis: moreLikeThis,
    comments: comments,
    commentCount: commentCount,
  );

  factory JapaneseAsmrEntry.fromJson(Map<String, dynamic> json) {
    final rawAudioUrl = json['audioUrl'];
    final audioUrl = rawAudioUrl is String
        ? japaneseAsmrSafeAudioUrl(rawAudioUrl)
        : null;
    return JapaneseAsmrEntry(
      postId: json['postId'] as String,
      title: json['title'] as String,
      rj: json['rj'] as String?,
      rjCandidates: _strings(json['rjCandidates']),
      coverUrl: json['coverUrl'] as String?,
      description: json['description'] as String?,
      descriptionParts: _descriptionParts(json['descriptionParts']),
      descriptionImages: _strings(json['descriptionImages']),
      circle: json['circle'] as String?,
      voiceActors: _strings(json['voiceActors']),
      archiveTagTokens: _strings(json['archiveTagTokens']),
      tags: _tags(json['tags']),
      categories: _tags(json['categories']),
      sitePublishedAt: json['sitePublishedAt'] as String?,
      releaseDate: json['releaseDate'] as String?,
      sourceMetadata: Map<String, String>.unmodifiable(
        (json['sourceMetadata'] as Map<String, dynamic>?) ?? const {},
      ),
      duration: _duration(json['durationMilliseconds']),
      audioUrl: audioUrl,
      hasUnresolvedAudioSource: json['hasUnresolvedAudioSource'] == true,
      chapters: audioUrl == null ? const [] : _chapters(json['chapters']),
      randomPost: json['randomPost'] is Map<String, dynamic>
          ? JapaneseAsmrRelatedPost.fromJson(
              json['randomPost'] as Map<String, dynamic>,
            )
          : null,
      featuredPosts: _relatedPosts(json['featuredPosts']),
      moreLikeThis: _relatedPosts(json['moreLikeThis']),
      comments: _comments(json['comments']),
      commentCount: json['commentCount'] is int
          ? json['commentCount'] as int
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    final safeAudioUrl = japaneseAsmrSafeAudioUrl(audioUrl);
    return {
      'postId': postId,
      'title': title,
      if (rj != null) 'rj': rj,
      if (rjCandidates.isNotEmpty) 'rjCandidates': rjCandidates,
      if (coverUrl != null) 'coverUrl': coverUrl,
      if (description != null) 'description': description,
      if (descriptionParts.isNotEmpty)
        'descriptionParts': [
          for (final part in descriptionParts) part.toJson(),
        ],
      if (descriptionImages.isNotEmpty) 'descriptionImages': descriptionImages,
      if (circle != null) 'circle': circle,
      if (voiceActors.isNotEmpty) 'voiceActors': voiceActors,
      if (archiveTagTokens.isNotEmpty) 'archiveTagTokens': archiveTagTokens,
      if (tags.isNotEmpty) 'tags': tags.map((tag) => tag.toJson()).toList(),
      if (categories.isNotEmpty)
        'categories': categories.map((tag) => tag.toJson()).toList(),
      if (sitePublishedAt != null) 'sitePublishedAt': sitePublishedAt,
      if (releaseDate != null) 'releaseDate': releaseDate,
      if (sourceMetadata.isNotEmpty) 'sourceMetadata': sourceMetadata,
      if (duration != null && duration! > Duration.zero)
        'durationMilliseconds': duration!.inMilliseconds,
      'audioUrl': ?safeAudioUrl,
      if (hasUnresolvedAudioSource) 'hasUnresolvedAudioSource': true,
      'chapters': ?(safeAudioUrl == null || chapters.isEmpty
          ? null
          : chapters.map((chapter) => chapter.toJson()).toList()),
      if (randomPost != null) 'randomPost': randomPost!.toJson(),
      if (featuredPosts.isNotEmpty)
        'featuredPosts': featuredPosts.map((post) => post.toJson()).toList(),
      if (moreLikeThis.isNotEmpty)
        'moreLikeThis': moreLikeThis.map((post) => post.toJson()).toList(),
      if (comments.isNotEmpty)
        'comments': comments.map((comment) => comment.toJson()).toList(),
      if (commentCount != null) 'commentCount': commentCount,
    };
  }
}

class JapaneseAsmrDescriptionPart {
  const JapaneseAsmrDescriptionPart.text(this.text) : imageUrl = null;

  const JapaneseAsmrDescriptionPart.image(this.imageUrl) : text = null;

  final String? text;
  final String? imageUrl;

  bool get isText => text != null;

  Map<String, dynamic> toJson() => {
    if (text != null) 'text': text,
    if (imageUrl != null) 'imageUrl': imageUrl,
  };

  factory JapaneseAsmrDescriptionPart.fromJson(Map<String, dynamic> json) {
    final text = json['text'];
    if (text is String && text.trim().isNotEmpty) {
      return JapaneseAsmrDescriptionPart.text(text);
    }
    final imageUrl = json['imageUrl'];
    if (imageUrl is String && imageUrl.trim().isNotEmpty) {
      return JapaneseAsmrDescriptionPart.image(imageUrl);
    }
    throw const FormatException('Invalid Japanese ASMR description part');
  }
}

Duration? _duration(Object? value) =>
    value is int && value > 0 ? Duration(milliseconds: value) : null;

List<JapaneseAsmrDescriptionPart> _descriptionParts(Object? value) {
  if (value is! List) return const [];
  final parts = <JapaneseAsmrDescriptionPart>[];
  for (final raw in value) {
    if (raw is! Map) continue;
    try {
      parts.add(
        JapaneseAsmrDescriptionPart.fromJson(Map<String, dynamic>.from(raw)),
      );
    } on FormatException {
      continue;
    }
  }
  return List.unmodifiable(parts);
}

class JapaneseAsmrChapter {
  const JapaneseAsmrChapter({required this.title, required this.start});

  final String title;
  final Duration start;

  Map<String, dynamic> toJson() => {
    'title': title,
    'startMilliseconds': start.inMilliseconds,
  };
}

class JapaneseAsmrRelatedPost {
  const JapaneseAsmrRelatedPost({
    required this.postId,
    required this.coverUrl,
    this.title,
    this.updatedAt,
  });

  final String postId;
  final String coverUrl;
  final String? title;
  final String? updatedAt;

  factory JapaneseAsmrRelatedPost.fromJson(Map<String, dynamic> json) =>
      JapaneseAsmrRelatedPost(
        postId: json['postId'] as String,
        coverUrl: json['coverUrl'] as String,
        title: json['title'] as String?,
        updatedAt: json['updatedAt'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'postId': postId,
    'coverUrl': coverUrl,
    if (title != null) 'title': title,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };
}

class JapaneseAsmrComment {
  const JapaneseAsmrComment({
    required this.id,
    required this.author,
    required this.content,
    this.publishedAt,
    this.depth = 0,
  });

  final String id;
  final String author;
  final String content;
  final String? publishedAt;
  final int depth;

  factory JapaneseAsmrComment.fromJson(Map<String, dynamic> json) =>
      JapaneseAsmrComment(
        id: json['id'] as String,
        author: json['author'] as String,
        content: json['content'] as String,
        publishedAt: json['publishedAt'] as String?,
        depth: json['depth'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'author': author,
    'content': content,
    if (publishedAt != null) 'publishedAt': publishedAt,
    if (depth > 0) 'depth': depth,
  };
}

List<JapaneseAsmrChapter> _chapters(Object? json) {
  if (json is! List) return const [];
  final result = <JapaneseAsmrChapter>[];
  var lastStart = -1;
  for (final item in json) {
    if (item is! Map<String, dynamic>) continue;
    final rawTitle = item['title'];
    final rawStart = item['startMilliseconds'];
    if (rawTitle is! String ||
        rawStart is! int ||
        rawStart < 0 ||
        rawStart > japaneseAsmrMaxChapterStart.inMilliseconds) {
      continue;
    }
    final title = rawTitle.trim();
    if (title.isEmpty || rawStart <= lastStart) continue;
    result.add(
      JapaneseAsmrChapter(
        title: title,
        start: Duration(milliseconds: rawStart),
      ),
    );
    lastStart = rawStart;
  }
  return List.unmodifiable(result);
}

class JapaneseAsmrTag {
  const JapaneseAsmrTag({required this.slug, required this.label});

  final String slug;
  final String label;

  factory JapaneseAsmrTag.fromJson(Map<String, dynamic> json) =>
      JapaneseAsmrTag(
        slug: json['slug'] as String,
        label: json['label'] as String,
      );

  Map<String, dynamic> toJson() => {'slug': slug, 'label': label};
}

class JapaneseAsmrPage {
  const JapaneseAsmrPage({required this.items, this.nextPage});

  final List<JapaneseAsmrEntry> items;
  final Uri? nextPage;

  factory JapaneseAsmrPage.fromJson(Map<String, dynamic> json) =>
      JapaneseAsmrPage(
        items: List.unmodifiable(
          (json['items'] as List<dynamic>).map(
            (item) => JapaneseAsmrEntry.fromJson(item as Map<String, dynamic>),
          ),
        ),
        nextPage: switch (json['nextPage'] as String?) {
          final value? => Uri.parse(value),
          null => null,
        },
      );

  Map<String, dynamic> toJson() => {
    'items': items.map((item) => item.toJson()).toList(),
    if (nextPage != null) 'nextPage': nextPage.toString(),
  };
}

List<String> _strings(Object? json) =>
    json == null ? const [] : List<String>.unmodifiable(json as List<dynamic>);

List<JapaneseAsmrTag> _tags(Object? json) => json == null
    ? const []
    : List.unmodifiable(
        (json as List<dynamic>).map(
          (tag) => JapaneseAsmrTag.fromJson(tag as Map<String, dynamic>),
        ),
      );

List<JapaneseAsmrRelatedPost> _relatedPosts(Object? json) => json == null
    ? const []
    : List.unmodifiable(
        (json as List<dynamic>).map(
          (post) =>
              JapaneseAsmrRelatedPost.fromJson(post as Map<String, dynamic>),
        ),
      );

List<JapaneseAsmrComment> _comments(Object? json) => json == null
    ? const []
    : List.unmodifiable(
        (json as List<dynamic>).map(
          (comment) =>
              JapaneseAsmrComment.fromJson(comment as Map<String, dynamic>),
        ),
      );
