import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/app/backup_vault.dart';
import 'package:miuchio/data/storage/account_owner.dart';
import 'package:miuchio/data/storage/backup_state.dart';
import 'package:miuchio/data/storage/cache_root_key.dart';
import 'package:miuchio/data/storage/identity_pin_store.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_snapshot.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_label_map.dart';
import 'package:miuchio/e2ee/prekey_api.dart';

import '../e2ee/identity_label_map_test_helpers.dart';
import '../secure_store/mock_secure_key_store.dart';

const _userId = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
const _album = '000102030405060708090a0b0c0d0e0f';

Uint8List _k(int b) => Uint8List.fromList(List<int>.filled(32, b));

class _NoApi implements PrekeyApi {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late Directory dir;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('vault');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final bundle = BackupBundle(
    userId: _userId,
    ik: _k(1),
    lk: _k(2),
    spks: {SpkSlot.current: _k(3), SpkSlot.archived: _k(4)},
    spkTs: 1765238400,
    spkConflictTs: 1765238500,
    opks: {0: _k(5), 7: _k(6)},
    identityPublished: true,
    initialOpksPublished: true,
    albumKeys: [BackupAlbumKey(albumHex: _album, epoch: 2, mk: _k(7))],
    trust: BackupTrust(
      pins: {
        '$_album:dG9rZW4=': 'CQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQk='
      },
      verified: const {},
      signers: const {},
      creating: const [],
      authority: const {},
    ),
  );

  test('a restore over old keys leaves exactly the backup and what it keeps',
      () async {
    final store = MockSecureKeyStore();
    await store.initialize();
    final cacheRoot = await loadOrCreateCacheRootKey(store);
    final labels = makeInMemoryLabelMap();
    await labels.load();
    final albums = AlbumKeyStore(store);
    final pins = await IdentityPinStore.open(
        file: File('${dir.path}/pins.kec'), cacheRootKey: cacheRoot);
    final owner = AccountOwnerStore(store);
    await owner.bind(_userId);
    final backup = BackupState(store);

    // Old material, with a duplicate, an unlabelled orphan and an old code
    await labels.set(kLabelIK, (await store.put(kLabelIK, _k(90))).id);
    await labels.set(kLabelLK, (await store.put(kLabelLK, _k(91))).id);
    await store.put(kLabelSpkCurrent, _k(92));
    await store.put('${kLabelOpkPrefix}3', _k(93));
    await store.put('${kLabelOpkPrefix}3', _k(94));
    await store.put('$kAlbumLabelPrefix$_album.mk.9', _k(95));
    await store.put(kBackupCodeLabel, _k(96));
    pins.pin('ffffffffffffffffffffffffffffffff', 'b2xk', _k(97));

    final vault = BackupVault(
      store: store,
      labels: labels,
      albumKeys: albums,
      pins: pins,
      owner: owner,
      backup: backup,
      identity: IdentityService(store: store, labels: labels, api: _NoApi()),
    );
    final code = RecoveryCode.generate();
    await vault.cleanup();
    await vault.install(bundle, code, userId: _userId);
    await vault.reload();

    final stored = [for (final h in await store.list()) h.label]..sort();
    expect(
        stored,
        [
          kCacheRootKeyLabel,
          kAccountOwnerLabel,
          kBackupCodeLabel,
          kLabelIK,
          kLabelLK,
          '$kAlbumLabelPrefix$_album.mk.2',
          '${kLabelOpkPrefix}0',
          '${kLabelOpkPrefix}7',
          kLabelSpkArchived,
          kLabelSpkCurrent,
        ]..sort());
    expect(await loadOrCreateCacheRootKey(store), cacheRoot);
    expect(await owner.read(), _userId);
    expect(await backup.useCode((c, _) async => Uint8List.fromList(c.bytes)),
        code.bytes);
    expect(await labels.isCatchUpFirst(), isTrue);

    final again = await readBackupBundle(
        userId: _userId,
        store: store,
        labels: labels,
        albumKeys: albums,
        pins: pins);
    expect(again.encode(), bundle.encode());
  });
}
