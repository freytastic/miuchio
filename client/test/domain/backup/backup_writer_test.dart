import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_mutations.dart';
import 'package:miuchio/e2ee/identity.dart';

const _userId = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
final _code = RecoveryCode.generate();

// The bundle carries the phone's current value in spk_ts so a test can see
// which state an upload held
BackupBundle _bundle(int value) => BackupBundle(
      userId: _userId,
      ik: Uint8List(32),
      lk: Uint8List(32),
      spks: {SpkSlot.current: Uint8List(32)},
      spkTs: value,
      spkConflictTs: null,
      opks: const {},
      identityPublished: true,
      initialOpksPublished: true,
      albumKeys: const [],
      trust: const BackupTrust(
          pins: {}, verified: {}, signers: {}, creating: [], authority: {}),
    );

class _Remote implements BackupRemote {
  final List<Completer<int>> calls = [];
  final List<int> uploaded = [];

  @override
  Future<int> put({required int expectedVersion, required Uint8List blob}) {
    final c = Completer<int>();
    calls.add(c);
    return c.future.then((v) async {
      final bundle = BackupBundle.decode(
          await openBackup(
              key: await RecoveryCode.fromBytes(_code.bytes).backupKey(),
              userId: uuidToBytes(_userId)!,
              wire: blob),
          userId: _userId);
      uploaded.add(bundle.spkTs!);
      return v;
    });
  }
}

class _Local implements BackupLocal {
  int? stored;
  BackupAttention? attentionSaved;
  // Held open to keep the writer loading
  Future<void> loading = Future.value();
  _Local(this.stored);

  @override
  Future<int?> version() async {
    await loading;
    return stored;
  }

  @override
  Future<void> saveVersion(int version) async => stored = version;
  @override
  Future<BackupAttention?> attention() async => attentionSaved;
  @override
  Future<void> saveAttention(BackupAttention? a) async => attentionSaved = a;
  @override
  Future<T> useCode<T>(Future<T> Function(RecoveryCode code) fn) =>
      fn(RecoveryCode.fromBytes(_code.bytes));
}

