import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cg;
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/trace.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_mutations.dart';

enum BackupStatus { loading, off, upToDate, waiting, attention }

enum BackupAttention {
  // Another phone wrote the backup, most likely during a move
  conflict,
  tooLarge,
  // Still retrying, but for long enough that the user should know
  failing,
}

class BackupConflict implements Exception {
  const BackupConflict();
}

class BackupTooLarge implements Exception {
  const BackupTooLarge();
}

// Uploads wait until the account gate accepts this phone's keys, so keys
// that do not belong to the account never replace a good backup
class BackupPaused implements Exception {
  const BackupPaused();
}

// The new code is saved but its first file is not confirmed yet. Uploads keep
// locking with it, and the first one saved makes it current
class CodeChangeWaiting implements Exception {
  final Object cause;
  const CodeChangeWaiting(this.cause);
  @override
  String toString() => 'CodeChangeWaiting($cause)';
}

// A publish waiting on the backup cannot go ahead
class BackupBlocked implements Exception {
  final BackupAttention reason;
  const BackupBlocked(this.reason);
  @override
  String toString() => 'BackupBlocked(${reason.name})';
}

abstract class BackupRemote {
  // Null when the account has no live backup
  Future<({int version, Uint8List blob})?> fetch();
  // Returns the new version. Throws BackupConflict or BackupTooLarge
  Future<int> put({required int expectedVersion, required Uint8List blob});
  // Throws BackupConflict when the version moved or nothing is live
  Future<void> delete({required int expectedVersion});
}

// What this phone keeps about its backup. A null version means backup is off
abstract class BackupLocal {
  Future<int?> version();
  Future<void> saveVersion(int version);
  Future<BackupAttention?> attention();
  Future<void> saveAttention(BackupAttention? attention);
  // Runs with the code new files are locked with: the pending one while it
  // waits, otherwise the current one. pendingId is null for the current code
  Future<T> useCode<T>(
      Future<T> Function(RecoveryCode code, String? pendingId) fn);
  Future<void> saveCode(RecoveryCode code);
  // Refuses while another pending code waits, since the server may already
  // hold a file only that one opens
  Future<void> savePendingCode(RecoveryCode code);
  Future<bool> hasPendingCode();
  // Makes the pending code current and drops the old one, when pendingId is
  // still the code waiting
  Future<void> promotePendingCode(String pendingId);
  // Digest of a file sent without a confirmed answer, null when none
  Future<String?> unconfirmed();
  Future<void> saveUnconfirmed(String? digest);
  // Everything above, for turning backup off
  Future<void> clear();
}

// Keeps the server's backup in step with this phone, one upload at a time,
// always against the last version this phone confirmed
class BackupWriter {
  final BackupMutations _mutations;
  final Future<BackupBundle> Function(String userId) _read;
  final BackupRemote _remote;
  final BackupLocal _local;
  final Duration _debounce;
  final List<Duration> _retryDelays;

  final Completer<void> _loaded = Completer<void>();
  int? _version;
  BackupAttention? _attention;
  // The account whose keys the gate accepted, null until then
  String? _account;
  bool _stopped = false;
  // Turning off, so nothing uploads while the server copy goes
  bool _leaving = false;
  bool _codePending = false;
  // The newest generation an upload confirmed
  int _confirmed = -1;
  int _failures = 0;
  Future<void>? _inFlight;
  Timer? _timer;
  StreamSubscription<void>? _changes;

  BackupStatus _status = BackupStatus.loading;
  final StreamController<BackupStatus> _statuses =
      StreamController<BackupStatus>.broadcast();

  BackupWriter({
    required BackupMutations mutations,
    required Future<BackupBundle> Function(String userId) read,
    required BackupRemote remote,
    required BackupLocal local,
    Duration debounce = const Duration(seconds: 2),
    List<Duration> retryDelays = const [
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
    ],
  })  : _mutations = mutations,
        _read = read,
        _remote = remote,
        _local = local,
        _debounce = debounce,
        _retryDelays = retryDelays {
    // Bound before anything loads, so no publish slips past while loading
    _mutations.bindPublishGate(flushNow);
    _loaded.future.ignore();
  }

  BackupStatus get status => _status;
  bool get codeChangeWaiting => _codePending;
  BackupAttention? get attention => _attention;
  Stream<BackupStatus> get statuses => _statuses.stream;

  bool get _on => _version != null;
  bool get _blocked =>
      _attention == BackupAttention.conflict ||
      _attention == BackupAttention.tooLarge;
  bool get _uploading =>
      _on && _account != null && !_blocked && !_stopped && !_leaving;

  // A failed load leaves every publish refused
  Future<void> start() async {
    final int? version;
    final BackupAttention? attention;
    final bool codePending;
    try {
      version = await _local.version();
      attention = await _local.attention();
      codePending = await _local.hasPendingCode();
    } catch (e, st) {
      if (!_loaded.isCompleted) _loaded.completeError(e, st);
      rethrow;
    }
    if (_stopped) return;
    _version = version;
    _attention = attention;
    _codePending = codePending;
    _loaded.complete();
    _changes ??= _mutations.changed.listen((_) => markDirty());
    _setStatus();
    // An admission during loading could not schedule the first upload
    markDirty();
  }

