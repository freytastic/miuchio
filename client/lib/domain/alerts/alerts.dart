import 'dart:async';

// Names match server/internal/push/push.go and Alerts.kt
enum AlertType { interactions, photos, albums, requests, members }

enum AlertAccess {
  // Not turned on yet
  ask,
  allowed,
  // Off in the phone's own settings
  refused,
  // No Google Play services, or a build without the Firebase values
  unavailable,
}

class AlertsState {
  final bool on;
  // In the order they were turned on
  final List<AlertType> types;
  final AlertAccess access;

  const AlertsState({
    required this.on,
    required this.types,
    required this.access,
  });
}

abstract class AlertPhone {
  Future<bool> supported();
  Future<bool> permitted();
  // Shows the phone's own qs when it still may
  Future<bool> ask();
  Future<void> openSettings();
  // Checked before an alert shows, so a type turned off is quiet at once,
  // even offline
  Future<void> allow(List<AlertType> types);
  // Returns the address the server sends to
  Future<String> register();
  Future<void> unregister();
}

abstract class AlertServer {
  Future<void> register(String address, List<AlertType> types);
  Future<void> unregister();
}

abstract class AlertChoices {
  bool get on;
  List<AlertType> get types;
  // True from the first registration until one is fully taken back
  bool get registered;
  Future<void> save({required bool on, required List<AlertType> types});
  Future<void> saveRegistered(bool registered);
}

// Keeps the phone and the server in step with what the person chose. Nothing
// reaches Firebase before they turn alerts on
class Alerts {
  static const List<AlertType> usual = [
    AlertType.requests,
    AlertType.albums,
    AlertType.photos,
    AlertType.interactions,
  ];

  final AlertPhone _phone;
  final AlertServer _server;
  final AlertChoices _choices;

  bool _on;
  List<AlertType> _types;
  bool _supported = true;
  bool _permitted = false;
  // Said no to the phone's qs and may still allow it in its settings
  bool _refused = false;
  bool _stopped = false;
  int _change = 0;
  List<AlertType> _sent = const [];
  Future<void> _queue = Future.value();
  final _changes = StreamController<AlertsState>.broadcast();

  Alerts({
    required AlertPhone phone,
    required AlertServer server,
    required AlertChoices choices,
  })  : _phone = phone,
        _server = server,
        _choices = choices,
        _on = choices.on,
        _types = choices.types.isEmpty ? usual : choices.types;

  Stream<AlertsState> get changes => _changes.stream;

  AlertsState get state => AlertsState(
        on: _active,
        types: _types,
        access: !_supported
            ? AlertAccess.unavailable
            : _permitted
                ? AlertAccess.allowed
                : _on || _refused
                    ? AlertAccess.refused
                    : AlertAccess.ask,
      );

  bool get _active => _on && _supported && _permitted;

  // Only reads the phone, so it is safe before sign in
  Future<void> look() async {
    _supported = await _phone.supported();
    _permitted = _supported && await _phone.permitted();
    _emit();
    if (_refused && _permitted) await turn(true);
  }

  // Runs once signed in. A new session starts without a registration, so a
  // new connection sends the same choice again
  Future<void> check({bool again = false}) async {
    await look();
    await _settle(again: again);
  }

  // False when it could not be saved and stays off
  Future<bool> turn(bool on) async {
    if (on) {
      _permitted = await _phone.ask();
      _refused = !_permitted;
      if (!_permitted) {
        _emit();
        return true;
      }
    }
    final change = await _choose(on, _types);
    if (await _settle() || !on) return true;
    if (change == _change) {
      await _choose(false, _types);
      unawaited(_settle());
    }
    return false;
  }

  // The last type turned off turns everything off
  Future<bool> setType(AlertType type, bool on) async {
    final was = _types;
    final types = [
      for (final t in was)
        if (t != type) t,
      if (on) type,
    ];
    final change =
        types.isEmpty ? await _choose(false, usual) : await _choose(_on, types);
    if (await _settle() || !on) return true;
    if (change == _change) {
      await _choose(_on, was);
      unawaited(_settle());
    }
    return false;
  }

  Future<void> openSettings() => _phone.openSettings();

  // The server's side goes with the session, so only the phone is told
  Future<void> stop() async {
    _stopped = true;
    if (!_choices.registered) return;
    try {
      await _phone.allow(const []);
      await _queue
          .then((_) => _phone.unregister())
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<int> _choose(bool on, List<AlertType> types) async {
    _on = on;
    _types = types;
    final change = ++_change;
    _emit();
    await _phone.allow(on ? types : const []);
    await _choices.save(on: on, types: types);
    return change;
  }

  // One at a time, each reading the choice as it is when its turn comes
  Future<bool> _settle({bool again = false}) {
    final done = Completer<bool>();
    _queue = _queue.then((_) async {
      try {
        if (!_stopped) await _send(again);
        done.complete(true);
      } catch (_) {
        done.complete(false);
      }
    });
    return done.future;
  }

  Future<void> _send(bool again) async {
    if (!_active) {
      _sent = const [];
      if (!_choices.registered) return;
      Object? failed;
      try {
        await _phone.unregister();
      } catch (e) {
        failed = e;
      }
      await _server.unregister();
      if (failed != null) throw failed;
      await _choices.saveRegistered(false);
      return;
    }
    final types = _types;
    if (!again && _sent.length == types.length && _sent.every(types.contains)) {
      return;
    }
    _sent = const [];
    await _choices.saveRegistered(true);
    await _server.register(await _phone.register(), types);
    _sent = types;
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(state);
  }
}
