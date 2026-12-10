import 'dart:async';

// One boundary around every change that lands in the key backup. A snapshot
// waits for running changes to finish and holds off new ones while it reads,
// so it never holds half of a change. A generation check alone cannot see a
// change that is halfway through

// Changes must not nest: a snapshot waiting between them would never drain
class BackupMutations {
  int _generation = 0;
  int _running = 0;
  Completer<void>? _drained;
  Completer<void>? _reading;
  Future<void> Function()? _publishGate;
  final StreamController<void> _changed = StreamController<void>.broadcast();

  int get generation => _generation;

  Stream<void> get changed => _changed.stream;

  Future<T> run<T>(Future<T> Function() fn) async {
    while (_reading != null) {
      await _reading!.future;
    }
    _running++;
    try {
      return await fn();
    } finally {
      _running--;
      _bump();
      if (_running == 0) {
        _drained?.complete();
        _drained = null;
      }
    }
  }

  // For a change that completes without an await, so it cannot be split
  void touch() => _bump();

  // generation is the one the snapshot reflects at least
  Future<({int generation, T value})> snapshot<T>(
      Future<T> Function() read) async {
    while (_reading != null) {
      await _reading!.future;
    }
    final reading = _reading = Completer<void>();
    try {
      while (_running > 0) {
        await (_drained ??= Completer<void>()).future;
      }
      final generation = _generation;
      return (generation: generation, value: await read());
    } finally {
      _reading = null;
      reading.complete();
    }
  }

  // Prekeys are published only after an upload holding them succeeded
  void bindPublishGate(Future<void> Function() gate) => _publishGate = gate;

  Future<void> beforePublish() => _publishGate?.call() ?? Future.value();

  void _bump() {
    _generation++;
    _changed.add(null);
  }
}
