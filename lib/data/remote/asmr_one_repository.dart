import 'dart:convert';
import 'dart:async';

import 'package:http/http.dart' as http;

import '../../domain/catalog_filters.dart';
import '../../domain/catalog_term.dart';
import '../../domain/media_auth_policy.dart';
import '../../domain/rj_number.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import 'api_http_client.dart';

class AsmrOneSession {
  const AsmrOneSession({required this.token, required this.user});
  final String token;
  final Map<String, dynamic> user;
}

class AsmrOnePage {
  const AsmrOnePage({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.totalCount,
  });
  final List<SourceWork> items;
  final int page;
  final int pageSize;
  final int? totalCount;
  bool get hasNextPage => totalCount == null
      ? items.length >= pageSize
      : page * pageSize < totalCount!;
}

class AsmrOnePlaylist {
  const AsmrOnePlaylist({
    required this.id,
    required this.name,
    this.description,
    this.privacy,
    this.locale,
    this.worksCount,
    this.latestWorkId,
    this.mainCoverUrl,
    this.userName,
    this.playbackCount,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String? description;
  final int? privacy;
  final String? locale;
  final int? worksCount;
  final int? latestWorkId;
  final String? mainCoverUrl;
  final String? userName;
  final int? playbackCount;
  final String? createdAt;
  final String? updatedAt;

  factory AsmrOnePlaylist.fromJson(Map<String, dynamic> raw) => AsmrOnePlaylist(
    id: '${raw['id'] ?? ''}',
    name: '${raw['name'] ?? ''}',
    description: raw['description']?.toString(),
    privacy: _readInt(raw['privacy']),
    locale: raw['locale']?.toString(),
    worksCount: _readInt(raw['worksCount'] ?? raw['works_count']),
    latestWorkId: _readInt(raw['latestWorkID'] ?? raw['latestWorkId']),
    mainCoverUrl: (raw['mainCoverUrl'] ?? raw['main_cover_url'])?.toString(),
    userName: (raw['userName'] ?? raw['user_name'])?.toString(),
    playbackCount: _readInt(raw['playbackCount'] ?? raw['playback_count']),
    createdAt: (raw['createdAt'] ?? raw['created_at'])?.toString(),
    updatedAt: (raw['updatedAt'] ?? raw['updated_at'])?.toString(),
  );

  String get displayName => switch (name) {
    '__SYS_PLAYLIST_LIKED' => '我喜欢的',
    '__SYS_PLAYLIST_MARKED' => '我的标记',
    _ => name,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'privacy': privacy,
    'locale': locale,
    'worksCount': worksCount,
    'latestWorkID': latestWorkId,
    'mainCoverUrl': mainCoverUrl,
    'userName': userName,
    'playbackCount': playbackCount,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static int? _readInt(dynamic value) =>
      value is num ? value.toInt() : int.tryParse('$value');
}

class AsmrOnePlaylistMembership {
  const AsmrOnePlaylistMembership({
    required this.playlistId,
    required this.name,
    required this.exists,
  });

  final String playlistId;
  final String name;
  final bool exists;
}

class AsmrOnePlaylistPage {
  const AsmrOnePlaylistPage({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.totalCount,
  });

  final List<AsmrOnePlaylist> items;
  final int page;
  final int pageSize;
  final int? totalCount;

  bool get hasNextPage => totalCount == null
      ? items.length >= pageSize
      : page * pageSize < totalCount!;
}

class AsmrOneRepository {
  AsmrOneRepository({
    Uri? baseUri,
    required http.Client client,
    Duration connectSendTimeout = defaultApiConnectSendTimeout,
    Duration receiveTimeout = defaultApiReceiveTimeout,
  }) : baseUri = baseUri ?? Uri.parse('https://api.asmr.one'),
       client = ApiTimeoutClient(
         client,
         connectSendTimeout: connectSendTimeout,
         receiveTimeout: receiveTimeout,
       );

  Uri baseUri;
  final http.Client client;

  void setServer(String host) {
    if (!_supportedServers.contains(host)) return;
    baseUri = Uri.https(host, '');
  }

  Future<AsmrOnePage> listPublicWorks({
    int page = 1,
    int pageSize = 20,
    CatalogFilters filters = const CatalogFilters(),
  }) async {
    final uri = _endpoint('/api/works').replace(
      queryParameters: filters.queryParameters(page: page, pageSize: pageSize),
    );
    return _parsePage(await client.get(uri, headers: _headers(null)));
  }

  /// Kikoeru's popular shelf uses this authenticated recommender route.
  /// The reference request has no weekly period field, so this is not a
  /// guarantee of a week-bounded ranking.
  Future<AsmrOnePage> listPopularWorks(
    String token, {
    String keyword = '',
    int page = 1,
    bool subtitle = false,
  }) async {
    final response = await client.post(
      _endpoint('/api/recommender/popular'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'keyword': keyword,
        'page': page < 1 ? 1 : page,
        'subtitle': subtitle ? 1 : 0,
      }),
    );
    return _parsePage(response);
  }

  Future<AsmrOnePage> listPersonalizedRecommendations(
    String token, {
    required String recommenderUuid,
    String keyword = '',
    int page = 1,
    bool subtitle = false,
  }) async {
    final response = await client.post(
      _endpoint('/api/recommender/recommend-for-user'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'keyword': keyword,
        'page': page < 1 ? 1 : page,
        'subtitle': subtitle ? 1 : 0,
        'recommenderUuid': recommenderUuid,
      }),
    );
    return _parsePage(response);
  }

  Future<AsmrOnePage> listSimilarWorks(
    String token,
    String itemId, {
    int page = 1,
  }) async {
    final response = await client.post(
      _endpoint('/api/recommender/item-neighbors'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'keyword': '',
        'page': page < 1 ? 1 : page,
        'subtitle': 0,
        'itemId': itemId,
      }),
    );
    return _parsePage(response);
  }

