import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/account/account_gate.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/secure_store/key_handle_adapter.dart';

enum RestoreProblem {
  notACode,
  noBackup,
  // The code opens nothing this account holds, or the file is damaged
  wrongCode,
  // The backup is readable but its keys are not the account's
  keysDoNotMatch,
  offline,
  // The backup kept changing while it was being restored
  changed,
}

class RestoreFailed implements Exception {
  final RestoreProblem problem;
  const RestoreFailed(this.problem);
  @override
  String toString() => 'RestoreFailed(${problem.name})';
}

abstract class RestoreRemote {
  Future<({int version, Uint8List blob})?> fetch();
  // Signs out every other phone and returns the account's new key
  // generation. Throws BackupConflict if the version moved
  Future<int> restored({required int version});
}

// Present from the first deletion until restored keys are ready to use or a
// failed restore cleaned up. While it stands the gate refuses this phone, and
// a launch that finds it cleans up
abstract class RestoreMarker {
  Future<bool> exists();
  Future<void> save();
  Future<void> clear();
}

// This phone's key stores, as a restore replaces them
abstract class RestoreTarget {
  // Removes everything a restore writes, orphans and duplicates included
  Future<void> cleanup();
  Future<void> install(BackupBundle bundle, RecoveryCode code,
      {required String userId});
  // Marks the installed keys as the current generation, so the gate refuses
  // older copies on other phones but not these
  Future<void> adoptGeneration(int generation);
  // Reloads every store in place, since other services hold them
  Future<void> reload();
}

const int _kMaxRestoreAttempts = 3;

// Run at launch before anything reads keys. An interrupted restore leaves
// partial keys, so this clears them and the account gate offers restore again
Future<void> finishInterruptedRestore(
    RestoreMarker marker, RestoreTarget target) async {
  if (!await marker.exists()) return;
  await target.cleanup();
  await marker.clear();
}

class BackupRestorer {
  final RestoreRemote _remote;
  final Future<ServerIdentity> Function() _serverIdentity;
  final RestoreTarget _target;
  final RestoreMarker _marker;
  final BackupWriter _writer;
  // Stops every service that reads or changes keys, draining work in flight,
  // until release
  final Future<void> Function() _hold;
  final void Function() _release;

  BackupRestorer({
    required RestoreRemote remote,
    required Future<ServerIdentity> Function() serverIdentity,
    required RestoreTarget target,
    required RestoreMarker marker,
    required BackupWriter writer,
    required Future<void> Function() hold,
    required void Function() release,
  })  : _remote = remote,
        _serverIdentity = serverIdentity,
        _target = target,
        _marker = marker,
        _writer = writer,
        _hold = hold,
        _release = release;

  // Everything is checked before anything is deleted. Once deleting starts, a
  // failure cleans up before releasing the hold. If that cleanup fails too,
  // the hold and the marker stay, so the gate refuses this phone and the next
  // launch cleans up
  Future<void> restore({required String userId, required String typed}) async {
    final RecoveryCode code;
    try {
      code = RecoveryCode.parse(typed);
    } on InvalidRecoveryCode {
      throw const RestoreFailed(RestoreProblem.notACode);
    }
    var held = false;
    var marked = false;
    try {
      for (var attempt = 1;; attempt++) {
        final file = await _offline(_remote.fetch);
        if (file == null) throw const RestoreFailed(RestoreProblem.noBackup);
        final bundle = await _open(code, userId, file.blob);
        try {
          await _checkKeys(bundle);
          held = true;
          await _hold();
          marked = true;
          await _marker.save();
          await _target.cleanup();
          await _target.install(bundle, code, userId: userId);
          final int generation;
          try {
            generation =
                await _offline(() => _remote.restored(version: file.version));
          } on BackupConflict {
            // Changed after the download, so start again from a fresh copy
            await _target.cleanup();
            if (attempt >= _kMaxRestoreAttempts) {
              throw const RestoreFailed(RestoreProblem.changed);
            }
            continue;
          }
          // Before the marker goes, or a crash here would leave this phone
          // looking like the one that moved
          await _target.adoptGeneration(generation);
          await _target.reload();
          await _writer.adoptRestored(file.version);
          await _marker.clear();
          marked = false;
          return;
        } finally {
          bundle.zero();
        }
      }
    } catch (_) {
      if (marked) marked = !await _undo();
      rethrow;
    } finally {
      code.zero();
      if (held && !marked) _release();
    }
  }

  // Leaves the phone as it was before the restore, keys lost
  Future<bool> _undo() async {
    try {
      await _target.cleanup();
      await _marker.clear();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<BackupBundle> _open(
      RecoveryCode code, String userId, Uint8List blob) async {
    final key = await code.backupKey();
    Uint8List? plain;
    try {
      plain =
          await openBackup(key: key, userId: uuidToBytes(userId)!, wire: blob);
      return BackupBundle.decode(plain, userId: userId);
    } on BackupUnreadable {
      throw const RestoreFailed(RestoreProblem.wrongCode);
    } on BackupBundleInvalid {
      throw const RestoreFailed(RestoreProblem.wrongCode);
    } finally {
      key.fillRange(0, key.length, 0);
      plain?.fillRange(0, plain.length, 0);
    }
  }

  Future<void> _checkKeys(BackupBundle bundle) async {
    final server = await _serverIdentity();
    if (server.state == ServerIdentityState.unavailable) {
      throw const RestoreFailed(RestoreProblem.offline);
    }
    final ik = (await KeyHandleAdapter.toEd25519(bundle.ik)).publicKey;
    final lk = (await KeyHandleAdapter.toX25519(bundle.lk)).publicKey;
    if (!_same(ik, server.ik) || !_same(lk, server.lk)) {
      throw const RestoreFailed(RestoreProblem.keysDoNotMatch);
    }
  }

  // Server failures other than a version move read as being offline
  static Future<T> _offline<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on BackupConflict {
      rethrow;
    } catch (_) {
      throw const RestoreFailed(RestoreProblem.offline);
    }
  }

  static bool _same(Uint8List a, Uint8List? b) {
    if (b == null || a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
