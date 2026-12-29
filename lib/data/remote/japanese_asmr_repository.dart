import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../../domain/media_kind.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/text_content.dart';
import 'app_http_client.dart';
import 'japanese_asmr_parser.dart';
import 'japanese_asmr_url_policy.dart';

const _maxHtmlBytes = 2 * 1024 * 1024;
const _maxPlaylistBytes = 2 * 1024 * 1024;
const _maxPlaylistRedirects = 3;
const _maxPlaylistDepth = 4;
const _requestTimeout = Duration(seconds: 20);
const _mediaRequestTimeout = Duration(seconds: 120);
const _challengeVerificationTimeout = Duration(seconds: 120);
final _challengeOptions = RegExp(r'\bwindow\._cf_chl_opt\s*=');
typedef _HtmlResponse = ({Uint8List bytes, String? contentType});
typedef JapaneseAsmrChallengeVerifier = Future<bool> Function(Uri uri);
typedef _HlsPlaylist = ({Duration? duration, Uri? nextUri});

class JapaneseAsmrRepository {
  JapaneseAsmrRepository({
    required http.Client client,
    this.timeout = _requestTimeout,
    this.mediaRequestTimeout = _mediaRequestTimeout,
    this.challengeVerificationTimeout = _challengeVerificationTimeout,
    this.verifyChallenge,
  }) : _client = client; // ignore: prefer_initializing_formals

  final http.Client _client;
  final Duration timeout;
  final Duration mediaRequestTimeout;
  final Duration challengeVerificationTimeout;
  final JapaneseAsmrChallengeVerifier? verifyChallenge;

  Future<JapaneseAsmrPage> fetchPage({Uri? pageUri}) async {
    final uri = pageUri ?? japaneseAsmrHomeUri;
    if (!isJapaneseAsmrArchiveUri(uri)) {
      throw const JapaneseAsmrNetworkException(
        'URL is not an allowed archive page',
      );
    }
    final body = await _loadHtml(uri);
    return _parseHtml(_parseArchive, (body: body, uri: uri));
  }

  Future<JapaneseAsmrEntry> fetchDetail(String postId) async {
    final uri = japaneseAsmrHomeUri.replace(pathSegments: [postId, '']);
    if (japaneseAsmrPostId(uri) != postId) {
      throw const JapaneseAsmrNetworkException('Invalid work page ID');
    }
    final body = await _loadHtml(uri);
    return _parseHtml(_parseDetail, (body: body, postId: postId));
  }

