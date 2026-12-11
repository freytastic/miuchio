import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/account/account_gate.dart';
import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_mutations.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/secure_store/key_handle_adapter.dart';

import '../../_sodium_setup.dart';
import 'memory_backup_local.dart';

const _userId = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';

class _Remote implements RestoreRemote {
  final List<int> versions;
  final Map<int, Uint8List> files;
  final List<int> confirmed = [];
  int conflicts = 0;
  Object? confirmError;
  var _next = 0;

  _Remote(this.files) : versions = files.keys.toList();

  @override
  Future<({int version, Uint8List blob})?> fetch() async {
    final v = versions[_next < versions.length ? _next++ : versions.length - 1];
    return (version: v, blob: files[v]!);
  }

  @override
  Future<int> restored({required int version}) async {
    if (conflicts > 0) {
      conflicts--;
      throw const BackupConflict();
    }
    if (confirmError case final e?) throw e;
    confirmed.add(version);
    return confirmed.length;
  }
}

// Records every step, and can fail at one of them
class _Phone implements RestoreTarget, RestoreMarker {
  final List<String> log;
  final String? failAt;
  bool marked = false;
  _Phone(this.log, {this.failAt});

  void _step(String name) {
    log.add(name);
    if (name == failAt) throw StateError('died at $name');
  }

  @override
  Future<void> cleanup() async => _step('cleanup');
  @override
  Future<void> install(BackupBundle bundle, RecoveryCode code,
          {required String userId}) async =>
      _step('install');
  @override
  Future<void> adoptGeneration(int generation) async =>
      _step('generation $generation');
  @override
  Future<void> reload() async => _step('reload');
  @override
  Future<bool> exists() async => marked;
  @override
  Future<void> save() async {
    _step('mark');
    marked = true;
  }

  @override
  Future<void> clear() async {
    _step('unmark');
    marked = false;
  }
}

