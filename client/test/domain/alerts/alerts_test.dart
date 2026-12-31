import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/alerts/alerts.dart';

class _Phone implements AlertPhone {
  bool works = true;
  bool allowed = false;
  bool answer = true;
  bool offline = false;
  List<AlertType> quietExcept = const [];
  final calls = <String>[];

  @override
  Future<bool> supported() async => works;
  @override
  Future<bool> permitted() async => allowed;
  @override
  Future<bool> ask() async => allowed = allowed || answer;
  @override
  Future<void> openSettings() async {}
  @override
  Future<void> allow(List<AlertType> types) async => quietExcept = types;
  @override
  Future<String> register() async {
    calls.add('register');
    if (offline) throw StateError('offline');
    return 'addr';
  }

  @override
  Future<void> unregister() async {
    calls.add('unregister');
    if (offline) throw StateError('offline');
  }
}

class _Server implements AlertServer {
  bool offline = false;
  List<AlertType>? holds;
  int puts = 0;

  @override
  Future<void> register(String address, List<AlertType> types) async {
    if (offline) throw StateError('offline');
    puts++;
    holds = types;
  }

  @override
  Future<void> unregister() async {
    if (offline) throw StateError('offline');
    holds = null;
  }
}

class _Choices implements AlertChoices {
  @override
  bool on = false;
  @override
  List<AlertType> types = const [];
  @override
  bool registered = false;

  @override
  Future<void> save({required bool on, required List<AlertType> types}) async {
    this.on = on;
    this.types = types;
  }

  @override
  Future<void> saveRegistered(bool registered) async =>
      this.registered = registered;
}

void main() {
  late _Phone phone;
  late _Server server;
  late _Choices choices;
  Alerts launch() => Alerts(phone: phone, server: server, choices: choices);

  setUp(() {
    phone = _Phone();
    server = _Server();
    choices = _Choices();
  });

  test('nothing reaches Firebase or the server before opting in', () async {
    await launch().check(again: true);
    expect(phone.calls, isEmpty);
    expect(server.puts, 0);
  });

  test('turning on sends the usual types, joins and leaves stay off', () async {
    final alerts = launch();
    await alerts.look();
    expect(await alerts.turn(true), isTrue);
    expect(alerts.state.on, isTrue);
    expect(server.holds, Alerts.usual);
    expect(server.holds, isNot(contains(AlertType.members)));
  });

  test('a refused permission turns on once the phone allows it', () async {
    phone.answer = false;
    final alerts = launch();
    await alerts.turn(true);
    expect(alerts.state.access, AlertAccess.refused);
    expect(phone.calls, isEmpty);
    expect(choices.on, isFalse);

    phone.allowed = true;
    await alerts.look();
    expect(alerts.state.on, isTrue);
    expect(server.holds, isNotNull);
  });

  test('turning on offline goes back to off and says so', () async {
    server.offline = true;
    final alerts = launch();
    expect(await alerts.turn(true), isFalse);
    expect(alerts.state.on, isFalse);
    expect(phone.quietExcept, isEmpty);
  });

  test('turning off holds offline and is finished after a restart', () async {
    final alerts = launch();
    await alerts.turn(true);
    phone.offline = server.offline = true;
    expect(await alerts.turn(false), isTrue);
    expect(phone.quietExcept, isEmpty);
    expect(server.holds, isNotNull);

    phone.offline = server.offline = false;
    await launch().check();
    expect(server.holds, isNull);
    expect(choices.registered, isFalse);
  });

  test('one type off is quiet at once, the last one ends it all', () async {
    final alerts = launch();
    await alerts.turn(true);
    server.offline = true;
    await alerts.setType(AlertType.photos, false);
    expect(phone.quietExcept, isNot(contains(AlertType.photos)));
    server.offline = false;
    for (final t in [
      AlertType.requests,
      AlertType.albums,
      AlertType.interactions
    ]) {
      await alerts.setType(t, false);
    }
    expect(alerts.state.on, isFalse);
    expect(alerts.state.types, Alerts.usual);
    expect(server.holds, isNull);
  });

  test('a type that could not be added goes back to off', () async {
    final alerts = launch();
    await alerts.turn(true);
    server.offline = true;
    expect(await alerts.setType(AlertType.members, true), isFalse);
    expect(alerts.state.types, isNot(contains(AlertType.members)));
  });

  test('a new session registers again, coming back to the app does not',
      () async {
    final alerts = launch();
    await alerts.turn(true);
    await alerts.check();
    expect(server.puts, 1);
    await alerts.check(again: true);
    expect(server.puts, 2);
  });

  test('permission taken away in settings ends the registration', () async {
    final alerts = launch();
    await alerts.turn(true);
    phone.allowed = false;
    await alerts.check();
    expect(alerts.state.access, AlertAccess.refused);
    expect(server.holds, isNull);
  });

  test('a wipe never fails and stops later sends', () async {
    final alerts = launch();
    await alerts.turn(true);
    phone.offline = true;
    await alerts.stop();
    expect(phone.quietExcept, isEmpty);
    await alerts.check(again: true);
    expect(server.puts, 1);
  });
}
