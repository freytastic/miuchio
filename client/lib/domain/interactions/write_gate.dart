// Store writes under way. A wipe waits for these and never for the network
class WriteGate {
  final Set<Future<void>> _writes = {};

  Future<T> run<T>(Future<T> write) async {
    final settled = write.then<void>((_) {}, onError: (_) {});
    _writes.add(settled);
    try {
      return await write;
    } finally {
      _writes.remove(settled);
    }
  }

  Future<void> settled() => Future.wait(_writes.toList());
}

// Runs the work of each key in the order it was asked for
class Turns {
  final Map<String, Future<void>> _last = {};

  Future<T> run<T>(String key, Future<T> Function() work) {
    final result = (_last[key] ?? Future<void>.value()).then((_) => work());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _last[key] = tail;
    tail.then((_) {
      if (identical(_last[key], tail)) _last.remove(key);
    });
    return result;
  }
}