  // Called once the account gate accepts this phone's keys for userId
  void admit(String userId) {
    if (_stopped || _account != null) return;
    _account = userId;
    // Changes from before a restart may not have reached the server
    markDirty();
  }

  // For an account wipe. Returns once no upload can touch storage again
  Future<void> stop() async {
    _stopped = true;
    _account = null;
    _version = null;
    if (!_loaded.isCompleted) _loaded.complete();
    _timer?.cancel();
    await _changes?.cancel();
    _changes = null;
    try {
      await _inFlight;
    } catch (_) {}
    _setStatus();
  }

  void markDirty() {
    if (!_uploading) return;
    _setStatus();
    _schedule(_debounce);
  }

  // Returns once an upload whose snapshot holds every change made before this
  // call succeeded. An upload already running from before does not count
  Future<void> flushNow() async {
    await _loaded.future;
    if (_stopped) throw const BackupPaused();
    if (!_on) return;
    final target = _mutations.generation;
    while (_confirmed < target) {
      if (_stopped || _leaving || _account == null) {
        throw const BackupPaused();
      }
      if (_blocked) throw BackupBlocked(_attention!);
      await _upload();
    }
  }

  // Turns backup on with a code the user confirmed they saved, returning once
  // the first file is on the server. Any live file there is replaced, since
  // only the phone the account gate accepted gets this far. Only a refused
  // file turns it back off. Any other failure may have reached the server, so
  // backup stays on with the user's code and keeps retrying
  Future<void> enable(RecoveryCode code) async {
    // Copied before any wait, so a caller zeroing its own copy cannot reach
    // the bytes that get saved
    final own = RecoveryCode.fromBytes(code.bytes);
    try {
      await _loaded.future;
      if (_stopped || _account == null) throw const BackupPaused();
      if (_on) throw StateError('backup is already on');
      await _local.saveCode(own);
      await _local.saveAttention(null);
      // Persisted before the first upload, so a lost answer or a restart
      // settles through the unconfirmed digest instead of reading as off
      await _local.saveVersion(0);
    } finally {
      own.zero();
    }
    _attention = null;
    _confirmed = -1;
    _failures = 0;
    _version = 0;
    _setStatus();
    try {
      try {
        await flushNow();
      } on BackupConflict {
        await _setAttention(null);
        final live = await _remote.fetch();
        if (live != null) {
          _version = live.version;
          await _local.saveVersion(live.version);
        }
        await flushNow();
      }
    } on BackupConflict {
      await _turnBackOff();
      rethrow;
    } on BackupTooLarge {
      await _turnBackOff();
      rethrow;
    } catch (_) {
      // A failed fetch schedules nothing on its own
      if (_uploading && _timer?.isActive != true) {
        _schedule(_retryDelays.first);
      }
      rethrow;
    }
  }

  // The server refused every file this call sent, so none of it is live
  Future<void> _turnBackOff() async {
    if (_stopped) return;
    _timer?.cancel();
    _version = null;
    _attention = null;
    try {
      await _local.clear();
    } catch (_) {}
    _setStatus();
  }

  // Deletes the server copy, then the code and state on this phone
  Future<void> disable() async {
    await _loaded.future;
    if (!_on) return;
    _leaving = true;
    _timer?.cancel();
    try {
      try {
        await _inFlight;
      } catch (_) {}
      try {
        await _remote.delete(expectedVersion: _version!);
      } on BackupConflict {
        // Moved by a lost answer or another phone. Off means gone either way
        final live = await _remote.fetch();
        if (live != null) await _remote.delete(expectedVersion: live.version);
      }
      await _local.clear();
      _version = null;
      _attention = null;
      _codePending = false;
      _confirmed = -1;
      _failures = 0;
    } finally {
      _leaving = false;
      _setStatus();
      markDirty();
    }
  }

  // After a conflict, replaces the server copy with this phone's. Otherwise
  // tries again now
  Future<void> retry() async {
    await _loaded.future;
    if (!_on) return;
    if (_attention == BackupAttention.conflict) {
      final live = await _remote.fetch();
      if (live != null) {
        _version = live.version;
        await _local.saveVersion(live.version);
      }
    }
    _failures = 0;
    await _setAttention(null);
    await flushNow();
  }

  // A restore installed this version's keys and code. Uploads resume once the
  // gate admits this phone, starting with a fresh file
  Future<void> adoptRestored(int version) async {
    await _loaded.future;
    await _local.saveVersion(version);
    await _local.saveAttention(null);
    await _local.saveUnconfirmed(null);
    _version = version;
    _attention = null;
    // The restore cleanup removed any pending code
    _codePending = false;
    _confirmed = -1;
    _failures = 0;
    _setStatus();
  }

