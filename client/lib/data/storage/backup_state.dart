import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:miuchio/data/storage/secure_storage.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/secure_store/key_handle.dart';
import 'package:miuchio/secure_store/secure_key_store.dart';

// Kept with the keys, so whoever can read it already holds every key
const String kBackupCodeLabel = 'miuchio.backup.code';
// Not secret and rewritten on every upload, so kept out of the key store
const String _kVersionKey = 'miuchio.backup.version';
const String _kAttentionKey = 'miuchio.backup.attention';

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
  Future<T> useCode<T>(Future<T> Function(RecoveryCode code) fn) async {
    final h = await _code();
    if (h == null) throw StateError('backup is on without a recovery code');
    return _keys.use(h, (bytes) async {
      final code = RecoveryCode.fromBytes(bytes);
      try {
        return await fn(code);
      } finally {
        code.zero();
      }
    });
  }

  Future<KeyHandle?> _code() async {
    final all = await _keys.list(labelPrefix: kBackupCodeLabel);
    final exact = all.where((h) => h.label == kBackupCodeLabel);
    return exact.isEmpty ? null : exact.first;
  }
}