void main() {
  late BackupMutations mutations;
  late _Remote remote;
  late int value;
  var reads = 0;

  BackupWriter writer(_Local local,
          {Duration retry = const Duration(hours: 1),
          bool failFirstRead = false}) =>
      BackupWriter(
        mutations: mutations,
        read: (_) async {
          reads++;
          if (failFirstRead && reads == 1) throw StateError('key store busy');
          return _bundle(value);
        },
        remote: remote,
        local: local,
        debounce: const Duration(hours: 1),
        retryDelays: [retry, retry, retry],
      );

  Future<BackupWriter> admitted(_Local local) async {
    final w = writer(local);
    await w.start();
    w.admit(_userId);
    return w;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    mutations = BackupMutations();
    remote = _Remote();
    value = 0;
    reads = 0;
  });

  test('a snapshot never holds half of a change in progress', () async {
    var a = 0, b = 0;
    final halfway = Completer<void>();
    final change = mutations.run(() async {
      a = 1;
      await halfway.future;
      b = 1;
    });
    final snap = mutations.snapshot(() async => (a, b));
    await settle();
    halfway.complete();
    await change;
    expect((await snap).value, (1, 1));

    // A change starting during a read waits for it
    final reading = Completer<void>();
    final slow = mutations.snapshot(() async {
      await reading.future;
      return (a, b);
    });
    await settle();
    final waiting = mutations.run(() async => a = 2);
    await settle();
    expect(a, 1);
    reading.complete();
    expect((await slow).value, (1, 1));
    await waiting;
    expect(a, 2);
  });

  test('flushNow waits for an upload that started after the change', () async {
    final w = await admitted(_Local(4));

    final first = w.flushNow();
    await settle();
    expect(remote.calls, hasLength(1));

    await mutations.run(() async => value = 1);
    var secondDone = false;
    final second = w.flushNow().then((_) => secondDone = true);
    remote.calls[0].complete(5);
    await first;
    await settle();
    expect(secondDone, isFalse, reason: 'the first upload predates the change');

    expect(remote.calls, hasLength(2));
    remote.calls[1].complete(6);
    await second;
    expect(remote.uploaded, [0, 1]);
    expect(w.status, BackupStatus.upToDate);
  });

  test('a conflict stops uploads and blocks publishing', () async {
    final local = _Local(4);
    final w = await admitted(local);

    final flush = w.flushNow();
    await settle();
    remote.calls.single.completeError(const BackupConflict());
    await expectLater(flush, throwsA(isA<BackupConflict>()));

    expect(w.status, BackupStatus.attention);
    expect(local.attentionSaved, BackupAttention.conflict);
    expect(local.stored, 4);
    await mutations.run(() async => value = 1);
    await expectLater(w.flushNow(), throwsA(isA<BackupBlocked>()));
    expect(remote.calls, hasLength(1));
  });

  test('a restart keeps a conflict and uploads nothing', () async {
    final local = _Local(4)..attentionSaved = BackupAttention.conflict;
    final w = await admitted(local);
    await expectLater(w.flushNow(), throwsA(isA<BackupBlocked>()));
    expect(remote.calls, isEmpty);
  });

  test('nothing uploads until the account gate accepts the keys', () async {
    final w = writer(_Local(4));
    await w.start();
    await mutations.run(() async => value = 1);
    await expectLater(mutations.beforePublish(), throwsA(isA<BackupPaused>()));
    expect(reads, 0);

    w.admit(_userId);
    final flush = w.flushNow();
    await settle();
    remote.calls.single.complete(5);
    await flush;
    expect(remote.uploaded, [1]);
  });

  test('publishing waits for backup state to load', () async {
    final local = _Local(4);
    final loaded = Completer<void>();
    local.loading = loaded.future;
    final w = writer(local);
    unawaited(w.start());
    w.admit(_userId);

    var published = false;
    final publish = mutations.beforePublish().then((_) => published = true);
    await settle();
    expect(remote.calls, isEmpty);
    loaded.complete();
    await settle();
    expect(published, isFalse);
    remote.calls.single.complete(5);
    await publish;
  });

  test('an admission during loading still uploads once loaded', () async {
    final local = _Local(4);
    final loaded = Completer<void>();
    local.loading = loaded.future;
    final w = BackupWriter(
      mutations: mutations,
      read: (_) async => _bundle(value),
      remote: remote,
      local: local,
      debounce: const Duration(milliseconds: 10),
    );
    final starting = w.start();
    w.admit(_userId);
    loaded.complete();
    await starting;

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(remote.calls, hasLength(1));
    remote.calls.single.complete(5);
    await settle();
    expect(w.status, BackupStatus.upToDate);
  });

  test('a failed load refuses publishing', () async {
    final local = _Local(4)..loading = Future.error(StateError('locked'));
    final w = writer(local);
    await expectLater(w.start(), throwsStateError);
    await expectLater(mutations.beforePublish(), throwsStateError);
  });

  test('a response arriving after stop persists nothing', () async {
    final local = _Local(4);
    final w = await admitted(local);
    // Waiting publishes are refused once the wipe begins
    final flush = expectLater(w.flushNow(), throwsA(isA<BackupPaused>()));
    await settle();

    var stopped = false;
    final stop = w.stop().then((_) => stopped = true);
    await settle();
    expect(stopped, isFalse, reason: 'stop drains the running upload');
    // The wipe clears storage while the response is still on its way
    local.stored = null;
    remote.calls.single.complete(5);
    await stop;
    await flush;

    expect(local.stored, isNull);
    expect(local.attentionSaved, isNull);
    await expectLater(w.flushNow(), throwsA(isA<BackupPaused>()));
    expect(remote.calls, hasLength(1));
  });

  test('a failed snapshot is retried', () async {
    final w = writer(_Local(4),
        retry: const Duration(milliseconds: 10), failFirstRead: true);
    await w.start();
    w.admit(_userId);
    await expectLater(w.flushNow(), throwsStateError);
    expect(w.status, BackupStatus.waiting);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    remote.calls.single.complete(5);
    await settle();
    expect(w.status, BackupStatus.upToDate);
  });

  test('off does nothing', () async {
    final w = await admitted(_Local(null));
    await mutations.run(() async => value = 1);
    await w.flushNow();
    expect(reads, 0);
    expect(remote.calls, isEmpty);
    expect(w.status, BackupStatus.off);
  });
}
