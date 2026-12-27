// Remembers what the server last said so a page opens on it at once, asking
// again when the stamp moved or after 10 mins
class LastAnswer<T extends Object> {
  static const _stale = Duration(minutes: 10);

  String? _user;
  T? _value;
  Object? _stamp;
  DateTime? _at;
  ({Object? stamp, Future<T> answer})? _asking;
  // Moves on every change here, so a slower older fetch cannot land over it
  int _turn = 0;

  void _own(String? user) {
    if (user == _user) return;
    _user = user;
    drop();
  }

  T? peek(String? user) {
    _own(user);
    return _value;
  }

  bool isCurrent(String? user, Object? stamp) {
    _own(user);
    final at = _at;
    return _value != null &&
        at != null &&
        stamp == _stamp &&
        DateTime.now().difference(at) < _stale;
  }

  Future<T> ask(String? user, Object? stamp, Future<T> Function() fetch) async {
    if (isCurrent(user, stamp)) return _value!;
    final asking = _asking;
    if (asking != null && asking.stamp == stamp) return asking.answer;
    final turn = ++_turn;
    final answer = fetch();
    _asking = (stamp: stamp, answer: answer);
    try {
      final value = await answer;
      if (turn == _turn) keep(user, stamp, value);
      return value;
    } finally {
      if (turn == _turn) _asking = null;
    }
  }

  void keep(String? user, Object? stamp, T value) {
    _own(user);
    _supersede();
    _value = value;
    _stamp = stamp;
    _at = DateTime.now();
  }

  // Still shown, but the next ask goes to the server and joins no fetch that
  // began before this
  void expire() {
    _supersede();
    _at = null;
  }

  void edit(T Function(T held) change) {
    _supersede();
    final held = _value;
    if (held != null) _value = change(held);
  }

  void drop() {
    expire();
    _value = null;
  }

  void _supersede() {
    _turn++;
    _asking = null;
  }
}