  // Replaces the code with one the user confirmed they saved, returning once
  // a file locked with it is on the server. Until then either code may open
  // the live file, so both are kept. Throws CodeChangeWaiting when the new
  // code is saved but not yet confirmed, anything else when nothing changed
  Future<void> changeCode(RecoveryCode code) async {
    // Copied before any wait, as in enable
    final own = RecoveryCode.fromBytes(code.bytes);
    try {
      await _loaded.future;
      if (_stopped || _account == null) throw const BackupPaused();
      if (!_on) throw StateError('backup is off');
      if (_blocked) throw BackupBlocked(_attention!);
      if (_codePending) throw StateError('a new code is already waiting');
      // Claimed before the save, so a second call cannot slip in
      _codePending = true;
      try {
        await _local.savePendingCode(own);
      } catch (_) {
        _codePending = await _local.hasPendingCode().catchError((_) => true);
        rethrow;
      }
    } finally {
      own.zero();
    }
    try {
      // An upload sealed before the save may still be running, and its
      // confirmation must not count for the new code
      try {
        await _inFlight;
      } catch (_) {}
      _confirmed = -1;
      _setStatus();
      await flushNow();
    } catch (e) {
      throw CodeChangeWaiting(e);
    }
  }

  // A pending code shows, as it is the one the user now holds
  Future<List<String>> codeGroups() =>
      _local.useCode((c, _) async => c.groups);

  Future<void> _upload() =>
      _inFlight ??= _uploadOnce().whenComplete(() => _inFlight = null);

  Future<void> _uploadOnce() async {
    _timer?.cancel();
    Uint8List? plaintext;
    final userId = _account!;
    var stage = 'read';
    // Nothing persists or reschedules once a stop has begun
    try {
      final snap = await _mutations.snapshot(() => _read(userId));
      stage = 'seal';
      try {
        plaintext = snap.value.encode();
      } finally {
        snap.value.zero();
      }
      final sealed = plaintext;
      final (blob, pendingId) = await _local.useCode((code, pendingId) async {
        final key = await code.backupKey();
        try {
          return (
            await sealBackup(
                key: key, userId: uuidToBytes(userId)!, plaintext: sealed),
            pendingId
          );
        } finally {
          key.fillRange(0, key.length, 0);
        }
      });
      if (_stopped) return;
      stage = 'send';
      final version = await _send(blob);
      if (_stopped) return;
      _version = version;
      await _local.saveVersion(version);
      await _local.saveUnconfirmed(null);
      if (pendingId != null) {
        await _local.promotePendingCode(pendingId);
        _codePending = false;
      }
      _confirmed = max(_confirmed, snap.generation);
      _failures = 0;
      if (_attention == BackupAttention.failing) await _setAttention(null);
      if (_confirmed < _mutations.generation) _schedule(_debounce);
      _setStatus();
    } on BackupConflict {
      if (!_stopped) await _setAttention(BackupAttention.conflict);
      rethrow;
    } on BackupTooLarge {
      if (!_stopped) await _setAttention(BackupAttention.tooLarge);
      rethrow;
    } catch (e) {
      DebugLog.record(DebugEvent.backupFailed,
          stage: stage, reason: Trace.reasonOf(e), attempt: _failures + 1);
      if (!_stopped) {
        _failures++;
        if (_failures >= _retryDelays.length) {
          await _setAttention(BackupAttention.failing);
        }
        _schedule(_retryDelays[min(_failures, _retryDelays.length) - 1]);
        _setStatus();
      }
      rethrow;
    } finally {
      plaintext?.fillRange(0, plaintext.length, 0);
    }
  }

  // A lost answer leaves the server one version ahead holding this phone's
  // own file, which would otherwise read as another phone's conflict
  Future<int> _send(Uint8List blob) async {
    final earlier = await _local.unconfirmed();
    if (earlier != null) {
      final live = await _remote.fetch();
      if (live != null && await _digest(live.blob) == earlier) {
        _version = live.version;
        await _local.saveVersion(live.version);
      }
      await _local.saveUnconfirmed(null);
    }
    await _local.saveUnconfirmed(await _digest(blob));
    return _remote.put(expectedVersion: _version!, blob: blob);
  }

  static Future<String> _digest(Uint8List blob) async =>
      base64Encode((await cg.Sha256().hash(blob)).bytes);

  void _schedule(Duration after) {
    _timer?.cancel();
    _timer = Timer(after, () {
      if (!_uploading || _confirmed >= _mutations.generation) return;
      unawaited(_upload().catchError((_) {}));
    });
  }

  Future<void> _setAttention(BackupAttention? attention) async {
    _attention = attention;
    if (_blocked) _timer?.cancel();
    await _local.saveAttention(attention);
    _setStatus();
  }

  void _setStatus() {
    if (!_loaded.isCompleted) return;
    final next = !_on
        ? BackupStatus.off
        : _attention != null
            ? BackupStatus.attention
            : _confirmed >= _mutations.generation && _failures == 0
                ? BackupStatus.upToDate
                : BackupStatus.waiting;
    if (next == _status) return;
    _status = next;
    _statuses.add(next);
  }
}
