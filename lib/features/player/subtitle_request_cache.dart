class SubtitleRequestCache<T> {
  final Map<String, Future<T>> _requests = {};

  Future<T> load(String key, Future<T> Function() request) {
    final cached = _requests[key];
    if (cached != null) return cached;

    late final Future<T> pending;
    pending = _loadAndEvictOnFailure(key, request, () {
      if (identical(_requests[key], pending)) _requests.remove(key);
    });
    _requests[key] = pending;
    return pending;
  }

  void clear() => _requests.clear();

  Future<T> _loadAndEvictOnFailure(
    String key,
    Future<T> Function() request,
    void Function() evict,
  ) async {
    try {
      return await request();
    } catch (_) {
      evict();
      rethrow;
    }
  }
}
