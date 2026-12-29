import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../domain/japanese_asmr_entry.dart';
import '../../domain/rj_number.dart';
import 'japanese_asmr_url_policy.dart';

class JapaneseAsmrParser {
  const JapaneseAsmrParser();

  JapaneseAsmrPage parseArchive(String body, {required Uri pageUri}) {
    final document = html.parse(body);
    final items = <JapaneseAsmrEntry>[];
    final seen = <String>{};
    for (final card in document.querySelectorAll('li.site-archive-post')) {
      if (_isExcludedRegion(card)) continue;
      final titleAnchor =
          card.querySelector('.entry-title a[href]') ??
          card.querySelector('h2 a[href], h3 a[href]');
      final postId = japaneseAsmrPostId(
        _resolve(pageUri, titleAnchor?.attributes['href']),
      );
      final title = _text(titleAnchor);
      if (postId == null || title == null || !seen.add(postId)) continue;
      final coverUrl = _image(
        card.querySelector('.entry-preview img, img.wp-post-image'),
        pageUri,
      );
      items.add(
        JapaneseAsmrEntry(
          postId: postId,
          title: title,
          rj: _rj([title, ..._coverRjCandidates(coverUrl)]),
          coverUrl: coverUrl,
          circle: _titleCircle(title),
          voiceActors: _voiceActors(card),
          archiveTagTokens: List.unmodifiable(
            card.classes
                .where((value) => value.startsWith('tag-') && value.length > 4)
                .map((value) => value.substring(4)),
          ),
          categories: _categories(card, pageUri),
          sitePublishedAt: _value(
            card.querySelector('time[datetime]')?.attributes['datetime'],
          ),
        ),
      );
    }
    if (items.isEmpty &&
        document.querySelector(
              'main .no-results, .site-main .no-results, .no-results.not-found',
            ) ==
            null) {
      throw const FormatException(
        'Archive does not contain recognizable works',
      );
    }
    Uri? nextPage;
    if (items.isNotEmpty) {
      for (final nav in document.querySelectorAll('.navigation.pagination')) {
        if (_isExcludedRegion(nav)) continue;
        final next =
            nav.querySelector('a.next.page-numbers[href]') ??
            nav.querySelector('a[rel~="next"][href]');
        nextPage = japaneseAsmrNextArchivePage(
          pageUri,
          _resolve(pageUri, next?.attributes['href']),
        );
        if (nextPage != null) break;
      }
    }
    return JapaneseAsmrPage(
      items: List.unmodifiable(items),
      nextPage: nextPage,
    );
  }

