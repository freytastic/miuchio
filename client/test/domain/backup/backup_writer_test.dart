import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_mutations.dart';
import 'package:miuchio/e2ee/identity.dart';

import 'memory_backup_local.dart';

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
  final List<int> expected = [];
  final List<int> deleted = [];
  Uint8List? lastBlob;
  // Codes a file may be locked with, and which one opened each upload
  final List<RecoveryCode> codes = [_code];
  final List<int> lockedWith = [];
  // The live file the server holds
  ({int version, Uint8List blob})? live;

  @override
  Future<({int version, Uint8List blob})?> fetch() async => live;

  @override
  Future<void> delete({required int expectedVersion}) async {
    deleted.add(expectedVersion);
    live = null;
  }

  @override
  Future<int> put({required int expectedVersion, required Uint8List blob}) {
    final c = Completer<int>();
    calls.add(c);
    expected.add(expectedVersion);
    lastBlob = blob;
    return c.future.then((v) async {
      for (var i = 0; i < codes.length; i++) {
        final Uint8List plain;
        try {
          plain = await openBackup(
              key: await RecoveryCode.fromBytes(codes[i].bytes).backupKey(),
              userId: uuidToBytes(_userId)!,
              wire: blob);
        } on BackupUnreadable {
          continue;
        }
        uploaded.add(BackupBundle.decode(plain, userId: _userId).spkTs!);
        lockedWith.add(i);
        return v;
      }
      throw StateError('no code opens the upload');
    });
  }
}

