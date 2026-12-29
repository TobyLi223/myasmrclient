import '../../domain/japanese_asmr_entry.dart';

final _digits = RegExp(r'^[0-9]+$');
final _pageNumber = RegExp(r'^[1-9][0-9]*$');
final _unsafeSlug = RegExp(r'[/\\%?#\s\x00-\x1f\x7f]');

/// The query contract understood by Japanese ASMR archive pages.
///
/// WordPress accepts several other query parameters, but those are not part of
/// the public archive contract used by this client. Keeping the parser here
/// also prevents a taxonomy link or a pagination link from becoming an
/// arbitrary request sink.
class JapaneseAsmrArchiveQuery {
  const JapaneseAsmrArchiveQuery({
    this.search,
    this.orderBy,
    this.order,
    this.date,
  });

  final String? search;
  final String? orderBy;
  final String? order;
  final String? date;

  bool get isEmpty =>
      search == null && orderBy == null && order == null && date == null;

  Map<String, String> get queryParameters => {
    's': ?search,
    'orderby': ?orderBy,
    'order': ?order,
    'date': ?date,
  };

  /// Parses the complete query string, returning null for unsupported input.
  ///
  /// A blank `s` is intentional: it is the site's canonical empty-search URL.
  /// All other accepted parameters must have a non-empty, enumerated value.
  static JapaneseAsmrArchiveQuery? tryParse(Uri uri) {
    if (!uri.hasQuery) return const JapaneseAsmrArchiveQuery();
    if (uri.query.isEmpty) return null;
    late final Map<String, List<String>> query;
    try {
      query = uri.queryParametersAll;
    } on FormatException {
      return null;
    }
    if (query.keys.any((key) => !_allowedKeys.contains(key))) return null;
    if (query.values.any((values) => values.length != 1)) return null;

    final search = _single(query, 's');
    final orderBy = _single(query, 'orderby');
    final order = _single(query, 'order');
    final date = _single(query, 'date');
    if (orderBy != null && !_orderByValues.contains(orderBy)) return null;
    if (order != null && !_orderValues.contains(order)) return null;
    if (date != null && !_dateValues.contains(date)) return null;
    if ((query.containsKey('orderby') && orderBy!.isEmpty) ||
        (query.containsKey('order') && order!.isEmpty) ||
        (query.containsKey('date') && date!.isEmpty)) {
      return null;
    }
    return JapaneseAsmrArchiveQuery(
      search: search,
      orderBy: orderBy,
      order: order,
      date: date,
    );
  }

  static String? _single(Map<String, List<String>> query, String key) =>
      query[key]?.single;

  static const _allowedKeys = {'s', 'orderby', 'order', 'date'};
  static const _orderByValues = {
    'date',
    'title',
    'post_views',
    'comment_count',
    'rand',
  };
  static const _orderValues = {'asc', 'desc'};
  static const _dateValues = {
    'recent',
    'week',
    '2_weeks',
    'month',
    '6_months',
    'year',
  };
}

bool isJapaneseAsmrPublicPageUri(Uri uri) {
  if (isJapaneseAsmrArchiveUri(uri) || japaneseAsmrPostId(uri) != null) {
    return true;
  }
  final path = _sitePath(uri);
  return !uri.hasQuery &&
      path != null &&
      path.length == 1 &&
      const {'tags', 'cv', 'circles'}.contains(path.single);
}

bool isJapaneseAsmrArchiveUri(Uri uri) {
  final path = _sitePath(uri);
  if (path == null) return false;
  if (JapaneseAsmrArchiveQuery.tryParse(uri) == null) return false;
  final archive = _archiveBase(path);
  if (archive.isEmpty) return true;
  if (archive.length < 2) return false;
  return switch (archive.first) {
    'tag' => archive.length == 2 && _validSlug(archive[1]),
    'category' => archive.skip(1).every(_validSlug),
    _ => false,
  };
}

Uri? japaneseAsmrNextArchivePage(Uri current, Uri? next) {
  if (next == null ||
      !isJapaneseAsmrArchiveUri(current) ||
      !isJapaneseAsmrArchiveUri(next)) {
    return null;
  }
  final from = _sitePath(current)!;
  final to = _sitePath(next)!;
  final page = _archivePageNumber(to);
  if (page == null ||
      page <= (_archivePageNumber(from) ?? 1) ||
      _archiveBase(from).join('/') != _archiveBase(to).join('/')) {
    return null;
  }
  final query = current.queryParameters;
  final nextQuery = next.queryParameters;
  if (nextQuery.entries.any((entry) => query[entry.key] != entry.value)) {
    return null;
  }
  // Some pagination links omit query arguments. Keep the active archive
  // parameters rather than silently appending results from an unfiltered page.
  return nextQuery.length == query.length
      ? next
      : next.replace(queryParameters: query);
}

List<String> _archiveBase(List<String> path) =>
    _hasPageSuffix(path) ? path.sublist(0, path.length - 2) : path;

int? _archivePageNumber(List<String> path) =>
    _hasPageSuffix(path) ? int.tryParse(path.last) : null;

bool _hasPageSuffix(List<String> path) =>
    path.length >= 2 &&
    path[path.length - 2] == 'page' &&
    _pageNumber.hasMatch(path.last);

String? japaneseAsmrPostId(Uri? uri) {
  if (uri == null || uri.hasQuery) return null;
  final path = _sitePath(uri);
  return path != null && path.length == 1 && _digits.hasMatch(path.single)
      ? path.single
      : null;
}

String? japaneseAsmrTaxonomySlug(Uri? uri, String taxonomy) {
  if (uri == null || uri.hasQuery) return null;
  final path = _sitePath(uri);
  if (path == null ||
      path.length < 2 ||
      path.first != taxonomy ||
      (taxonomy == 'tag' && path.length != 2) ||
      !path.skip(1).every(_validSlug)) {
    return null;
  }
  return path.skip(1).join('/');
}

List<String>? _sitePath(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.host != japaneseAsmrHomeUri.host ||
      uri.port != japaneseAsmrHomeUri.port ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    return null;
  }
  try {
    final path = uri.pathSegments;
    if (path.isNotEmpty && path.last.isEmpty) {
      return path.sublist(0, path.length - 1);
    }
    return path;
  } on FormatException {
    return null;
  }
}

bool _validSlug(String value) =>
    value.isNotEmpty &&
    value != '.' &&
    value != '..' &&
    !_unsafeSlug.hasMatch(value);