  JapaneseAsmrEntry parseDetail(String body, {required String postId}) {
    final pageUri = japaneseAsmrHomeUri.replace(pathSegments: [postId, '']);
    if (japaneseAsmrPostId(pageUri) != postId) {
      throw const FormatException('Invalid work identity');
    }
    final document = html.parse(body);
    final canonical =
        document.querySelector('link[rel~="canonical"]')?.attributes['href'] ??
        _meta(document, 'og:url');
    final article = document.querySelector('article[id="post-$postId"]');
    if (canonical != null
        ? japaneseAsmrPostId(_resolve(pageUri, canonical)) != postId
        : article == null &&
              !(document.body?.classes.contains('postid-$postId') ?? false)) {
      throw const FormatException('Work page identity does not match');
    }
    final root =
        article ??
        document.querySelector('.site-column-content') ??
        document.querySelector('main') ??
        document.body;
    final content = root?.querySelector(
      '.entry-content, .post-content, .entry-content-single',
    );
    final title = _text(
      root?.querySelector('h1.page-title, h1.entry-title, h1'),
    );
    if (root == null || content == null || title == null) {
      throw const FormatException(
        'Work page does not contain recognizable metadata',
      );
    }
    final metadata = _detailMetadata(content);
    final voiceActors = _voiceActors(root);
    final descriptionParts = _descriptionParts(content, pageUri);
    final description = _descriptionText(descriptionParts);
    final cover = _resolve(pageUri, _meta(document, 'og:image'));
    final coverUrl =
        _imageUrl(cover) ??
        _image(
          root.querySelector(
            '.entry-preview img, img.wp-post-image, img[data-src*="_img_main"], img[src*="_img_main"]',
          ),
          pageUri,
        );
    final tags = _detailTags(root, pageUri);
    final audioUrl = _detailAudioUrl(content);
    final hasUnresolvedAudioSource =
        audioUrl == null && _hasUnresolvedAudioSource(content);
    final rjCandidates = {
      ..._rjCandidates([title, ...metadata.rjValues]),
      ..._coverRjCandidates(coverUrl),
    }.toList(growable: false);
    final randomPost = _randomPost(document, pageUri);
    final featuredPosts = _featuredPosts(document, pageUri);
    final moreLikeThis = _moreLikeThis(document, pageUri);
    final comments = _comments(document);
    return JapaneseAsmrEntry(
      postId: postId,
      title: title,
      rj: rjCandidates.length == 1 ? rjCandidates.single : null,
      rjCandidates: rjCandidates,
      coverUrl: coverUrl,
      description: description,
      descriptionParts: descriptionParts,
      descriptionImages: [for (final part in descriptionParts) ?part.imageUrl],
      circle:
          metadata.fields['jpCircle'] ??
          metadata.fields['engCircle'] ??
          _titleCircle(title),
      voiceActors: voiceActors.isEmpty
          ? _splitNames(metadata.fields['cv'])
          : voiceActors,
      categories: _categories(root, pageUri),
      tags: tags,
      sitePublishedAt:
          _value(
            root
                .querySelector(
                  '.entry-tagline time[datetime], time.entry-date[datetime]',
                )
                ?.attributes['datetime'],
          ) ??
          _meta(document, 'article:published_time'),
      releaseDate: metadata.fields['releaseDate'],
      audioUrl: audioUrl,
      hasUnresolvedAudioSource: hasUnresolvedAudioSource,
      chapters: audioUrl == null ? const [] : _detailChapters(content),
      randomPost: randomPost,
      featuredPosts: featuredPosts,
      moreLikeThis: moreLikeThis,
      comments: comments.items,
      commentCount: comments.count,
      sourceMetadata: Map.unmodifiable({
        for (final name in [
          'dbTags',
          'dlsiteEnTags',
          'dlsiteJpTags',
          'ageRating',
          'jpCircle',
          'engCircle',
        ])
          name: ?metadata.fields[name],
      }),
    );
  }

  JapaneseAsmrRelatedPost? _randomPost(Document document, Uri pageUri) {
    for (final label in document.querySelectorAll('p')) {
      if (_value(label.text)?.toLowerCase() != 'random post') continue;
      final anchor = label.nextElementSibling?.localName == 'a'
          ? label.nextElementSibling
          : label.parent?.querySelector('a[href]');
      final post = _relatedPost(anchor, pageUri);
      if (post != null) return post;
    }
    return null;
  }

  List<JapaneseAsmrRelatedPost> _featuredPosts(Document document, Uri pageUri) {
    final widget = _widgetByTitle(document, 'featured posts');
    final content = widget?.querySelector('.textwidget') ?? widget;
    return _relatedPostLinks(
      content?.querySelectorAll('a[href]') ?? const <Element>[],
      pageUri,
      limit: 16,
      imageOnly: true,
    );
  }

  List<JapaneseAsmrRelatedPost> _moreLikeThis(Document document, Uri pageUri) {
    final region =
        document.querySelector('.yarpp-related') ??
        document.querySelector('[id^="yarpp_widget"]') ??
        _widgetByTitle(document, 'more like this');
    if (region == null) return const [];
    final links = region.querySelectorAll('li a[href]');
    return _relatedPostLinks(
      links,
      pageUri,
      limit: 32,
      imageOnly: false,
      related: true,
    );
  }

