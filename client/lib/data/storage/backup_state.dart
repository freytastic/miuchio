import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:miuchio/data/storage/secure_storage.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/secure_store/key_handle.dart';
import 'package:miuchio/secure_store/secure_key_store.dart';

// Kept with the keys, so whoever can read it already holds every key
const String kBackupCodeLabel = 'miuchio.backup.code';
// A new code the user confirmed, current once a file locked with it is saved
const String kBackupPendingCodeLabel = 'miuchio.backup.code.pending';
// Not secret and rewritten on every upload, so kept out of the key store
const String _kVersionKey = 'miuchio.backup.version';
const String _kAttentionKey = 'miuchio.backup.attention';
const String _kUnconfirmedKey = 'miuchio.backup.unconfirmed';

class BackupState implements BackupLocal {
  final SecureKeyStore _keys;
  final FlutterSecureStorage _kv;

  BackupState(this._keys, {FlutterSecureStorage kv = appSecureStorage})
      : _kv = kv;

  @override
  Future<int?> version() async =>
      int.tryParse(await _kv.read(key: _kVersionKey) ?? '');

  @override
  Future<void> saveVersion(int version) =>
      _kv.write(key: _kVersionKey, value: '$version');

  @override
  Future<BackupAttention?> attention() async {
    final name = await _kv.read(key: _kAttentionKey);
    for (final a in BackupAttention.values) {
      if (a.name == name) return a;
    }
    return null;
  }

  @override
  Future<void> saveAttention(BackupAttention? attention) => attention == null
      ? _kv.delete(key: _kAttentionKey)
      : _kv.write(key: _kAttentionKey, value: attention.name);

  @override
  Future<T> useCode<T>(
      Future<T> Function(RecoveryCode code, String? pendingId) fn) async {
    final pending = await _first(kBackupPendingCodeLabel);
    final h = pending ?? await _first(kBackupCodeLabel);
    if (h == null) throw StateError('backup is on without a recovery code');
    return _use(h, (code) => fn(code, pending?.id));
  }

  @override
  Future<void> savePendingCode(RecoveryCode code) async {
    if (await hasPendingCode()) {
      throw StateError('a new code is already waiting');
    }
    await _keys.put(kBackupPendingCodeLabel, code.bytes);
  }

  @override
  Future<bool> hasPendingCode() async =>
      await _first(kBackupPendingCodeLabel) != null;

  // The pending code comes as current before it goes, so a crash in between
  // leaves it pending and the next upload promotes it again
  @override
  Future<void> promotePendingCode(String pendingId) async {
    final pending = await _first(kBackupPendingCodeLabel);
    if (pending == null || pending.id != pendingId) return;
    await _use(pending, saveCode);
    await _keys.delete(pending);
  }

  Future<T> _use<T>(KeyHandle h, Future<T> Function(RecoveryCode code) fn) =>
      _keys.use(h, (bytes) async {
        final code = RecoveryCode.fromBytes(bytes);
        try {
          return await fn(code);
        } finally {
          code.zero();
        }
      });

  // The new code comes before the old one goes, so one is always readable
  @override
  Future<void> saveCode(RecoveryCode code) async {
    final old = await _labelled(kBackupCodeLabel);
    final added = await _keys.put(kBackupCodeLabel, code.bytes);
    for (final h in old) {
      if (h.id != added.id) await _keys.delete(h);
    }
  }

  @override
  Future<String?> unconfirmed() => _kv.read(key: _kUnconfirmedKey);

  @override
  Future<void> saveUnconfirmed(String? digest) => digest == null
      ? _kv.delete(key: _kUnconfirmedKey)
      : _kv.write(key: _kUnconfirmedKey, value: digest);

  @override
  Future<void> clear() async {
    for (final label in [kBackupCodeLabel, kBackupPendingCodeLabel]) {
      for (final h in await _labelled(label)) {
        await _keys.delete(h);
      }
    }
    for (final k in [_kVersionKey, _kAttentionKey, _kUnconfirmedKey]) {
      await _kv.delete(key: k);
    }
  }

  Future<KeyHandle?> _first(String label) async {
    final all = await _labelled(label);
    return all.isEmpty ? null : all.first;
  }

  // The pending label starts with the current one, so prefix listing alone
  // would mix them
  Future<List<KeyHandle>> _labelled(String label) async => [
        for (final h in await _keys.list(labelPrefix: label))
          if (h.label == label) h,
      ];
}
