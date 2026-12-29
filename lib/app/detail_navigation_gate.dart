/// Prevents duplicate detail pushes while the first route is still opening.
class DetailNavigationGate {
  static final shared = DetailNavigationGate();

  final Set<String> _inFlight = {};

  bool tryEnter(String key) {
    if (!_inFlight.add(key)) return false;
    return true;
  }

  void leave(String key) {
    _inFlight.remove(key);
  }
}