  Future<void> submitComment({
    required String postId,
    required String comment,
    String author = '',
  }) async {
    final normalizedPostId = postId.trim();
    final normalizedComment = comment.trim();
    final normalizedAuthor = author.trim();
    if (japaneseAsmrPostId(
          japaneseAsmrHomeUri.replace(pathSegments: [normalizedPostId, '']),
        ) !=
        normalizedPostId) {
      throw ArgumentError.value(postId, 'postId', 'Invalid work page ID');
    }
    if (normalizedComment.isEmpty || normalizedComment.length > 5000) {
      throw ArgumentError.value(
        comment,
        'comment',
        'Comment must contain 1 to 5000 characters',
      );
    }
    if (normalizedAuthor.length > 50) {
      throw ArgumentError.value(
        author,
        'author',
        'Author name must not exceed 50 characters',
      );
    }

    final postUri = japaneseAsmrHomeUri.replace(
      pathSegments: [normalizedPostId, ''],
    );
    // This GET can complete the site's access challenge before the only
    // side-effecting request, sharing the resulting native WebView cookies.
    await _loadHtml(postUri);

    final abort = Completer<void>();
    final timeoutTimer = Timer(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final request =
          http.AbortableRequest(
              'POST',
              japaneseAsmrHomeUri.replace(path: '/wp-comments-post.php'),
              abortTrigger: abort.future,
            )
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers.addAll({
              'accept': 'text/html,application/xhtml+xml',
              'referer': postUri.toString(),
            })
            ..bodyFields = {
              'comment': normalizedComment,
              if (normalizedAuthor.isNotEmpty) 'author': normalizedAuthor,
              'comment_post_ID': normalizedPostId,
              'comment_parent': '0',
            };
      final response = await _client.send(request);
      final location = _header(response.headers, 'location');
      final target = location == null ? null : postUri.resolve(location);
      await response.stream.listen((_) {}).cancel();
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          target != null &&
          _isCommentSuccessRedirect(target, postUri)) {
        return;
      }
      throw const JapaneseAsmrCommentSubmissionException();
    } on JapaneseAsmrCommentSubmissionException {
      rethrow;
    } on Object {
      // The server may have accepted the comment before a connection failed.
      // Never retry this POST automatically.
      throw const JapaneseAsmrCommentSubmissionException();
    } finally {
      timeoutTimer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  bool _isCommentSuccessRedirect(Uri target, Uri postUri) =>
      target.scheme == 'https' &&
      target.host == japaneseAsmrHomeUri.host &&
      target.port == japaneseAsmrHomeUri.port &&
      target.userInfo.isEmpty &&
      target.path == postUri.path;

  Future<List<JapaneseAsmrTag>> fetchTagDirectory() async {
    final uri = japaneseAsmrHomeUri.replace(path: '/tags/');
    return _parseHtml(_parseTagDirectory, await _loadHtml(uri));
  }

  /// Resolves a completed HLS media playlist duration without downloading audio.
  ///
  /// Progressive files and live playlists do not expose a reliable duration
  /// from their URL, so they intentionally return null.
  Future<Duration?> resolveAudioDuration(JapaneseAsmrEntry entry) async {
    final rawAudioUrl = entry.audioUrl?.trim();
    if (rawAudioUrl == null || rawAudioUrl.isEmpty) return null;

    final initialUri = Uri.tryParse(rawAudioUrl);
    if (initialUri == null ||
        !initialUri.path.toLowerCase().endsWith('.m3u8')) {
      return null;
    }
    if (!_isAllowedMediaPlaylistUri(initialUri)) {
      throw const JapaneseAsmrNetworkException(
        'Audio playlist URL is not allowed',
      );
    }

    var currentUri = initialUri;
    for (var depth = 0; depth < _maxPlaylistDepth; depth++) {
      final body = await _loadMediaPlaylist(currentUri);
      final playlist = _parseMediaPlaylist(body, currentUri);
      if (playlist.duration != null) return playlist.duration;
      final nextUri = playlist.nextUri;
      if (nextUri == null) return null;
      if (!_isAllowedMediaPlaylistUri(nextUri)) {
        throw const JapaneseAsmrNetworkException(
          'Audio playlist points outside allowed media hosts',
        );
      }
      currentUri = nextUri;
    }
    throw const JapaneseAsmrNetworkException(
      'Audio playlist nesting exceeded the limit',
    );
  }

  Future<String> _loadMediaPlaylist(Uri initialUri) async {
    var uri = initialUri;
    var redirects = 0;
    while (true) {
      if (!_isAllowedMediaPlaylistUri(uri)) {
        throw const JapaneseAsmrNetworkException(
          'Audio playlist URL is not allowed',
        );
      }

      final abort = Completer<void>();
      var timedOut = false;
      final timeoutTimer = Timer(mediaRequestTimeout, () {
        timedOut = true;
        if (!abort.isCompleted) abort.complete();
      });
      try {
        final request =
            http.AbortableRequest('GET', uri, abortTrigger: abort.future)
              ..followRedirects = false
              ..maxRedirects = 0
              ..headers.addAll(
                mediaRequestHeaders(uri, sourceKey: japaneseAsmrSourceKey),
              );
        final streamed = await _sendMediaRequest(request);
        if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
          final location = _header(streamed.headers, 'location');
          if (location == null || redirects >= _maxPlaylistRedirects) {
            throw const JapaneseAsmrNetworkException(
              'Audio playlist redirect is not allowed',
            );
          }
          final target = uri.resolve(location);
          if (!_isAllowedMediaPlaylistUri(target)) {
            throw const JapaneseAsmrNetworkException(
              'Audio playlist redirect points outside allowed media hosts',
            );
          }
          uri = target;
          redirects++;
          continue;
        }
        if (streamed.statusCode != 200) {
          throw JapaneseAsmrNetworkException(
            'Audio playlist returned HTTP ${streamed.statusCode}',
          );
        }
        if (streamed.contentLength case final length?
            when length > _maxPlaylistBytes) {
          throw const JapaneseAsmrNetworkException(
            'Audio playlist exceeded the size limit',
          );
        }

        final bytes = <int>[];
        await for (final chunk in streamed.stream) {
          if (bytes.length + chunk.length > _maxPlaylistBytes) {
            throw const JapaneseAsmrNetworkException(
              'Audio playlist exceeded the size limit',
            );
          }
          bytes.addAll(chunk);
        }
        try {
          return utf8.decode(bytes);
        } on FormatException {
          throw const JapaneseAsmrNetworkException(
            'Audio playlist is not valid UTF-8',
          );
        }
      } on JapaneseAsmrNetworkException {
        rethrow;
      } on Object {
        if (timedOut) {
          throw const JapaneseAsmrNetworkException(
            'Audio playlist request timed out',
          );
        }
        throw const JapaneseAsmrNetworkException(
          'Audio playlist request failed',
        );
      } finally {
        timeoutTimer.cancel();
        if (!abort.isCompleted) abort.complete();
      }
    }
  }