  Future<AsmrOneSession> login(String name, String password) async {
    final response = await client.post(
      _endpoint('/api/auth/me'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'name': name, 'password': password}),
    );
    final body = _success(response);
    final token = body['token'];
    if (token is! String || token.isEmpty) {
      throw const FormatException('ASMR.ONE login response has no token');
    }
    final user = body['user'];
    return AsmrOneSession(
      token: token,
      user: user is Map<String, dynamic> ? user : body,
    );
  }

  Future<List<CatalogTermRecord>> listCatalogTerms(
    String token,
    CatalogTermKind kind,
  ) async {
    final response = await client.get(
      _endpoint(kind.apiPath),
      headers: _headers(token),
    );
    _ensureSuccess(response);
    final decoded = _decode(response.body);
    final dynamic rawItems;
    if (decoded is List) {
      rawItems = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final endpointKey = kind.apiPath.split('/').last;
      rawItems =
          decoded[endpointKey] ??
          decoded['items'] ??
          decoded['data'] ??
          decoded['results'];
    } else {
      rawItems = null;
    }
    if (rawItems is! List) {
      throw FormatException(
        'ASMR.ONE ${kind.storageKey} catalog response is not a list',
      );
    }
    return rawItems
        .whereType<Map<String, dynamic>>()
        .map((raw) => _catalogTerm(raw, kind))
        .whereType<CatalogTermRecord>()
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> getCurrentUser(String token) async {
    final body = _success(
      await client
          .get(_endpoint('/api/auth/me'), headers: _headers(token))
          .timeout(const Duration(seconds: 15)),
    );
    final user = body['user'];
    return user is Map<String, dynamic> ? user : body;
  }

  Future<AsmrOnePage> listWorks(
    String token, {
    int page = 1,
    int pageSize = 100,
  }) async {
    final uri = _endpoint('/api/works').replace(
      queryParameters: {
        'page': '${page < 1 ? 1 : page}',
        'pageSize': '${pageSize < 1 ? 1 : pageSize}',
        'order': 'create_date',
        'sort': 'desc',
        'subtitle': '0',
        'includeTranslationWorks': 'true',
        'seed': '21',
      },
    );
    return _parsePage(await client.get(uri, headers: _headers(token)));
  }

  /// Lists cloud playlists using the same account endpoint and filter values
  /// as the Kikoeru client: all, owned, and liked.
  Future<AsmrOnePlaylistPage> listPlaylists(
    String token, {
    String filterBy = 'all',
    int page = 1,
    int pageSize = 100,
  }) async {
    final uri = _endpoint('/api/playlist/get-playlists').replace(
      queryParameters: {
        'filterBy': filterBy,
        'page': '${page < 1 ? 1 : page}',
        'pageSize': '${pageSize < 1 ? 1 : pageSize}',
      },
    );
    final body = _success(await client.get(uri, headers: _headers(token)));
    final rawItems = body['playlists'];
    final pagination = body['pagination'];
    final currentPage =
        _int(
          pagination is Map
              ? pagination['currentPage'] ?? pagination['page']
              : null,
        ) ??
        (page < 1 ? 1 : page);
    final resolvedPageSize =
        _int(pagination is Map ? pagination['pageSize'] : null) ??
        (pageSize < 1 ? 1 : pageSize);
    final totalCount = _int(
      pagination is Map ? pagination['totalCount'] : null,
    );
    final items = rawItems is List
        ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(_playlist)
              .where((playlist) => playlist.id.isNotEmpty)
              .toList()
        : const <AsmrOnePlaylist>[];
    return AsmrOnePlaylistPage(
      items: items,
      page: currentPage,
      pageSize: resolvedPageSize,
      totalCount: totalCount,
    );
  }

  /// Lists works in an account playlist.
  Future<AsmrOnePage> getPlaylistWorks(
    String token,
    String playlistId, {
    int page = 1,
    int pageSize = 100,
  }) async {
    final uri = _endpoint('/api/playlist/get-playlist-works').replace(
      queryParameters: {
        'id': playlistId,
        'page': '${page < 1 ? 1 : page}',
        'pageSize': '${pageSize < 1 ? 1 : pageSize}',
      },
    );
    return _parsePage(await client.get(uri, headers: _headers(token)));
  }

  Future<AsmrOnePage> listReviews(
    String token, {
    String order = 'updated_at',
    String sort = 'desc',
    int page = 1,
    String? filter,
  }) async {
    final query = <String, String>{
      'order': order,
      'sort': sort,
      'page': '${page < 1 ? 1 : page}',
      if (filter != null && filter.isNotEmpty) 'filter': filter,
    };
    final uri = _endpoint('/api/review').replace(queryParameters: query);
    return _parsePage(await client.get(uri, headers: _headers(token)));
  }

  Future<void> saveReview(
    String token, {
    required int workId,
    num? rating,
    String? reviewText,
    String? progress,
  }) async {
    final response = await client.put(
      _endpoint('/api/review'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'work_id': workId,
        'rating': rating,
        'review_text': reviewText,
        'progress': progress,
      }),
    );
    _ensureSuccess(response);
  }

  Future<void> setReviewProgress(
    String token, {
    required int workId,
    required String? progress,
  }) async {
    final response = await client.put(
      _endpoint('/api/review'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({'work_id': workId, 'progress': progress}),
    );
    _ensureSuccess(response);
  }

  Future<void> deleteReview(String token, {required int workId}) async {
    final uri = _endpoint('/api/review')
        .replace(queryParameters: {'work_id': '$workId'});
    _ensureSuccess(await client.delete(uri, headers: _headers(token)));
  }

  Future<int> exportReviewsToPlaylist(
    String token, {
    required String type,
    required String playlistId,
  }) async {
    final response = await client.post(
      _endpoint('/api/review/export-review-works-to-playlist'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({'type': type, 'playlistID': playlistId}),
    );
    return _int(_success(response)['rowCount']) ?? 0;
  }

  /// Returns this work's membership status in every account playlist.
  /// Kikoeru and Neiro use this account endpoint before changing the liked
  /// system playlist.
  Future<List<AsmrOnePlaylistMembership>> getWorkPlaylistMembership(
    String token,
    String workId,
  ) async {
    final uri = _endpoint('/api/playlist/get-work-exist-status-in-my-playlists')
        .replace(
          queryParameters: {
            'workID': workId,
            'version': '2',
            'page': '1',
            'pageSize': '100',
          },
        );
    final body = _success(await client.get(uri, headers: _headers(token)));
    final rawEntries = body['playlists'] ?? body['results'] ?? const [];
    if (rawEntries is! List) {
      throw const FormatException(
        'ASMR.ONE playlist membership response is not a list',
      );
    }
    return rawEntries
        .whereType<Map<String, dynamic>>()
        .map((raw) {
          final exists = raw['exist'] == true || raw['exist'] == 1;
          return AsmrOnePlaylistMembership(
            playlistId: _string(raw['id']) ?? '',
            name: _string(raw['name']) ?? '',
            exists: exists,
          );
        })
        .where((entry) => entry.playlistId.isNotEmpty)
        .toList();
  }

  Future<void> addWorksToPlaylist(
    String token,
    String playlistId,
    List<String> workIds,
  ) => _mutatePlaylistWorks(
    token,
    '/api/playlist/add-works-to-playlist',
    playlistId,
    workIds,
  );

  Future<void> removeWorksFromPlaylist(
    String token,
    String playlistId,
    List<String> workIds,
  ) => _mutatePlaylistWorks(
    token,
    '/api/playlist/remove-works-from-playlist',
    playlistId,
    workIds,
  );

  Future<void> createPlaylist(
    String token, {
    required String name,
    required String description,
    required int privacy,
  }) async {
    final response = await client.post(
      _endpoint('/api/playlist/create-playlist'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'name': name,
        'description': description,
        'privacy': privacy,
        'locale': 'zh-CN',
        'works': const <String>[],
      }),
    );
    _ensureSuccess(response);
  }

  Future<void> editPlaylistMetadata(
    String token, {
    required String playlistId,
    required String name,
    required String description,
    required int privacy,
  }) async {
    final response = await client.post(
      _endpoint('/api/playlist/edit-playlist-metadata'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({
        'id': playlistId,
        'data': {'name': name, 'description': description, 'privacy': privacy},
      }),
    );
    _ensureSuccess(response);
  }

  Future<void> deletePlaylist(String token, String playlistId) async {
    final response = await client.post(
      _endpoint('/api/playlist/delete-playlist'),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({'id': playlistId}),
    );
    _ensureSuccess(response);
  }

  Future<void> _mutatePlaylistWorks(
    String token,
    String path,
    String playlistId,
    List<String> workIds,
  ) async {
    if (workIds.isEmpty) return;
    final response = await client.post(
      _endpoint(path),
      headers: {..._headers(token), 'content-type': 'application/json'},
      body: jsonEncode({'id': playlistId, 'works': workIds}),
    );
    _ensureSuccess(response);
  }

  Future<AsmrOnePage> search(
    String? token,
    String keyword, {
    int page = 1,
    int pageSize = 20,
    CatalogFilters filters = const CatalogFilters(),
  }) async {
    final uri = _endpoint('/api/search/${Uri.encodeComponent(keyword)}')
        .replace(
          queryParameters: filters.queryParameters(
            page: page,
            pageSize: pageSize,
          ),
        );
    return _parsePage(await client.get(uri, headers: _headers(token)));
  }

  Future<SourceWork> getWork(
    String? token,
    String id, {
    List<TrackNode> tracks = const [],
  }) async {
    final uri = _endpoint('/api/work/${Uri.encodeComponent(id)}')
        .replace(queryParameters: {'v': '2'});
    var response = await client.get(uri, headers: _headers(token));
    // Public work details are available without authentication. A stale
    // account token must not prevent opening a public work or loading its
    // track tree, so retry only authentication failures anonymously.
    if (token != null &&
        token.isNotEmpty &&
        (response.statusCode == 401 || response.statusCode == 403)) {
      response = await client.get(uri, headers: _headers(null));
    }
    final raw = _success(response);
    return _work(raw, tracks: tracks);
  }

  Future<List<TrackNode>> getTracks(String? token, String id) async {
    final uri = _endpoint('/api/tracks/${Uri.encodeComponent(id)}');
    var response = await client.get(uri, headers: _headers(token));
    if (token != null &&
        token.isNotEmpty &&
        (response.statusCode == 401 || response.statusCode == 403)) {
      response = await client.get(uri, headers: _headers(null));
    }
    _ensureSuccess(response);
    final decoded = _decode(response.body);
    final nodes = decoded is List
        ? decoded
        : decoded is Map<String, dynamic>
        ? decoded['items'] ?? decoded['tracks'] ?? decoded['children']
        : null;
    if (nodes is! List) {
      throw const FormatException('ASMR.ONE tracks response is not a list');
    }
    final tracks = <TrackNode>[];
    void visit(List<dynamic> values, String? parentKey, String path) {
      for (var index = 0; index < values.length; index++) {
        final raw = values[index];
        if (raw is! Map<String, dynamic>) continue;
        final key = '${path.isEmpty ? 'root' : path}:$index';
        final type =
            _string(raw['type'] ?? raw['fileType'] ?? raw['mimeType']) ??
            'unknown';
        final mimeType = _string(
          raw['mimeType'] ??
              raw['mime_type'] ??
              raw['mimetype'] ??
              raw['contentType'] ??
              raw['content_type'],
        );
        final hash = _string(raw['hash']);
        final direct = _string(
          raw['streamUrl'] ??
              raw['mediaStreamUrl'] ??
              raw['stream_url'] ??
              raw['media_stream_url'] ??
              raw['url'],
        );
        tracks.add(
          TrackNode(
            trackKey: key,
            parentKey: parentKey,
            title:
                _string(raw['title'] ?? raw['fileName'] ?? raw['name']) ?? '',
            type: type,
            duration: _durationFromRaw(raw),
            fileSizeBytes: _fileSizeBytes(raw),
            streamUrl:
                direct ??
                (hash == null
                    ? null
                    : _endpoint('/api/media/stream/$hash').toString()),
            downloadUrl: _string(
              raw['mediaDownloadUrl'] ??
                  raw['media_download_url'] ??
                  raw['mediaUrl'] ??
                  raw['media_url'] ??
                  raw['downloadUrl'] ??
                  raw['download_url'],
            ),
            mimeType: mimeType,
            sortOrder: tracks.length,
            extraJson: compactTrackExtraJson(raw),
          ),
        );
        final children =
            raw['children'] ?? raw['child'] ?? raw['items'] ?? raw['tracks'];
        if (children is List) visit(children, key, key);
      }
    }

    visit(nodes, null, '');
    return tracks;
  }

  AsmrOnePage _parsePage(http.Response response) {
    final body = _success(response);
    final rawItems =
        body['works'] ?? body['items'] ?? body['reviews'] ?? const [];
    final pagination = body['pagination'];
    final page =
        _int(
          pagination is Map
              ? pagination['currentPage'] ?? pagination['page']
              : null,
        ) ??
        1;
    final pageSize =
        _int(pagination is Map ? pagination['pageSize'] : null) ??
        (rawItems is List && rawItems.length >= 20 ? rawItems.length : 20);
    final total =
        _int(pagination is Map ? pagination['totalCount'] : null) ??
        _int(body['totalCount']);
    final items = rawItems is List
        ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(_work)
              .where((item) => item.rj.isNotEmpty && item.sourceId.isNotEmpty)
              .toList()
        : const <SourceWork>[];
    return AsmrOnePage(
      items: items,
      page: page,
      pageSize: pageSize,
      totalCount: total,
    );
  }

  SourceWork _work(
    Map<String, dynamic> raw, {
    List<TrackNode> tracks = const [],
  }) {
    var rj = '';
    for (final key in [
      'source_id',
      'sourceId',
      'original_workno',
      'originalWorkno',
    ]) {
      final candidate = _string(raw[key]);
      if (candidate == null) continue;
      try {
        rj = normalizeRj(candidate);
        break;
      } catch (_) {}
    }
    return SourceWork(
      sourceKey: 'asmr-one',
      sourceId: _string(raw['id']) ?? '',
      rj: rj,
      title: _string(raw['title'] ?? raw['name']) ?? '',
      coverUrl: _coverUrl(raw),
      thumbnailCoverUrl: _coverUrl(
        raw,
        candidates: const [
          'thumbnailCoverUrl',
          'thumbnail_cover_url',
          'thumbnailUrl',
          'thumbnail_url',
          'main_cover_url_small',
          'smallCoverUrl',
          'small_cover_url',
        ],
      ),
      pageUrl: _string(raw['pageUrl'] ?? raw['page_url']),
      metadataJson: jsonEncode(raw),
      tags: _tags(raw['tags'] ?? raw['tagDetails'] ?? raw['tag_details']),
      duration: _durationFromRaw(raw),
      tracks: tracks,
    );
  }

  CatalogTermRecord? _catalogTerm(
    Map<String, dynamic> raw,
    CatalogTermKind kind,
  ) {
    if (raw['special'] == true ||
        raw['is_special'] == true ||
        raw['isSpecial'] == true) {
      return null;
    }
    final names = _catalogTermNames(raw);
    if (names.isEmpty) return null;
    final sourceTermId = _string(
      raw['id'] ??
          raw['term_id'] ??
          raw['termId'] ??
          raw['tag_id'] ??
          raw['tagId'] ??
          raw['circle_id'] ??
          raw['circleId'] ??
          raw['va_id'] ??
          raw['vaId'],
    );
    final fallbackName = names.first.normalizedValue;
    if (fallbackName.isEmpty) return null;
    return CatalogTermRecord(
      sourceKey: 'asmr-one',
      kind: kind,
      sourceTermId: sourceTermId ?? 'name:$fallbackName',
      names: names,
    );
  }

  List<CatalogTermName> _catalogTermNames(Map<String, dynamic> raw) {
    final names = <CatalogTermName>[];
    final seen = <String>{};

    void add(String? locale, dynamic value) {
      if (value is String) {
        final displayValue = value.trim();
        if (displayValue.isEmpty || _isSearchSyntaxValue(displayValue)) return;
        final normalizedLocale = _catalogLocale(locale);
        final key = '$normalizedLocale\u0000${displayValue.toLowerCase()}';
        if (seen.add(key)) {
          names.add(
            CatalogTermName(locale: normalizedLocale, value: displayValue),
          );
        }
        return;
      }
      if (value is List) {
        for (final item in value) {
          add(locale, item);
        }
        return;
      }
      if (value is Map) {
        final nestedLocale =
            value['locale'] ??
            value['language'] ??
            value['lang'] ??
            value['language_code'];
        if (nestedLocale != null) {
          add(
            nestedLocale.toString(),
            value['name'] ??
                value['label'] ??
                value['title'] ??
                value['value'] ??
                value['text'],
          );
          return;
        }
        for (final entry in value.entries) {
          final key = entry.key.toString();
          final entryValue = entry.value;
          if (_looksLikeLocale(key)) {
            add(key, entryValue);
          } else if (const {
            'name',
            'label',
            'title',
            'value',
            'text',
          }.contains(key.toLowerCase())) {
            add(locale, entryValue);
          }
        }
      }
    }

    for (final entry in raw.entries) {
      final key = entry.key.toLowerCase().replaceAll('-', '_');
      final value = entry.value;
      if (key == 'name') {
        add(_localeForPrimaryName(value), value);
      } else if (key == 'i18n' ||
          key == 'translations' ||
          key == 'localizations' ||
          key == 'names' ||
          key == 'aliases') {
        add(null, value);
      } else if (key.startsWith('name_')) {
        add(key.substring(5), value);
      } else if (const {
        'ja',
        'jp',
        'jpn',
        'en',
        'eng',
        'zh',
        'zh_cn',
        'zh_tw',
        'romaji',
        'romanization',
        'romanized',
      }.contains(key)) {
        add(key, value);
      } else if (key == 'english_name' ||
          key == 'japanese_name' ||
          key == 'chinese_name' ||
          key == 'romaji_name' ||
          key == 'romanized_name') {
        add(key.substring(0, key.indexOf('_')), value);
      }
    }
    return List.unmodifiable(names);
  }

  bool _isSearchSyntaxValue(String value) {
    const expression =
        r'^\$(?:(?:tagw?|circle|va|duration|rate|price|sell|age|lang)|'
        r'-(?:tagw?|duration|circle|va|age|lang)):[^$]+\$$';
    return RegExp(expression).hasMatch(value);
  }

  bool _looksLikeLocale(String value) => RegExp(
    r'^(?:ja|jp|jpn|en|eng|zh|romaji)(?:[-_][a-z0-9]+)*$',
    caseSensitive: false,
  ).hasMatch(value);

  String _catalogLocale(String? value) {
    final locale = value?.trim().replaceAll('_', '-').toLowerCase() ?? '';
    if (locale.isEmpty) return 'und';
    if (locale == 'jp' || locale == 'jpn' || locale.startsWith('ja-')) {
      return 'ja';
    }
    if (locale == 'ja') return 'ja';
    if (locale == 'en' || locale == 'eng' || locale.startsWith('en-')) {
      return 'en';
    }
    if (locale.startsWith('zh')) {
      return locale.contains('tw') ||
              locale.contains('hk') ||
              locale.contains('hant')
          ? 'zh-Hant'
          : 'zh-Hans';
    }
    if (locale == 'romanization' || locale == 'romanized') return 'romaji';
    if (locale == 'japanese') return 'ja';
    if (locale == 'english') return 'en';
    if (locale == 'chinese') return 'zh-Hans';
    return locale;
  }

  String _localeForPrimaryName(dynamic value) {
    if (value is! String) return 'und';
    if (RegExp(r'[\u3040-\u30ff]').hasMatch(value)) return 'ja';
    if (RegExp(r'[A-Za-z]').hasMatch(value) &&
        !RegExp(r'[\u3400-\u9fff]').hasMatch(value)) {
      return 'romaji';
    }
    return value.trim().isEmpty ? 'und' : 'ja';
  }

  AsmrOnePlaylist _playlist(Map<String, dynamic> raw) {
    final playlist = AsmrOnePlaylist.fromJson(raw);
    final coverUrl = _coverUrl({
      'mainCoverUrl': raw['mainCoverUrl'] ?? raw['main_cover_url'],
    });
    return AsmrOnePlaylist(
      id: playlist.id,
      name: playlist.name,
      description: playlist.description,
      privacy: playlist.privacy,
      locale: playlist.locale,
      worksCount: playlist.worksCount,
      latestWorkId: playlist.latestWorkId,
      mainCoverUrl: coverUrl,
      userName: playlist.userName,
      playbackCount: playlist.playbackCount,
      createdAt: playlist.createdAt,
      updatedAt: playlist.updatedAt,
    );
  }

  String? _coverUrl(Map<String, dynamic> raw, {List<String>? candidates}) {
    for (final key
        in candidates ??
            const [
              'mainCoverUrl',
              'main_cover_url',
              'main_cover_url_small',
              'main_cover_url_large',
              'coverUrl',
              'cover_url',
              'coverImageUrl',
              'cover_image_url',
              'cover',
              'coverImage',
              'cover_image',
              'smallCoverUrl',
              'small_cover_url',
              'largeCoverUrl',
              'large_cover_url',
              'thumbnailUrl',
              'thumbnail_url',
              'thumbnail',
              'image',
              'jacketUrl',
              'jacket_url',
            ]) {
      final candidate = raw[key];
      if (candidate == null) continue;
      final value = _string(_urlValue(candidate));
      if (value == null) continue;
      final uri = Uri.tryParse(value);
      if (uri == null) continue;
      if (uri.hasScheme) return uri.toString();
      if (value.startsWith('//')) return Uri.parse('https:$value').toString();
      return baseUri.resolveUri(uri).toString();
    }
    return null;
  }

  dynamic _urlValue(dynamic value) {
    if (value is Map) {
      return value['url'] ?? value['src'] ?? value['path'] ?? value['original'];
    }
    if (value is List) return value.isEmpty ? null : _urlValue(value.first);
    return value;
  }

  List<String> _tags(dynamic value) {
    if (value is String) return _splitTags(value);
    if (value is! List) return const [];
    return value.expand((item) {
      if (item is String) return _splitTags(item);
      if (item is Map) {
        final label =
            item['name'] ??
            item['tag'] ??
            item['label'] ??
            item['title'] ??
            item['value'];
        if (label is String) return _splitTags(label);
        if (label is Map) {
          final nested =
              label['name'] ??
              label['label'] ??
              label['title'] ??
              label['value'];
          if (nested is String) return _splitTags(nested);
        }
      }
      return const <String>[];
    }).toList();
  }

  List<String> _splitTags(String value) => value
      .split(RegExp(r'[,;|，、]'))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toList();

  Duration? _durationFromRaw(Map<String, dynamic> raw) {
    for (final key in [
      'durationMs',
      'durationMillis',
      'duration_millis',
      'duration_ms',
      'durationMilliseconds',
      'duration_milliseconds',
      'durationInMilliseconds',
      'duration_in_milliseconds',
      'durationInMs',
      'duration_in_ms',
    ]) {
      if (raw[key] != null) {
        final duration = _duration(raw[key], milliseconds: true);
        if (duration != null) return duration;
      }
    }
    for (final key in [
      'durationSeconds',
      'duration_seconds',
      'durationInSeconds',
      'duration_in_seconds',
    ]) {
      if (raw[key] != null) {
        final duration = _duration(raw[key]);
        if (duration != null) return duration;
      }
    }
    final duration = _duration(raw['duration']);
    if (duration != null) return duration;
    final memo = raw['memo'];
    if (memo is Map) {
      return _duration(memo['totalDuration'] ?? memo['total_duration']);
    }
    return null;
  }

  Duration? _duration(dynamic value, {bool milliseconds = false}) {
    if (value is Map) {
      final unit = '${value['unit'] ?? ''}'.toLowerCase();
      final amount =
          value['value'] ??
          value['duration'] ??
          value['seconds'] ??
          value['milliseconds'] ??
          value['ms'];
      if (amount is num && !milliseconds) {
        if (unit.startsWith('hour') || unit == 'h') {
          return amount <= 0
              ? null
              : Duration(milliseconds: (amount * 3600000).round());
        }
        if (unit.startsWith('minute') || unit == 'min' || unit == 'm') {
          return amount <= 0
              ? null
              : Duration(milliseconds: (amount * 60000).round());
        }
      }
      final usesMilliseconds =
          milliseconds ||
          unit.startsWith('ms') ||
          unit.startsWith('millisecond') ||
          value.containsKey('milliseconds') ||
          value.containsKey('ms');
      return _duration(amount, milliseconds: usesMilliseconds);
    }
    if (value is num) {
      if (value <= 0) return null;
      return milliseconds
          ? Duration(milliseconds: value.round())
          : Duration(milliseconds: (value * 1000).round());
    }
    if (value is! String) return null;
    final text = value.trim();
    final clockParts = text.split(':');
    if (clockParts.length >= 2 &&
        clockParts.length <= 3 &&
        clockParts.every((part) => num.tryParse(part) != null)) {
      final seconds = num.parse(clockParts.last);
      final minutes = num.parse(clockParts[clockParts.length - 2]);
      final hours = clockParts.length == 3 ? num.parse(clockParts.first) : 0;
      if (hours <= 0 && minutes <= 0 && seconds <= 0) return null;
      return Duration(
        milliseconds: ((hours * 3600 + minutes * 60 + seconds) * 1000).round(),
      );
    }
    final match = RegExp(
      r'^([+-]?\d+(?:\.\d+)?)\s*(ms|msec|milliseconds?|s|sec|seconds?)?$',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return null;
    final amount = num.tryParse(match.group(1)!);
    if (amount == null || amount <= 0) return null;
    final suffix = match.group(2)?.toLowerCase();
    final usesMilliseconds =
        milliseconds ||
        suffix == 'ms' ||
        suffix == 'msec' ||
        suffix?.startsWith('millisecond') == true;
    return usesMilliseconds
        ? Duration(milliseconds: amount.round())
        : Duration(milliseconds: (amount * 1000).round());
  }

  int? _fileSizeBytes(Map<String, dynamic> raw) {
    for (final key in [
      'fileSizeBytes',
      'file_size_bytes',
      'fileSizeInBytes',
      'file_size_in_bytes',
      'filesizeBytes',
      'sizeBytes',
      'size_bytes',
      'byteSize',
      'byte_size',
      'filesize',
      'fileSize',
      'file_size',
      'size',
      'bytes',
    ]) {
      final value = raw[key];
      if (value == null) continue;
      if (value is num) return value.round();
      final text = value.toString().trim().replaceAll(',', '');
      final match = RegExp(
        r'^(\d+(?:\.\d+)?)\s*(bytes?|b|kb|kib|mb|mib|gb|gib)?$',
        caseSensitive: false,
      ).firstMatch(text);
      if (match == null) continue;
      final amount = double.tryParse(match.group(1)!);
      if (amount == null) continue;
      final unit = match.group(2)?.toLowerCase();
      final multiplier = switch (unit) {
        'kb' || 'kib' => 1024,
        'mb' || 'mib' => 1024 * 1024,
        'gb' || 'gib' => 1024 * 1024 * 1024,
        _ => 1,
      };
      return (amount * multiplier).round();
    }
    return null;
  }

  Map<String, String> _headers(String? token) => {
    if (token != null && token.isNotEmpty) 'authorization': 'Bearer $token',
    'accept': 'application/json',
  };

  Uri _endpoint(String path) {
    final base = baseUri.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  Map<String, dynamic> _success(http.Response response) {
    _ensureSuccess(response);
    final decoded = _decode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('ASMR.ONE response must be an object');
    }
    return decoded;
  }

  void _ensureSuccess(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AsmrOneHttpException(response.statusCode, response.request?.url);
    }
  }

  dynamic _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      rethrow;
    } catch (error) {
      throw FormatException('Invalid ASMR.ONE JSON: $error');
    }
  }

  String? _string(dynamic value) => value == null
      ? null
      : value.toString().trim().isEmpty
      ? null
      : value.toString();
  int? _int(dynamic value) =>
      value is num ? value.toInt() : int.tryParse('$value');

  static const _supportedServers = asmrOneApiHosts;
}

class AsmrOneHttpException implements Exception {
  const AsmrOneHttpException(this.statusCode, this.uri);
  final int statusCode;
  final Uri? uri;
  @override
  String toString() => 'ASMR.ONE request failed with HTTP $statusCode';
}
