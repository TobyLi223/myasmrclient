enum _GlobalKeywordTermKind { text, tag, voiceActor, circle }

class _GlobalKeywordTerm {
  const _GlobalKeywordTerm(this.kind, this.value);

  final _GlobalKeywordTermKind kind;
  final String value;
}

/// Parses and matches the keyword expressions used by the ASMR.ONE search UI.
///
/// Kikoeru encodes selected tags, voice actors, and circles as
/// `$-t:value$`, `$-v:value$`, and `$-c:value$` tokens. Plain text is matched
/// against the searchable work fields.
class GlobalKeywordFilter {
  GlobalKeywordFilter._(List<_GlobalKeywordTerm> terms)
    : _terms = List.unmodifiable(terms);

  final List<_GlobalKeywordTerm> _terms;

  factory GlobalKeywordFilter.parse(String expression) {
    final terms = <_GlobalKeywordTerm>[];
    final text = StringBuffer();
    var index = 0;

    void flushText() {
      final value = text.toString();
      for (final word in value.split(RegExp(r'\s+'))) {
        if (word.isNotEmpty) {
          terms.add(_GlobalKeywordTerm(_GlobalKeywordTermKind.text, word));
        }
      }
      text.clear();
    }

    while (index < expression.length) {
      final marker = _typedMarkerAt(expression, index);
      if (marker != null) {
        final valueStart = index + 4;
        final end = expression.indexOf(r'$', valueStart);
        if (end >= 0) {
          flushText();
          final value = expression.substring(valueStart, end).trim();
          if (value.isNotEmpty) {
            terms.add(_GlobalKeywordTerm(marker, value));
          }
          index = end + 1;
          continue;
        }
      }

      if (expression.startsWith(r'$-', index)) {
        text.write(r'$');
        index += 2;
      } else {
        text.write(expression[index]);
        index++;
      }
    }

    flushText();
    return GlobalKeywordFilter._(terms);
  }

  /// Returns whether every term in this expression matches the supplied work.
  ///
  /// Plain terms may match the RJ number, title, tags, voice actors, or
  /// circles. Typed tokens are restricted to the corresponding field.
  bool matches({
    String title = '',
    String rj = '',
    Iterable<String> tags = const [],
    Iterable<String> voiceActors = const [],
    Iterable<String> circles = const [],
  }) {
    if (_terms.isEmpty) return true;

    final tagValues = tags.map((value) => value.toLowerCase()).toSet();
    final voiceActorValues = voiceActors
        .map((value) => value.toLowerCase())
        .toSet();
    final circleValues = circles.map((value) => value.toLowerCase()).toSet();
    final searchableText = [
      title.toLowerCase(),
      rj.toLowerCase(),
      ...tagValues,
      ...voiceActorValues,
      ...circleValues,
    ];

    for (final term in _terms) {
      final value = term.value.toLowerCase();
      final matched = switch (term.kind) {
        _GlobalKeywordTermKind.text => searchableText.any(
          (field) => field.contains(value),
        ),
        _GlobalKeywordTermKind.tag => tagValues.contains(value),
        _GlobalKeywordTermKind.voiceActor => voiceActorValues.contains(value),
        _GlobalKeywordTermKind.circle => circleValues.contains(value),
      };
      if (!matched) return false;
    }
    return true;
  }

  static _GlobalKeywordTermKind? _typedMarkerAt(String expression, int index) {
    if (expression.startsWith(r'$-t:', index)) {
      return _GlobalKeywordTermKind.tag;
    }
    if (expression.startsWith(r'$-v:', index)) {
      return _GlobalKeywordTermKind.voiceActor;
    }
    if (expression.startsWith(r'$-c:', index)) {
      return _GlobalKeywordTermKind.circle;
    }
    return null;
  }
}