  Element? _widgetByTitle(Document document, String title) {
    for (final heading in document.querySelectorAll('.widget-title')) {
      if (_value(heading.text)?.toLowerCase() != title) continue;
      for (
        Element? ancestor = heading.parent;
        ancestor != null;
        ancestor = ancestor.parent
      ) {
        if (ancestor.classes.any((value) => value.startsWith('widget'))) {
          return ancestor;
        }
      }
      return heading.parent;
    }
    return null;
  }

  List<JapaneseAsmrRelatedPost> _relatedPostLinks(
    Iterable<Element> links,
    Uri pageUri, {
    required int limit,
    required bool imageOnly,
    bool related = false,
  }) {
    final posts = <JapaneseAsmrRelatedPost>[];
    final seen = <String>{};
    for (final anchor in links) {
      if (posts.length >= limit) break;
      final post = _relatedPost(anchor, pageUri, related: related);
      if (post == null || !seen.add(post.postId)) continue;
      if (imageOnly && anchor.querySelector('img') == null) continue;
      posts.add(post);
    }
    return List.unmodifiable(posts);
  }

  JapaneseAsmrRelatedPost? _relatedPost(
    Element? anchor,
    Uri pageUri, {
    bool related = false,
  }) {
    final uri = _resolve(pageUri, anchor?.attributes['href']);
    final postId = japaneseAsmrPostId(uri);
    final coverUrl = _image(anchor?.querySelector('img'), pageUri);
    if (postId == null || coverUrl == null) return null;
    final title = related
        ? _value(
            anchor?.querySelector('.crp_title')?.text ??
                anchor?.attributes['title'],
          )
        : null;
    final updatedAt = related
        ? _value(anchor?.parent?.querySelector('.crp_date')?.text)
        : null;
    return JapaneseAsmrRelatedPost(
      postId: postId,
      coverUrl: coverUrl,
      title: title,
      updatedAt: updatedAt,
    );
  }

  ({List<JapaneseAsmrComment> items, int? count}) _comments(Document document) {
    final region =
        document.querySelector('#ilovewp-comments') ??
        document.querySelector('#comments');
    if (region == null) return (items: const [], count: null);
    final countText = _text(region.querySelector('.comments-title'));
    final count = countText == null
        ? null
        : int.tryParse(RegExp(r'[0-9]+').firstMatch(countText)?.group(0) ?? '');
    final items = <JapaneseAsmrComment>[];
    for (final comment in region.querySelectorAll('.comment-list li.comment')) {
      if (items.length >= 100) break;
      final content = comment.querySelector('.comment-content');
      final body = content == null ? null : _commentBody(content);
      if (body == null || body.isEmpty) continue;
      final id = _value(comment.attributes['id']) ?? 'comment-${items.length}';
      final depth = _commentDepth.firstMatch(comment.className);
      items.add(
        JapaneseAsmrComment(
          id: id,
          author:
              _text(comment.querySelector('.comment-author .fn, cite.fn')) ??
              'Anonymous',
          content: body,
          publishedAt: _value(
            comment
                .querySelector('.comment-metadata time')
                ?.attributes['datetime'],
          ),
          depth: int.tryParse(depth?.group(1) ?? '') ?? 0,
        ),
      );
    }
    return (items: List.unmodifiable(items), count: count ?? items.length);
  }

  String? _commentBody(Element content) {
    final output = StringBuffer();
    void visit(Node node) {
      if (node is Text) {
        output.write(node.data);
        return;
      }
      if (node is! Element) return;
      if (node.localName == 'br') {
        output.write('\n');
        return;
      }
      final block = _blockElements.contains(node.localName);
      if (block && output.isNotEmpty && !output.toString().endsWith('\n')) {
        output.write('\n');
      }
      for (final child in node.nodes) {
        visit(child);
      }
      if (block && !output.toString().endsWith('\n')) output.write('\n');
    }

    visit(content);
    final lines = output
        .toString()
        .split(RegExp(r'[\r\n]+'))
        .map(_value)
        .whereType<String>()
        .toList(growable: false);
    return lines.isEmpty ? null : lines.join('\n');
  }