void main() {
  late BackupMutations mutations;
  late _Remote remote;
  late int value;
  var reads = 0;

  BackupWriter writer(MemoryBackupLocal local,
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

  Future<BackupWriter> admitted(MemoryBackupLocal local) async {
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
    final w = await admitted(MemoryBackupLocal(4, code: _code.bytes));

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
    final local = MemoryBackupLocal(4, code: _code.bytes);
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
    final local = MemoryBackupLocal(4, code: _code.bytes)
      ..attentionSaved = BackupAttention.conflict;
    final w = await admitted(local);
    await expectLater(w.flushNow(), throwsA(isA<BackupBlocked>()));
    expect(remote.calls, isEmpty);
  });

  test('nothing uploads until the account gate accepts the keys', () async {
    final w = writer(MemoryBackupLocal(4, code: _code.bytes));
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
    final local = MemoryBackupLocal(4, code: _code.bytes);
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
    final local = MemoryBackupLocal(4, code: _code.bytes);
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
    final local = MemoryBackupLocal(4, code: _code.bytes)
      ..loading = Future.error(StateError('locked'));
    final w = writer(local);
    await expectLater(w.start(), throwsStateError);
    await expectLater(mutations.beforePublish(), throwsStateError);
  });

  test('a response arriving after stop persists nothing', () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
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
    final w = writer(MemoryBackupLocal(4, code: _code.bytes),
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

  test('turning on replaces a live file and confirms the first upload',
      () async {
    remote.live = (version: 7, blob: Uint8List(1));
    final local = MemoryBackupLocal(null);
    final w = await admitted(local);

    final on = w.enable(RecoveryCode.fromBytes(_code.bytes));
    await settle();
    remote.calls.single.completeError(const BackupConflict());
    await settle();
    expect(remote.calls, hasLength(2));
    remote.calls.last.complete(8);
    await on;

    expect(remote.expected, [0, 7]);
    expect(local.stored, 8);
    expect(local.code, _code.bytes);
    expect(w.status, BackupStatus.upToDate);
  });

  test('a caller zeroing its code while turning on saves the real code',
      () async {
    final local = MemoryBackupLocal(null);
    final saving = Completer<void>();
    local.saving = saving.future;
    final w = await admitted(local);

    final screen = RecoveryCode.fromBytes(_code.bytes);
    final on = w.enable(screen);
    await settle();
    // The setup screen is left mid save and disposes its copy
    screen.zero();
    saving.complete();
    await settle();
    remote.calls.single.complete(1);
    await on;

    expect(local.code, _code.bytes);
    expect(remote.uploaded, [0], reason: 'sealed under the real code');
  });

  test('a lost first answer keeps backup on and settles on the next upload',
      () async {
    final local = MemoryBackupLocal(null);
    final w = await admitted(local);
    final on = w.enable(RecoveryCode.fromBytes(_code.bytes));
    await settle();
    remote.live = (version: 1, blob: remote.lastBlob!);
    remote.calls.single.completeError(StateError('connection reset'));
    await expectLater(on, throwsStateError);

    expect(w.status, isNot(BackupStatus.off));
    expect(local.code, _code.bytes);
    expect(local.stored, 0);

    // A restart picks up from what was persisted
    final again = await admitted(local);
    await mutations.run(() async => value = 1);
    final flush = again.flushNow();
    await settle();
    remote.calls.last.complete(2);
    await flush;
    expect(remote.expected, [0, 1]);
    expect(local.stored, 2);
    expect(local.attentionSaved, isNull);
  });

  test('a first file the server refuses turns backup back off', () async {
    final local = MemoryBackupLocal(null);
    final w = await admitted(local);
    final on = w.enable(RecoveryCode.fromBytes(_code.bytes));
    await settle();
    remote.calls.single.completeError(const BackupTooLarge());
    await expectLater(on, throwsA(isA<BackupTooLarge>()));

    expect(w.status, BackupStatus.off);
    expect(local.code, isNull);
    expect(local.stored, isNull);
    expect(local.attentionSaved, isNull);
  });

  test('a lost answer is taken as this phone\'s own file, not a conflict',
      () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
    final w = await admitted(local);
    final first = w.flushNow();
    await settle();
    // The server stores the file but the answer never arrives
    remote.live = (version: 5, blob: remote.lastBlob!);
    remote.calls.single.completeError(StateError('connection reset'));
    await expectLater(first, throwsStateError);

    await mutations.run(() async => value = 1);
    final second = w.flushNow();
    await settle();
    remote.calls.last.complete(6);
    await second;
    expect(remote.expected, [4, 5]);
    expect(local.stored, 6);
    expect(local.attentionSaved, isNull);
  });

  test('a new code locks the next file and becomes current once it is saved',
      () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
    final w = await admitted(local);
    final fresh = RecoveryCode.generate();
    remote.codes.add(fresh);

    // An upload locked with the old code is already on its way
    final early = w.flushNow();
    await settle();
    final change = w.changeCode(RecoveryCode.fromBytes(fresh.bytes));
    await settle();
    remote.calls.single.complete(5);
    await early;
    await pumpEventQueue();
    expect(local.code, _code.bytes, reason: 'the old file does not count');
    expect(remote.calls, hasLength(2));

    remote.calls.last.complete(6);
    await change;
    expect(remote.lockedWith, [0, 1]);
    expect(local.code, fresh.bytes);
    expect(local.pending, isNull);
    expect(await w.codeGroups(), fresh.groups);
  });

  test('a lost answer for a new code is finished by the next upload',
      () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
    final w = await admitted(local);
    final fresh = RecoveryCode.generate();
    remote.codes.add(fresh);

    final change = w.changeCode(RecoveryCode.fromBytes(fresh.bytes));
    await settle();
    remote.live = (version: 5, blob: remote.lastBlob!);
    remote.calls.single.completeError(StateError('connection reset'));
    await expectLater(change, throwsA(isA<CodeChangeWaiting>()));
    expect(local.code, _code.bytes, reason: 'kept until a save is confirmed');
    expect(local.pending, fresh.bytes);

    // A restart picks up the pending code
    final again = await admitted(local);
    await mutations.run(() async => value = 1);
    final flush = again.flushNow();
    await settle();
    remote.calls.last.complete(6);
    await flush;
    expect(remote.expected, [4, 5]);
    expect(remote.lockedWith, [1]);
    expect(local.code, fresh.bytes);
    expect(local.pending, isNull);
  });

  test('a second new code is refused until the first is saved', () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
    final w = await admitted(local);
    final first = RecoveryCode.generate();
    remote.codes.add(first);

    // Two calls at once, as a double tap would make
    final change = w.changeCode(RecoveryCode.fromBytes(first.bytes));
    final twice = w.changeCode(RecoveryCode.generate());
    await expectLater(twice, throwsStateError);
    await settle();
    remote.calls.single.completeError(StateError('connection reset'));
    await expectLater(change, throwsA(isA<CodeChangeWaiting>()));
    expect(w.codeChangeWaiting, isTrue);

    // Still refused after a restart, and the waiting code stays
    final again = await admitted(local);
    expect(again.codeChangeWaiting, isTrue);
    await expectLater(again.changeCode(RecoveryCode.generate()),
        throwsStateError);
    expect(local.pending, first.bytes);
    expect(local.code, _code.bytes);
  });

  test('a new code is refused while backup needs attention', () async {
    final local = MemoryBackupLocal(4, code: _code.bytes)
      ..attentionSaved = BackupAttention.conflict;
    final w = await admitted(local);
    await expectLater(w.changeCode(RecoveryCode.generate()),
        throwsA(isA<BackupBlocked>()));
    expect(local.pending, isNull);
    expect(remote.calls, isEmpty);
  });

  test('turning off deletes the server copy before the code', () async {
    final local = MemoryBackupLocal(4, code: _code.bytes);
    final w = await admitted(local);
    await w.disable();

    expect(remote.deleted, [4]);
    expect(local.code, isNull);
    expect(local.stored, isNull);
    expect(w.status, BackupStatus.off);
    await mutations.run(() async => value = 1);
    await mutations.beforePublish();
    expect(remote.calls, isEmpty);
  });

  test('off does nothing', () async {
    final w = await admitted(MemoryBackupLocal(null, code: _code.bytes));
    await mutations.run(() async => value = 1);
    await w.flushNow();
    expect(reads, 0);
    expect(remote.calls, isEmpty);
    expect(w.status, BackupStatus.off);
  });
}
