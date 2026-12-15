import 'dart:typed_data';

import 'package:miuchio/data/storage/account_owner.dart';
import 'package:miuchio/data/storage/backup_state.dart';
import 'package:miuchio/data/storage/identity_pin_store.dart';
import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_label_map.dart';
import 'package:miuchio/secure_store/secure_key_store.dart';

// This phone's key stores as a restore replaces them
class BackupVault implements RestoreTarget {
  final SecureKeyStore _store;
  final IdentityLabelMap _labels;
  final AlbumKeyStore _albumKeys;
  final IdentityPinStore _pins;
  final AccountOwnerStore _owner;
  final BackupState _backup;
  final IdentityService _identity;

  BackupVault({
    required SecureKeyStore store,
    required IdentityLabelMap labels,
    required AlbumKeyStore albumKeys,
    required IdentityPinStore pins,
    required AccountOwnerStore owner,
    required BackupState backup,
    required IdentityService identity,
  })  : _store = store,
        _labels = labels,
        _albumKeys = albumKeys,
        _pins = pins,
        _owner = owner,
        _backup = backup,
        _identity = identity;

  // Keeps the cache root key, so sealed caches stay readable, and the account
  // owner, which is this account or absent whenever a restore runs
  @override
  Future<void> cleanup() async {
    for (final h in await _store.list()) {
      if (_restorable(h.label)) await _store.delete(h);
    }
    await _labels.clearAll();
    await _pins.clear();
    await _backup.clear();
    await _albumKeys.reload();
    _identity.reload();
  }

  static bool _restorable(String label) =>
      label == kLabelIK ||
      label == kLabelLK ||
      SpkSlot.values.any((s) => spkLabel(s) == label) ||
      label.startsWith(kLabelOpkPrefix) ||
      label.startsWith(kAlbumLabelPrefix) ||
      label == kBackupCodeLabel ||
      label == kBackupPendingCodeLabel;

  @override
  Future<void> install(BackupBundle bundle, RecoveryCode code,
      {required String userId}) async {
    final identity = <({String label, Uint8List plaintext})>[
      (label: kLabelIK, plaintext: bundle.ik),
      (label: kLabelLK, plaintext: bundle.lk),
      for (final e in bundle.spks.entries)
        (label: spkLabel(e.key), plaintext: e.value),
      for (final e in bundle.opks.entries)
        (label: '$kLabelOpkPrefix${e.key}', plaintext: e.value),
    ];
    final handles = await _store.putMany([
      ...identity,
      for (final a in bundle.albumKeys)
        (
          label: '$kAlbumLabelPrefix${a.albumHex}.mk.${a.epoch}',
          plaintext: a.mk
        ),
      (label: kBackupCodeLabel, plaintext: code.bytes),
    ]);
    await _labels.mutate((m) {
      for (var i = 0; i < identity.length; i++) {
        m[identity[i].label] = handles[i].id;
      }
    });
    if (bundle.spkTs case final ts?) await _labels.setSpkTs(ts);
    if (bundle.spkConflictTs case final ts?) await _labels.setSpkConflictTs(ts);
    if (bundle.identityPublished) await _labels.markIdentityPublished();
    if (bundle.initialOpksPublished) await _labels.markInitialOpksPublished();
    await _labels.markCatchUpFirst();
    await _pins.restoreTrust(bundle.trust);
    await _owner.bind(userId);
  }

  @override
  Future<void> adoptGeneration(int generation) =>
      _labels.setKeyGeneration(generation);

  @override
  Future<void> reload() async {
    await _labels.load();
    await _albumKeys.reload();
    _identity.reload();
  }
}