  List<JapaneseAsmrTag> parseTagDirectory(String body) {
    final document = html.parse(body);
    final tags = _taxonomyLinks(
      document.querySelectorAll('.entry-content .tag-groups-tag a[href]'),
      japaneseAsmrHomeUri,
      'tag',
    );
    if (tags.isEmpty) {
      throw const FormatException(
        'Tag directory does not contain recognizable tags',
      );
    }
    return tags;
  }
}

final _space = RegExp(r'[\s\u00a0]+');
final _commentDepth = RegExp(r'(?:^|\s)depth-([0-9]+)(?:\s|$)');
final _voiceActorPrefix = RegExp(r'^CV\s*[:\uFF1A]\s*', caseSensitive: false);
final _tagsPrefix = RegExp(r'^Tags\s*[:\uFF1A]\s*', caseSensitive: false);
final _nameSeparator = RegExp(r'[,;\u3001\uFF0C\uFF1B]');
final _circleInTitle = RegExp(r'^\[[0-9]{6}\]\s*\[([^\[\]]+)\]');
final _rjCode = RegExp(
  r'(?<![A-Z0-9])RJ[0-9]+(?![A-Z0-9])',
  caseSensitive: false,
);
final _coverExtension = RegExp(
  r'\.(jpe?g|png|gif|webp|avif)$',
  caseSensitive: false,
);