void main() {
  final code = RecoveryCode.generate();
  final ik = Csprng.bytes(32);
  final lk = Csprng.bytes(32);
  late ServerIdentity server;

  BackupBundle bundle() => BackupBundle(
        userId: _userId,
        ik: Uint8List.fromList(ik),
        lk: Uint8List.fromList(lk),
        spks: {SpkSlot.current: Csprng.bytes(32)},
        spkTs: 1765238400,
        spkConflictTs: null,
        opks: const {},
        identityPublished: true,
        initialOpksPublished: true,
        albumKeys: const [],
        trust: const BackupTrust(
            pins: {}, verified: {}, signers: {}, creating: [], authority: {}),
      );

  Future<Uint8List> sealed({RecoveryCode? by}) async => sealBackup(
      key: await (by ?? code).backupKey(),
      userId: uuidToBytes(_userId)!,
      plaintext: bundle().encode());

  setUpAll(() async {
    await ensureSodium();
    server = (
      state: ServerIdentityState.published,
      ik: (await KeyHandleAdapter.toEd25519(ik)).publicKey,
      lk: (await KeyHandleAdapter.toX25519(lk)).publicKey,
      generation: 0,
    );
  });

  Future<(BackupRestorer, MemoryBackupLocal)> restorer(
      _Remote remote, _Phone phone,
      {ServerIdentity? identity}) async {
    final local = MemoryBackupLocal(null);
    final writer = BackupWriter(
      mutations: BackupMutations(),
      read: (_) => throw UnimplementedError(),
      remote: _NoRemote(),
      local: local,
    );
    await writer.start();
    return (
      BackupRestorer(
        remote: remote,
        serverIdentity: () async => identity ?? server,
        target: phone,
        marker: phone,
        writer: writer,
        hold: () async => phone.log.add('hold'),
        release: () => phone.log.add('release'),
      ),
      local
    );
  }

  Future<RestoreProblem?> problem(Future<void> run) async {
    try {
      await run;
      return null;
    } on RestoreFailed catch (e) {
      return e.problem;
    }
  }

  test('nothing on the phone changes until the backup checks out', () async {
    final other = RecoveryCode.generate();
    for (final (typed, identity, want) in [
      ('not a code', null, RestoreProblem.notACode),
      (other.display, null, RestoreProblem.wrongCode),
      (
        code.display,
        (
          state: ServerIdentityState.published,
          ik: Csprng.bytes(32),
          lk: server.lk,
          generation: 0,
        ),
        RestoreProblem.keysDoNotMatch
      ),
      (
        code.display,
        (
          state: ServerIdentityState.unavailable,
          ik: null,
          lk: null,
          generation: 0,
        ),
        RestoreProblem.offline
      ),
    ]) {
      final log = <String>[];
      final (r, _) = await restorer(_Remote({5: await sealed()}), _Phone(log),
          identity: identity);
      expect(await problem(r.restore(userId: _userId, typed: typed)), want);
      expect(log, isEmpty, reason: want.name);
    }
  });

  test('restores in order and clears the marker last', () async {
    final log = <String>[];
    final remote = _Remote({5: await sealed()});
    final (r, local) = await restorer(remote, _Phone(log));

    await r.restore(userId: _userId, typed: code.display.toLowerCase());

    expect(log, [
      'hold', 'mark', 'cleanup', 'install', 'generation 1', 'reload', //
      'unmark', 'release',
    ]);
    expect(remote.confirmed, [5]);
    expect(local.stored, 5);
  });

  test('a backup that moved after download restarts from a fresh copy',
      () async {
    final log = <String>[];
    final remote = _Remote({5: await sealed(), 6: await sealed()})
      ..conflicts = 1;
    final (r, _) = await restorer(remote, _Phone(log));

    await r.restore(userId: _userId, typed: code.display);

    expect(log, [
      'hold', 'mark', 'cleanup', 'install', 'cleanup', //
      'hold', 'mark', 'cleanup', 'install', 'generation 1', 'reload', //
      'unmark', 'release',
    ]);
    expect(remote.confirmed, [6]);
  });

  test('a failure after deleting starts cleans up before releasing', () async {
    for (final step in ['mark', 'install', 'generation 1', 'reload']) {
      final log = <String>[];
      final phone = _Phone(log, failAt: step);
      final (r, _) = await restorer(_Remote({5: await sealed()}), phone);
      await expectLater(
          r.restore(userId: _userId, typed: code.display), throwsStateError);
      expect(phone.marked, isFalse, reason: step);
      expect(log.sublist(log.length - 3), ['cleanup', 'unmark', 'release'],
          reason: step);
    }

    // Losing the confirmation leaves no restored keys behind either
    final phone = _Phone([]);
    final remote = _Remote({5: await sealed()})
      ..confirmError = StateError('connection reset');
    final (r, local) = await restorer(remote, phone);
    expect(await problem(r.restore(userId: _userId, typed: code.display)),
        RestoreProblem.offline);
    expect(phone.marked, isFalse);
    expect(phone.log.sublist(phone.log.length - 3),
        ['cleanup', 'unmark', 'release']);
    expect(local.stored, isNull);
  });

  test('a cleanup that fails keeps the hold and the marker for next launch',
      () async {
    final log = <String>[];
    final phone = _Phone(log, failAt: 'cleanup');
    final (r, _) = await restorer(_Remote({5: await sealed()}), phone);
    await expectLater(
        r.restore(userId: _userId, typed: code.display), throwsStateError);
    expect(phone.marked, isTrue);
    expect(log, isNot(contains('release')));

    final relaunch = _Phone(log..clear())..marked = true;
    await finishInterruptedRestore(relaunch, relaunch);
    expect(relaunch.marked, isFalse);
    expect(log, ['cleanup', 'unmark']);
  });
}

class _NoRemote implements BackupRemote {
  @override
  Future<({int version, Uint8List blob})?> fetch() async => null;
  @override
  Future<int> put({required int expectedVersion, required Uint8List blob}) =>
      throw UnimplementedError();
  @override
  Future<void> delete({required int expectedVersion}) async {}
}
