import 'japanese_asmr_entry.dart';

/// Resolves visible tag names without changing the site's canonical slugs.
class JapaneseAsmrTagResolver {
  JapaneseAsmrTagResolver({
    Iterable<JapaneseAsmrTag> directory = const [],
    this._chineseNames = const {},
    this._japaneseNames = const {},
    this._observedNumericTags = const {},
  }) {
    final index = _indexDirectory(directory);
    _directory = index.tags;
    _ambiguousJapaneseNames = index.ambiguousJapaneseNames;
  }

  late final Map<String, JapaneseAsmrTag?> _directory;
  final Map<String, String> _chineseNames;
  final Map<String, String> _japaneseNames;
  final Map<String, JapaneseAsmrTag> _observedNumericTags;
  late final Set<String> _ambiguousJapaneseNames;

  List<JapaneseAsmrTag> archiveTags(Iterable<String> tokens) {
    final visible = <JapaneseAsmrTag>[];
    final seenSlugs = <String>{};
    final seenLabels = <String>{};
    for (final token in tokens) {
      final tokenKey = japaneseAsmrTagSlugKey(token);
      final tag = japaneseAsmrNumericTagToken.hasMatch(tokenKey)
          ? _observedNumericTags[tokenKey]
          : _directory[tokenKey] ??
                (_directory.containsKey(tokenKey)
                    ? null
                    : JapaneseAsmrTag(
                        slug: tokenKey,
                        label: _readableSlug(tokenKey),
                      ));
      if (tag == null) continue;
      final key = japaneseAsmrTagSlugKey(tag.slug);
      if (key.isEmpty || !seenSlugs.add(key)) continue;
      final directoryTag = _directory[key];
      if (_directory.containsKey(key) && directoryTag == null) continue;
      final resolved = _resolve(directoryTag ?? tag);
      if (resolved != null &&
          seenLabels.add(_displayLabelKey(resolved.label))) {
        visible.add(resolved);
      }
    }
    return visible;
  }

  List<JapaneseAsmrTag> archiveSourceTags(Iterable<String> tokens) {
    final tags = <JapaneseAsmrTag>[];
    final seenSlugs = <String>{};
    for (final token in tokens) {
      final key = japaneseAsmrTagSlugKey(token);
      final tag = japaneseAsmrNumericTagToken.hasMatch(key)
          ? _observedNumericTags[key]
          : _directory[key];
      if (tag == null) continue;
      final slug = japaneseAsmrTagSlugKey(tag.slug);
      if (!seenSlugs.add(slug)) continue;
      final directoryTag = _directory[slug];
      tags.add(directoryTag ?? tag);
    }
    return List.unmodifiable(tags);
  }

  List<JapaneseAsmrTag> detailTags(Iterable<JapaneseAsmrTag> tags) {
    final visible = <JapaneseAsmrTag>[];
    final seenSlugs = <String>{};
    final seenLabels = <String>{};
    for (final tag in tags) {
      final key = japaneseAsmrTagSlugKey(tag.slug);
      if (key.isEmpty || !seenSlugs.add(key)) continue;
      final directoryTag = _directory[key];
      if (_directory.containsKey(key) && directoryTag == null) continue;
      final resolved = _resolve(directoryTag ?? tag);
      if (resolved != null &&
          seenLabels.add(_displayLabelKey(resolved.label))) {
        visible.add(resolved);
      }
    }
    return visible;
  }

  JapaneseAsmrTag? _resolve(JapaneseAsmrTag tag) {
    if (isJapaneseAsmrTagGroup(tag)) return null;
    final label = resolveLabel(tag.label);
    return label.isEmpty ? null : JapaneseAsmrTag(slug: tag.slug, label: label);
  }

  /// Resolves an English, bilingual, or Japanese label using the same exact
  /// rules as regular tag chips.
  String resolveLabel(String value) {
    final label = value.trim();
    final name = resolveJapaneseName(label);
    if (name == null) return label;
    final key = japaneseAsmrTagNameKey(name);
    return _ambiguousJapaneseNames.contains(key)
        ? name
        : _chineseNames[key] ?? name;
  }