String? _value(String? text) {
  final normalized = text?.replaceAll(_space, ' ').trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

String? _text(Element? node) => _value(node?.text);

String? _meta(Document document, String property) => _value(
  document.querySelector('meta[property="$property"]')?.attributes['content'],
);

String? _titleCircle(String title) =>
    _value(_circleInTitle.firstMatch(title)?.group(1));

String? _rj(Iterable<String> values) {
  final matches = _rjCandidates(values);
  return matches.length == 1 ? matches.single : null;
}

final _coverRjCode = RegExp(
  r'(?<![A-Z0-9])RJ[0-9]+(?=_img_main\.(?:jpe?g|png|gif|webp|avif)$)',
  caseSensitive: false,
);

List<String> _coverRjCandidates(String? coverUrl) {
  if (coverUrl == null) return const [];
  final uri = Uri.tryParse(coverUrl);
  if (uri == null || uri.pathSegments.isEmpty) return const [];
  final match = _coverRjCode.firstMatch(uri.pathSegments.last);
  return match == null ? const [] : [normalizeRj(match.group(0)!)];
}

List<String> _rjCandidates(Iterable<String> values) {
  final matches = {
    for (final value in values)
      for (final match in _rjCode.allMatches(value))
        normalizeRj(match.group(0)!),
  };
  return List.unmodifiable(matches);
}

Uri? _resolve(Uri base, String? raw) {
  final url = raw?.trim();
  if (url == null || url.isEmpty) return null;
  final target = Uri.tryParse(url);
  return target == null ? null : base.resolveUri(target);
}

String? _image(Element? image, Uri pageUri) {
  for (final attribute in ['data-src', 'data-lazy-src', 'src']) {
    final url = _imageUrl(_resolve(pageUri, image?.attributes[attribute]));
    if (url != null) return url;
  }
  return null;
}

String? _imageUrl(Uri? uri) =>
    uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        _coverExtension.hasMatch(uri.path)
    ? uri.toString()
    : null;

bool _isExcludedRegion(Element node, {Element? boundary}) {
  for (
    Element? current = node;
    current != null && current != boundary;
    current = current.parent
  ) {
    if (current.localName == 'aside' || current.localName == 'footer') {
      return true;
    }
    for (final token in [current.id, ...current.classes]) {
      if (token.toLowerCase() == 'sidebar' ||
          token.toLowerCase().startsWith('sidebar-') ||
          _regionMarkers.hasMatch(token)) {
        return true;
      }
    }
  }
  return false;
}

final _regionMarkers = RegExp(
  r'(^|[-_])(related|yarpp|featured|comments?|ads?|advertisement)($|[-_])',
  caseSensitive: false,
);

List<JapaneseAsmrTag> _categories(Element root, Uri pageUri) => _taxonomyLinks(
  root.querySelectorAll('.entry-tagline a[href]'),
  pageUri,
  'category',
);

List<JapaneseAsmrTag> _detailTags(Element content, Uri pageUri) {
  final links = <Element>{};
  for (final group in content.querySelectorAll(
    '.entry-tags, .tag-links, .tags-links, p',
  )) {
    if (group.localName != 'p' ||
        group.classes.any(
          const {'entry-tags', 'tag-links', 'tags-links'}.contains,
        ) ||
        _tagsPrefix.hasMatch(_text(group) ?? '')) {
      links.addAll(group.querySelectorAll('a[href]'));
    }
  }
  links.addAll(content.querySelectorAll('a[rel~="tag"][href]'));
  return _taxonomyLinks(
    links.where((link) => !_isExcludedRegion(link, boundary: content)),
    pageUri,
    'tag',
  );
}

List<JapaneseAsmrTag> _taxonomyLinks(
  Iterable<Element> anchors,
  Uri pageUri,
  String taxonomy,
) {
  final entries = <String, JapaneseAsmrTag>{};
  for (final anchor in anchors) {
    final uri = _resolve(pageUri, anchor.attributes['href']);
    final slug = japaneseAsmrTaxonomySlug(uri, taxonomy);
    final label = _text(anchor.querySelector('.tag-groups-label') ?? anchor);
    if (slug == null || label == null) continue;
    if (taxonomy == 'category' &&
        (slug.toLowerCase() == 'requested' ||
            label.toLowerCase() == 'requested')) {
      continue;
    }
    entries.putIfAbsent(slug, () => JapaneseAsmrTag(slug: slug, label: label));
  }
  return List.unmodifiable(entries.values);
}

List<String> _voiceActors(Element root) {
  final explicit = root.querySelector('#voice_actors');
  if (explicit != null && _text(explicit) != null) {
    return _voiceActorsFromNode(explicit);
  }
  for (final node in root.querySelectorAll('p, .entry-tagline')) {
    final value = _text(node);
    if (value != null &&
        _voiceActorPrefix.hasMatch(value) &&
        !_isExcludedRegion(node, boundary: root)) {
      return _voiceActorsFromNode(node);
    }
  }
  return const [];
}

List<String> _voiceActorsFromNode(Element node) {
  if (node.querySelector('br') != null) {
    node = node.clone(true);
    for (final lineBreak in node.querySelectorAll('br')) {
      lineBreak.replaceWith(Text(','));
    }
  }
  return _splitNames(_text(node)?.replaceFirst(_voiceActorPrefix, ''));
}

List<String> _splitNames(String? value) => value == null
    ? const []
    : List.unmodifiable(
        value.split(_nameSeparator).map(_value).whereType<String>().toSet(),
      );

final _shortcodeField = RegExp(
  r'''\b(rjcode|cv)\s*=\s*(?:'([^']*)'|"([^"]*)")''',
  caseSensitive: false,
);
final _commentField = RegExp(
  r'^[ \t]*(RJCODE|CV|JP CIRCLE|ENG CIRCLE|RELEASE DATE|AGE RATING|DB TAGS|DLSITE EN TAGS|DLSITE JP TAGS)[ \t]*=[ \t]*([^\r\n]*)$',
  caseSensitive: false,
  multiLine: true,
);
const _metadataNames = {
  'cv': 'cv',
  'jp circle': 'jpCircle',
  'eng circle': 'engCircle',
  'release date': 'releaseDate',
  'age rating': 'ageRating',
  'db tags': 'dbTags',
  'dlsite en tags': 'dlsiteEnTags',
  'dlsite jp tags': 'dlsiteJpTags',
};

({Map<String, String> fields, Set<String> rjValues}) _detailMetadata(
  Element content,
) {
  final fields = <String, String>{};
  final rjValues = <String>{};

  void record(String name, String? raw) {
    final value = _value(raw);
    if (value == null) return;
    final key = name.toLowerCase();
    if (key == 'rjcode') {
      rjValues.add(value);
    } else if (_metadataNames[key] case final canonical?) {
      fields.putIfAbsent(canonical, () => value);
    }
  }

  void visit(Node node) {
    if (node is Comment) {
      final data = node.data ?? '';
      for (final match in _commentField.allMatches(data)) {
        record(match.group(1)!, match.group(2));
      }
      for (final match in _shortcodeField.allMatches(data)) {
        record(match.group(1)!, match.group(2) ?? match.group(3));
      }
    } else if (node is Element &&
        !const {
          'script',
          'style',
          'template',
          'iframe',
        }.contains(node.localName) &&
        !_isExcludedRegion(node, boundary: content)) {
      for (final child in node.nodes) {
        visit(child);
      }
    }
  }

  visit(content);
  return (fields: fields, rjValues: rjValues);
}

const _blockElements = {
  'article',
  'blockquote',
  'div',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'li',
  'ol',
  'p',
  'section',
  'ul',
};
const _hiddenDescriptionElements = {
  'audio',
  'button',
  'form',
  'iframe',
  'input',
  'nav',
  'noscript',
  'script',
  'select',
  'style',
  'summary',
  'template',
  'video',
};
const _hiddenDescriptionClasses = {
  'entry-tags',
  'select-p',
  'c-productContent__trackListItem',
};

List<Element> _descriptionRoots(Element content) {
  final productSections = content.querySelectorAll('.c-productContent');
  final preferredSections = productSections.isNotEmpty
      ? productSections
      : content.querySelectorAll('#desc');
  if (preferredSections.isNotEmpty) {
    return List.unmodifiable(
      preferredSections.where(
        (candidate) => !preferredSections.any(
          (other) =>
              !identical(candidate, other) &&
              other.querySelectorAll('*').contains(candidate),
        ),
      ),
    );
  }
  final disclosures = content
      .querySelectorAll('details')
      .where(
        (element) =>
            _text(element.querySelector('summary')) ==
            '\u4f5c\u54c1\u5185\u5bb9',
      )
      .toList(growable: false);
  if (disclosures.isNotEmpty) return disclosures;
  final fallback = content.querySelector('[itemprop="description"]');
  return fallback == null ? const [] : [fallback];
}

List<JapaneseAsmrDescriptionPart> _descriptionParts(
  Element content,
  Uri pageUri,
) {
  final parts = <JapaneseAsmrDescriptionPart>[];
  final seenText = <String>{};
  final seenImages = <String>{};
  for (final root in _descriptionRoots(content)) {
    final buffer = StringBuffer();

    void flushText() {
      final lines = <String>[];
      for (final line
          in buffer.toString().split('\n').map(_value).whereType<String>()) {
        if (seenText.add(line)) lines.add(line);
      }
      buffer.clear();
      if (lines.isNotEmpty) {
        parts.add(JapaneseAsmrDescriptionPart.text(lines.join('\n')));
      }
    }

    void visit(Node node) {
      if (node is Text) {
        buffer.write(node.data.replaceAll(_space, ' '));
      } else if (node is Element) {
        if (_hiddenDescriptionElements.contains(node.localName) ||
            node.classes.any(_hiddenDescriptionClasses.contains) ||
            _isExcludedRegion(node, boundary: root)) {
          return;
        }
        if (node.localName == 'br') {
          buffer.writeln();
          return;
        }
        if (node.localName == 'picture') {
          final imageUrl = _descriptionPictureUrl(node, pageUri, root);
          if (imageUrl != null && seenImages.add(imageUrl)) {
            flushText();
            parts.add(JapaneseAsmrDescriptionPart.image(imageUrl));
          }
          return;
        }
        if (node.localName == 'img') {
          final imageUrl = _descriptionImageUrl(node, pageUri, boundary: root);
          if (imageUrl != null && seenImages.add(imageUrl)) {
            flushText();
            parts.add(JapaneseAsmrDescriptionPart.image(imageUrl));
          }
          return;
        }
        final block = _blockElements.contains(node.localName);
        if (block) buffer.writeln();
        for (final child in node.nodes) {
          visit(child);
        }
        if (block) buffer.writeln();
      }
    }

    visit(root);
    flushText();
  }
  return List.unmodifiable(parts);
}

String? _descriptionText(List<JapaneseAsmrDescriptionPart> parts) {
  final lines = <String>[];
  for (final part in parts) {
    if (part.text case final text?) lines.add(text);
  }
  final description = lines.join('\n');
  return description.isEmpty ? null : description;
}

String? _descriptionPictureUrl(Element picture, Uri pageUri, Element boundary) {
  for (final source in picture.querySelectorAll('source')) {
    final url = _descriptionImageUrl(source, pageUri, boundary: boundary);
    if (url != null) return url;
  }
  return _descriptionImageUrl(
    picture.querySelector('img'),
    pageUri,
    boundary: boundary,
  );
}

String? _descriptionImageUrl(
  Element? image,
  Uri pageUri, {
  required Element boundary,
}) {
  if (image == null) return null;
  if (_isExcludedRegion(image, boundary: boundary)) return null;
  for (final attribute in [
    'data-src',
    'data-lazy-src',
    'data-original',
    'data-lazy-srcset',
    'data-srcset',
    'srcset',
    'src',
  ]) {
    final raw = image.attributes[attribute]?.trim();
    if (raw == null || raw.isEmpty) continue;
    final candidate = attribute.endsWith('srcset')
        ? raw.split(',').first.trim().split(_space).firstOrNull
        : raw;
    final resolved = _resolve(pageUri, candidate);
    final url = _imageUrl(resolved) ?? _descriptionImageUri(resolved);
    if (url != null) return url;
  }
  return null;
}

String? _descriptionImageUri(Uri? uri) =>
    uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        uri.path != '/' &&
        !uri.path.toLowerCase().contains('placeholder')
    ? uri.toString()
    : null;

const _knownPlayerWrapperIds = {'cleanp_audio', 'audioplayer'};

bool _hasUnresolvedAudioSource(Element content) {
  final select = content.querySelector('select#selectSource');
  if (select != null && !_isExcludedRegion(select, boundary: content)) {
    return true;
  }
  for (final element in content.querySelectorAll('[id]')) {
    if (_isExcludedRegion(element, boundary: content)) continue;
    if (_knownPlayerWrapperIds.contains(element.id) ||
        element.id.startsWith('player-') ||
        element.id.startsWith('download-')) {
      return true;
    }
  }
  return content
      .querySelectorAll('audio, video')
      .any((element) => !_isExcludedRegion(element, boundary: content));
}

String? _detailAudioUrl(Element content) {
  final select = content.querySelector('select#selectSource');
  final sources = <String>{};
  if (select != null && !_isExcludedRegion(select, boundary: content)) {
    final options = select.querySelectorAll('option');
    final selectedOptions = options
        .where(
          (option) =>
              option.attributes.containsKey('selected') &&
              !option.attributes.containsKey('disabled'),
        )
        .toList(growable: false);
    if (selectedOptions.length > 1 || options.isEmpty) return null;
    final selectedWrapper = selectedOptions.isEmpty
        ? options
              .where((option) => !option.attributes.containsKey('disabled'))
              .map((option) => option.attributes['value'])
              .whereType<String>()
              .where(_knownPlayerWrapperIds.contains)
              .firstOrNull
        : selectedOptions.single.attributes['value'];
    if (selectedWrapper == null ||
        !_knownPlayerWrapperIds.contains(selectedWrapper)) {
      return null;
    }
    for (final wrapper in content.querySelectorAll('[id]')) {
      if (wrapper.id != selectedWrapper ||
          _isExcludedRegion(wrapper, boundary: content)) {
        continue;
      }
      for (final raw in _mediaSourceValues(wrapper)) {
        final url = japaneseAsmrSafeAudioUrl(raw);
        if (url != null) sources.add(url);
      }
    }
    return _singleTrackAudioSource(sources);
  }

  // The new template's player-1/player-2 elements are UI toggles. Resolve
  // the media wrappers directly and treat identical declarations as one track.
  for (final wrapper in content.querySelectorAll('[id]')) {
    if (!_knownPlayerWrapperIds.contains(wrapper.id) ||
        _isExcludedRegion(wrapper, boundary: content)) {
      continue;
    }
    for (final raw in _mediaSourceValues(wrapper)) {
      final url = japaneseAsmrSafeAudioUrl(raw);
      if (url != null) sources.add(url);
    }
  }
  return _singleTrackAudioSource(sources);
}

String? _singleTrackAudioSource(Set<String> sources) {
  if (sources.isEmpty) return null;
  if (sources.length == 1) return sources.single;
  final parsed = sources.map(Uri.parse).toList(growable: false);
  final identities = parsed.map(_legacyAudioFormatIdentity).toSet();
  if (identities.length != 1 ||
      parsed.any(
        (uri) => !const {
          '.mp3',
          '.m4a',
        }.any((extension) => uri.path.toLowerCase().endsWith(extension)),
      )) {
    return null;
  }
  return sources
          .where((raw) => Uri.parse(raw).path.toLowerCase().endsWith('.mp3'))
          .firstOrNull ??
      sources.first;
}

String _legacyAudioFormatIdentity(Uri uri) {
  final path = uri.path.replaceFirst(
    RegExp(r'\.(?:mp3|m4a)$', caseSensitive: false),
    '',
  );
  return uri.replace(path: path, fragment: '').toString();
}

Iterable<String> _mediaSourceValues(Element wrapper) sync* {
  for (final media in wrapper.querySelectorAll('audio, video, source')) {
    if (_isExcludedRegion(media, boundary: wrapper)) continue;
    for (final attribute in ['data-src', 'data-lazy-src', 'src']) {
      final value = media.attributes[attribute]?.trim();
      if (value != null && value.isNotEmpty) yield value;
    }
  }
}

List<JapaneseAsmrChapter> _detailChapters(Element content) {
  final chapters = <JapaneseAsmrChapter>[];
  var previousStart = -1;
  for (final table in content.querySelectorAll(
    'table#basic-chapter-playlist, table#plyr-chapter-playlist',
  )) {
    if (_isExcludedRegion(table, boundary: content)) continue;
    for (final anchor in table.querySelectorAll(
      'td a[data-track-title][data-value]',
    )) {
      if (_isExcludedRegion(anchor, boundary: table)) continue;
      final title = _value(anchor.attributes['data-track-title']);
      final rawStart = anchor.attributes['data-value']?.trim();
      if (title == null ||
          rawStart == null ||
          !RegExp(r'^[0-9]+$').hasMatch(rawStart)) {
        continue;
      }
      final seconds = int.tryParse(rawStart);
      if (seconds == null ||
          seconds <= previousStart ||
          seconds > japaneseAsmrMaxChapterStart.inSeconds) {
        continue;
      }
      chapters.add(
        JapaneseAsmrChapter(
          title: title,
          start: Duration(seconds: seconds),
        ),
      );
      previousStart = seconds;
    }
  }
  return List.unmodifiable(chapters);
}
