import 'dart:typed_data';

import 'package:miuchio/data/storage/identity_pin_store.dart';
import 'package:miuchio/secure_store/key_handle.dart';
import 'package:miuchio/secure_store/secure_key_store.dart';

import 'album_keys.dart';
import 'backup_bundle.dart';
import 'identity.dart';
import 'identity_label_map.dart';

// Reads everything the backup holds from this phone's stores. Run it inside
// BackupMutations.snapshot so no change is halfway through
Future<BackupBundle> readBackupBundle({
  required String userId,
  required SecureKeyStore store,
  required IdentityLabelMap labels,
  required AlbumKeyStore albumKeys,
  required IdentityPinStore pins,
}) async {
  if (labels.handleId(kLabelIK) == null ||
      labels.handleId(kLabelLK) == null ||
      labels.handleId(kLabelSpkCurrent) == null) {
    throw StateError('identity keys are not set up');
  }
  // Every copy so far, zeroed if a later read fails
  final copies = <Uint8List>[];
  Future<Uint8List> read(String label) async {
    final b = await store.use(
      KeyHandle(id: labels.handleId(label)!, label: label),
      (b) async => Uint8List.fromList(b),
    );
    copies.add(b);
    return b;
  }

  try {
    final spks = <SpkSlot, Uint8List>{
      for (final slot in SpkSlot.values)
        if (labels.handleId(spkLabel(slot)) != null)
          slot: await read(spkLabel(slot)),
    };
    final opks = <int, Uint8List>{};
    for (final label in labels.labelsWithPrefix(kLabelOpkPrefix)) {
      final idx = int.tryParse(label.substring(kLabelOpkPrefix.length));
      if (idx != null) opks[idx] = await read(label);
    }
    return BackupBundle(
      userId: userId,
      ik: await read(kLabelIK),
      lk: await read(kLabelLK),
      spks: spks,
      spkTs: await labels.getSpkTs(),
      spkConflictTs: await labels.getSpkConflictTs(),
      opks: opks,
      identityPublished: await labels.isIdentityPublished(),
      initialOpksPublished: await labels.areInitialOpksPublished(),
      albumKeys: await albumKeys.exportKeys(),
      trust: pins.exportTrust(),
    );
  } catch (_) {
    for (final b in copies) {
      b.fillRange(0, b.length, 0);
    }
    rethrow;
  }
}