  /// Resolves the stable Japanese identity without applying a display locale.
  String? resolveJapaneseName(String value) {
    final label = value.trim();
    return japaneseAsmrTagJapaneseName(label) ??
        _japaneseNames[japaneseAsmrTagNameKey(label)];
  }

  static _DirectoryIndex _indexDirectory(Iterable<JapaneseAsmrTag> directory) {
    final tags = <String, JapaneseAsmrTag?>{};
    final slugsByName = <String, Set<String>>{};
    for (final tag in directory) {
      final key = japaneseAsmrTagSlugKey(tag.slug);
      if (key.isEmpty) continue;
      if (!tags.containsKey(key)) {
        tags[key] = tag;
      } else {
        final previous = tags[key];
        if (previous != null &&
            japaneseAsmrTagJapaneseName(previous.label) !=
                japaneseAsmrTagJapaneseName(tag.label)) {
          tags[key] = null;
        }
      }
      if (!isJapaneseAsmrTagGroup(tag)) {
        final name = japaneseAsmrTagJapaneseName(tag.label);
        if (name != null) {
          (slugsByName[japaneseAsmrTagNameKey(name)] ??= <String>{}).add(key);
        }
      }
    }
    return _DirectoryIndex(
      tags: tags,
      ambiguousJapaneseNames: {
        for (final entry in slugsByName.entries)
          if (entry.value.length > 1) entry.key,
      },
    );
  }

  String _displayLabelKey(String value) => value.trim().toLowerCase();

  String _readableSlug(String value) =>
      value.replaceAll(RegExp(r'[-_]+'), ' ').trim();
}

class _DirectoryIndex {
  const _DirectoryIndex({
    required this.tags,
    required this.ambiguousJapaneseNames,
  });

  final Map<String, JapaneseAsmrTag?> tags;
  final Set<String> ambiguousJapaneseNames;
}

final japaneseAsmrNumericTagToken = RegExp(r'^[0-9]+$');
final _japaneseScript = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]',
  unicode: true,
);
final _bracketedTagName = RegExp('\u3010([^\u3010\u3011]+)\u3011');
final _ratingTag = RegExp(
  r'^(?:r[\s-]?1[58]|1[58]\s*\+|all[- ]?ages|adult|rating(?:-.*)?)$',
);
const _ratingTagNames = {
  '18\u7981',
  '15\u7981',
  '\u5168\u5e74\u9f62',
  '\u5168\u5e74\u9f61',
  '\u5168\u5e74\u9f84',
  '\u6210\u4eba',
  '\u6210\u4eba\u5411\u3051',
};

/// Extracts the explicit Japanese part of a bilingual directory label.
String? japaneseAsmrTagJapaneseName(String label) {
  final text = label.trim();
  for (final match in _bracketedTagName.allMatches(text)) {
    final name = match[1]!.trim();
    if (_japaneseScript.hasMatch(name)) return name;
  }
  return _japaneseScript.hasMatch(text) ? text : null;
}

/// Uses the same exact normalization as CatalogTermName.normalizedValue.
String japaneseAsmrTagNameKey(String name) => name.trim().toLowerCase();

String japaneseAsmrTagSlugKey(String slug) {
  final value = slug.trim().toLowerCase();
  if (!value.contains('%')) return value;
  try {
    return Uri.decodeComponent(value).toLowerCase();
  } on ArgumentError {
    return value;
  } on FormatException {
    return value;
  }
}

bool isJapaneseAsmrTagGroup(JapaneseAsmrTag tag) {
  final slug = japaneseAsmrTagSlugKey(tag.slug);
  final label = japaneseAsmrTagNameKey(
    japaneseAsmrTagJapaneseName(tag.label) ?? tag.label,
  );
  return slug.isEmpty ||
      japaneseAsmrNumericTagToken.hasMatch(slug) ||
      japaneseAsmrNumericTagToken.hasMatch(label) ||
      _ratingTag.hasMatch(slug) ||
      _ratingTag.hasMatch(label) ||
      _ratingTagNames.contains(slug) ||
      _ratingTagNames.contains(label);
}
