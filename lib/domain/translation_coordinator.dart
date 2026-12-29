import 'dart:async';
import 'dart:convert';

import 'translation_provider.dart';

/// Identifies a translation cache partition.
///
/// Provider credentials are deliberately excluded from this value.
class TranslationRequestScope {
  const TranslationRequestScope({
    required this.providerId,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.endpoint,
    this.model,
    this.providerConfiguration,
  });

  final String providerId;
  final String sourceLanguage;
  final String targetLanguage;
  final String? endpoint;
  final String? model;
  final String? providerConfiguration;

  String get cacheKey => jsonEncode([
    providerId,
    sourceLanguage,
    targetLanguage,
    endpoint,
    model,
    providerConfiguration,
  ]);
}

/// Coordinates translation requests, caches completed results, and prevents
/// duplicate in-flight calls.
class TranslationCoordinator {
  TranslationCoordinator({
    this.maxConcurrentRequests = 3,
    this.maxChunkCharacters = 1800,
  }) {
    if (maxConcurrentRequests < 1) {
      throw ArgumentError.value(
        maxConcurrentRequests,
        'maxConcurrentRequests',
        'Must be at least 1',
      );
    }
    if (maxChunkCharacters < 1) {
      throw ArgumentError.value(
        maxChunkCharacters,
        'maxChunkCharacters',
        'Must be at least 1',
      );
    }
  }

  final int maxConcurrentRequests;
  final int maxChunkCharacters;
  final Map<String, String> _cache = {};
  final Map<String, Future<String>> _inFlight = {};
  final List<Completer<void>> _waitingPermits = [];
  int _activeRequests = 0;
  int _cacheGeneration = 0;

  Future<String> translate(
    String text, {
    required TranslationProvider provider,
    String? sourceLanguage,
    required String targetLanguage,
  }) {
    if (text.isEmpty) return Future<String>.value(text);
    final scope = requestScope(
      provider: provider,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    );
    return _translateScoped(text, scope, provider);
  }

  /// Translates the filename's title while preserving its leading track
  /// number and trailing extension.
  ///
  /// Requests are reused only when the title is exactly equal after removing
  /// a conventional leading track number and the final extension. Similar
  /// but different track titles are intentionally kept separate.
  Future<String> translateFileName(
    String fileName, {
    required TranslationProvider provider,
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    final parsed = _parseFileName(fileName);
    if (parsed == null || parsed.title.trim().isEmpty) return fileName;
    final translatedTitle = await translate(
      parsed.title,
      provider: provider,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    );
    return '${parsed.prefix}$translatedTitle${parsed.extension}';
  }

  /// Translates a long document in paragraph-sized pieces while retaining
  /// blank lines and the original newline style between paragraphs.
  Future<String> translateLongText(
    String text, {
    required TranslationProvider provider,
    String? sourceLanguage,
    required String targetLanguage,
  }) async {
    if (text.isEmpty) return text;
    final paragraphs = _splitParagraphs(text);
    final output = StringBuffer();
    for (final paragraph in paragraphs) {
      if (paragraph.separatorBefore.isNotEmpty) {
        output.write(paragraph.separatorBefore);
      }
      if (paragraph.content.isEmpty) continue;
      final chunks = _splitText(paragraph.content, maxChunkCharacters);
      for (final chunk in chunks) {
        output.write(
          await translate(
            chunk,
            provider: provider,
            sourceLanguage: sourceLanguage,
            targetLanguage: targetLanguage,
          ),
        );
      }
    }
    return output.toString();
  }

  String? cachedTranslation(
    String text, {
    required TranslationProvider provider,
    String? sourceLanguage,
    required String targetLanguage,
  }) {
    if (text.isEmpty) return text;
    final scope = requestScope(
      provider: provider,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    );
    return _cache[_textCacheKey(scope, text)];
  }

  /// Removes all completed and pending cache entries.
  ///
  /// Pending network calls are not cancellable through the provider API.
  /// Clearing prevents their eventual responses from repopulating the cache.
  void clearCache() {
    _cacheGeneration++;
    _cache.clear();
    _inFlight.clear();
  }

  TranslationRequestScope requestScope({
    required TranslationProvider provider,
    String? sourceLanguage,
    required String targetLanguage,
  }) {
    final TranslationProviderCacheIdentity? identity =
        provider is TranslationProviderCacheIdentity
        ? provider as TranslationProviderCacheIdentity
        : null;
    return TranslationRequestScope(
      providerId: identity?.providerId ?? provider.runtimeType.toString(),
      sourceLanguage: _normalizedLanguage(sourceLanguage, fallback: 'auto'),
      targetLanguage: _normalizedLanguage(targetLanguage, fallback: ''),
      endpoint: identity?.cacheEndpoint,
      model: identity?.cacheModel,
      providerConfiguration: identity?.cacheScope,
    );
  }

  Future<String> _translateScoped(
    String text,
    TranslationRequestScope scope,
    TranslationProvider provider,
  ) {
    final key = _textCacheKey(scope, text);
    final cached = _cache[key];
    if (cached != null) return Future<String>.value(cached);
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final generation = _cacheGeneration;
    late final Future<String> request;
    request = _loadAndCache(key, text, scope, provider, generation);
    _inFlight[key] = request;
    return request;
  }

  Future<String> _loadAndCache(
    String key,
    String text,
    TranslationRequestScope scope,
    TranslationProvider provider,
    int generation,
  ) async {
    try {
      await _acquirePermit();
      late final String result;
      try {
        result = await provider.translate(
          text,
          sourceLanguage: scope.sourceLanguage == 'auto'
              ? null
              : scope.sourceLanguage,
          targetLanguage: scope.targetLanguage,
        );
      } finally {
        _releasePermit();
      }
      if (result.trim().isEmpty) {
        throw const TranslationProviderException('翻译服务没有返回译文。');
      }
      if (_cacheGeneration == generation) _cache[key] = result;
      return result;
    } finally {
      if (_cacheGeneration == generation) _inFlight.remove(key);
    }
  }

  Future<void> _acquirePermit() async {
    if (_activeRequests < maxConcurrentRequests) {
      _activeRequests++;
      return;
    }
    final waiter = Completer<void>();
    _waitingPermits.add(waiter);
    await waiter.future;
  }

  void _releasePermit() {
    if (_waitingPermits.isNotEmpty) {
      _waitingPermits.removeAt(0).complete();
    } else {
      _activeRequests--;
    }
  }

  String _textCacheKey(TranslationRequestScope scope, String text) =>
      '${scope.cacheKey}|${jsonEncode(text)}';

  static String _normalizedLanguage(String? value, {required String fallback}) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? fallback : normalized;
  }