  Future<http.StreamedResponse> _sendMediaRequest(http.BaseRequest request) {
    final client = _client;
    if (client is OkHttpHttpClient) {
      return client.send(request, verifyJapaneseAsmrMedia: true);
    }
    return client.send(request);
  }

  _HlsPlaylist _parseMediaPlaylist(String body, Uri baseUri) {
    final lines = body.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));
    if (lines.isEmpty || lines.first.trim() != '#EXTM3U') {
      return (duration: null, nextUri: null);
    }

    final variantIndex = lines.indexWhere(
      (line) => line.trimLeft().startsWith('#EXT-X-STREAM-INF:'),
    );
    if (variantIndex >= 0) {
      for (var index = variantIndex + 1; index < lines.length; index++) {
        final line = lines[index].trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final nextUri = baseUri.resolve(line);
        return (duration: null, nextUri: nextUri);
      }
      return (duration: null, nextUri: null);
    }

    if (!lines.any((line) => line.trim() == '#EXT-X-ENDLIST')) {
      return (duration: null, nextUri: null);
    }

    var totalMilliseconds = 0;
    var segmentCount = 0;
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXTINF:')) continue;
      final rawSeconds = line
          .substring('#EXTINF:'.length)
          .split(',')
          .first
          .trim();
      final seconds = double.tryParse(rawSeconds);
      if (seconds == null || !seconds.isFinite || seconds <= 0) {
        return (duration: null, nextUri: null);
      }
      totalMilliseconds += (seconds * Duration.millisecondsPerSecond).round();
      segmentCount++;
    }
    if (segmentCount == 0 || totalMilliseconds <= 0) {
      return (duration: null, nextUri: null);
    }
    return (duration: Duration(milliseconds: totalMilliseconds), nextUri: null);
  }

  bool _isAllowedMediaPlaylistUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == 'v.weeab0o.xyz' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      uri.path.toLowerCase().endsWith('.m3u8');

  String? _header(Map<String, String> headers, String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }

  Future<_HtmlResponse> _loadHtml(
    Uri uri, {
    bool allowChallengeVerification = true,
  }) async {
    if (!isJapaneseAsmrPublicPageUri(uri)) {
      throw const JapaneseAsmrNetworkException(
        'URL is not an allowed public page',
      );
    }
    final abort = Completer<void>();
    var timedOut = false;
    final timeoutTimer = Timer(timeout, () {
      timedOut = true;
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers['accept'] = 'text/html,application/xhtml+xml';
      final streamed = await _client.send(request);
      if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
        if (_hasChallengeHeader(streamed.headers)) {
          if (!await _verifyChallenge(uri, allowChallengeVerification)) {
            throw const JapaneseAsmrChallengeException();
          }
          return await _loadHtml(uri, allowChallengeVerification: false);
        }
        throw const JapaneseAsmrNetworkException('Redirects are not followed');
      }
      if (streamed.contentLength case final length?
          when length > _maxHtmlBytes) {
        throw const JapaneseAsmrNetworkException(
          'HTML response exceeded the size limit',
        );
      }
      final bytes = <int>[];
      await for (final chunk in streamed.stream) {
        if (bytes.length + chunk.length > _maxHtmlBytes) {
          throw const JapaneseAsmrNetworkException(
            'HTML response exceeded the size limit',
          );
        }
        bytes.addAll(chunk);
      }
      final response = http.Response.bytes(
        bytes,
        streamed.statusCode,
        headers: streamed.headers,
        request: streamed.request,
        reasonPhrase: streamed.reasonPhrase,
      );
      final type = response.headers['content-type'];
      final isHtml = isHtmlText(contentType: type);
      if (_hasChallengeHeader(response.headers) ||
          (isHtml && _looksLikeChallenge(response.bodyBytes))) {
        if (!await _verifyChallenge(uri, allowChallengeVerification)) {
          throw const JapaneseAsmrChallengeException();
        }
        return await _loadHtml(uri, allowChallengeVerification: false);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw JapaneseAsmrNetworkException(
          'The public page returned HTTP ${response.statusCode}',
        );
      }
      if (!isHtml) {
        throw const JapaneseAsmrNetworkException(
          'The response is not an HTML page',
        );
      }
      return (bytes: response.bodyBytes, contentType: type);
    } on JapaneseAsmrNetworkException {
      rethrow;
    } on JapaneseAsmrChallengeException {
      rethrow;
    } on Object {
      if (timedOut) {
        throw const JapaneseAsmrNetworkException(
          'The public page request timed out',
        );
      }
      throw const JapaneseAsmrNetworkException(
        'The public page request failed',
      );
    } finally {
      timeoutTimer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  bool _hasChallengeHeader(Map<String, String> headers) =>
      headers['cf-mitigated']?.trim().toLowerCase() == 'challenge';

  Future<bool> _verifyChallenge(
    Uri uri,
    bool allowChallengeVerification,
  ) async {
    final verifier = verifyChallenge;
    if (!allowChallengeVerification || verifier == null) return false;
    try {
      return await verifier(uri).timeout(challengeVerificationTimeout);
    } on Object {
      return false;
    }
  }

  bool _looksLikeChallenge(List<int> bytes) {
    final sample = utf8
        .decode(bytes.take(4096).toList(), allowMalformed: true)
        .toLowerCase();
    if (!sample.contains('just a moment') &&
        !sample.contains('attention required! | cloudflare')) {
      return false;
    }
    final document = html.parse(sample);
    final title = document.querySelector('title')?.text.trim() ?? '';
    return (title.startsWith('just a moment') ||
            title == 'attention required! | cloudflare') &&
        (document.querySelector('form#cf-chl-form') != null ||
            document
                .querySelectorAll('script')
                .any((script) => _challengeOptions.hasMatch(script.text)));
  }
}

Future<Result> _parseHtml<Message, Result>(
  ComputeCallback<Message, Result> callback,
  Message input,
) async {
  try {
    return await compute(callback, input, debugLabel: 'japanese-asmr-html');
  } on Object {
    throw const JapaneseAsmrParseException();
  }
}

String _decodeHtml(_HtmlResponse response) =>
    decodeTextBytes(response.bytes, contentType: response.contentType);

JapaneseAsmrPage _parseArchive(({_HtmlResponse body, Uri uri}) input) =>
    const JapaneseAsmrParser().parseArchive(
      _decodeHtml(input.body),
      pageUri: input.uri,
    );

JapaneseAsmrEntry _parseDetail(({_HtmlResponse body, String postId}) input) =>
    const JapaneseAsmrParser().parseDetail(
      _decodeHtml(input.body),
      postId: input.postId,
    );

List<JapaneseAsmrTag> _parseTagDirectory(_HtmlResponse body) =>
    const JapaneseAsmrParser().parseTagDirectory(_decodeHtml(body));

class JapaneseAsmrNetworkException implements Exception {
  const JapaneseAsmrNetworkException([this.message = '']);

  final String message;

  @override
  String toString() => message.isEmpty ? 'JapaneseASMR network error' : message;
}

class JapaneseAsmrChallengeException implements Exception {
  const JapaneseAsmrChallengeException([
    this.message = 'The public site requires an access challenge',
  ]);

  final String message;

  @override
  String toString() => message;
}

class JapaneseAsmrCommentSubmissionException implements Exception {
  const JapaneseAsmrCommentSubmissionException();

  @override
  String toString() =>
      'Japanese ASMR comment submission could not be confirmed';
}

class JapaneseAsmrParseException implements Exception {
  const JapaneseAsmrParseException([
    this.message = 'Unable to parse the public page',
  ]);

  final String message;

  @override
  String toString() => message;
}
