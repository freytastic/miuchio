import 'dart:async';

// Key work that can start before the account gate admits this phone. A
// restore holds it while the key stores are replaced. Work refused during a
// hold runs again on the next connect or launch
class RestoreHold {
  final Future<void> Function() _stopRealtime;
  final Set<Future<void>> _running = {};
  bool _held = false;

  RestoreHold({required Future<void> Function() stopRealtime})
      : _stopRealtime = stopRealtime;

  void run(Future<void> Function() work) {
    if (_held) return;
    late final Future<void> done;
    done = Future.sync(work)
        .catchError((_) {})
        .whenComplete(() => _running.remove(done));
    _running.add(done);
  }

  // Returns once realtime is down and nothing started before is still running
  Future<void> hold() async {
    _held = true;
    await _stopRealtime();
    while (_running.isNotEmpty) {
      await Future.wait(_running.toList());
    }
  }

  void release() => _held = false;
}
