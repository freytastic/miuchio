import 'dart:typed_data';

import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';

// BackupLocal kept in memory
class MemoryBackupLocal implements BackupLocal {
  int? stored;
  BackupAttention? attentionSaved;
  // Held open to keep the writer loading
  Future<void> loading = Future.value();
  MemoryBackupLocal(this.stored, {this.code});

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
      fn(RecoveryCode.fromBytes(code!));

  Uint8List? code;
  String? digest;
  // Held open to keep a code save waiting, as the key store lists first
  Future<void> saving = Future.value();
  @override
  Future<void> saveCode(RecoveryCode c) async {
    await saving;
    code = Uint8List.fromList(c.bytes);
  }
  @override
  Future<String?> unconfirmed() async => digest;
  @override
  Future<void> saveUnconfirmed(String? d) async => digest = d;
  @override
  Future<void> clear() async {
    stored = null;
    attentionSaved = null;
    code = null;
    digest = null;
  }
}