  static _ParsedFileName? _parseFileName(String fileName) {
    final match = RegExp(
      r'^(\s*\d{1,4}(?:[.-]\d{1,4})*(?:\s*[-_.、)]\s*|\s+))?(.+?)(\.[^./\\]+)?$',
    ).firstMatch(fileName);
    if (match == null) return null;
    return _ParsedFileName(
      prefix: match.group(1) ?? '',
      title: match.group(2) ?? '',
      extension: match.group(3) ?? '',
    );
  }

  static List<_ParagraphPart> _splitParagraphs(String text) {
    final separator = RegExp(r'(?:\r\n|\n|\r){2,}');
    final parts = <_ParagraphPart>[];
    var previousEnd = 0;
    var separatorBefore = '';
    for (final match in separator.allMatches(text)) {
      parts.add(
        _ParagraphPart(
          separatorBefore: separatorBefore,
          content: text.substring(previousEnd, match.start),
        ),
      );
      separatorBefore = match.group(0)!;
      previousEnd = match.end;
    }
    parts.add(
      _ParagraphPart(
        separatorBefore: separatorBefore,
        content: text.substring(previousEnd),
      ),
    );
    return parts;
  }

  static List<String> _splitText(String text, int maxCharacters) {
    if (text.length <= maxCharacters) return [text];
    final chunks = <String>[];
    var start = 0;
    while (start < text.length) {
      final remaining = text.length - start;
      if (remaining <= maxCharacters) {
        chunks.add(text.substring(start));
        break;
      }
      final maxEnd = start + maxCharacters;
      final boundary = _preferredBoundary(text, start, maxEnd);
      chunks.add(text.substring(start, boundary));
      start = boundary;
    }
    return chunks;
  }

  static int _preferredBoundary(String text, int start, int maxEnd) {
    final minimumEnd = start + (maxEnd - start) ~/ 2;
    for (var index = maxEnd; index > minimumEnd; index--) {
      final codeUnit = text.codeUnitAt(index - 1);
      if (codeUnit == 0x0a ||
          codeUnit == 0x0d ||
          codeUnit == 0x20 ||
          codeUnit == 0x3000 ||
          codeUnit == 0x3002 ||
          codeUnit == 0xff01 ||
          codeUnit == 0xff1f) {
        return index;
      }
    }
    return maxEnd;
  }
}

class _ParsedFileName {
  const _ParsedFileName({
    required this.prefix,
    required this.title,
    required this.extension,
  });

  final String prefix;
  final String title;
  final String extension;
}

class _ParagraphPart {
  const _ParagraphPart({required this.separatorBefore, required this.content});

  final String separatorBefore;
  final String content;
}
