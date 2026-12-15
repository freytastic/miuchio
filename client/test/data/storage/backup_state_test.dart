import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/storage/backup_state.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';

import '../../secure_store/mock_secure_key_store.dart';

void main() {
  test(
      'a refused second change preserves the code for an unconfirmed live file',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = MockSecureKeyStore();
    await store.initialize();
    final state = BackupState(store);
    final old = RecoveryCode.generate();
    final pending = RecoveryCode.generate();
    final second = RecoveryCode.generate();
    final account = Uint8List(16);
    final contents = Uint8List.fromList([1, 2, 3]);

    await state.saveCode(old);
    await state.savePendingCode(pending);
    final live = await state.useCode((code, _) async {
      final key = await code.backupKey();
      try {
        return await sealBackup(key: key, userId: account, plaintext: contents);
      } finally {
        key.fillRange(0, key.length, 0);
      }
    });

    // The server accepted this file, but its confirmation never arrived
    await expectLater(state.savePendingCode(second), throwsStateError);

    final restarted = BackupState(store);
    final opened = await restarted.useCode((code, _) async {
      final key = await code.backupKey();
      try {
        return await openBackup(key: key, userId: account, wire: live);
      } finally {
        key.fillRange(0, key.length, 0);
      }
    });
    expect(opened, contents);
    expect(await restarted.hasPendingCode(), isTrue);

    final current = (await store.list(labelPrefix: kBackupCodeLabel))
        .singleWhere((h) => h.label == kBackupCodeLabel);
    await store.use(current, (bytes) async => expect(bytes, old.bytes));
  });

  test('promoting makes the pending code the only current one', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = MockSecureKeyStore();
    await store.initialize();
    final state = BackupState(store);
    final old = RecoveryCode.generate();
    final fresh = RecoveryCode.generate();

    Future<(Uint8List, String?)> using() =>
        state.useCode((c, id) async => (Uint8List.fromList(c.bytes), id));

    await state.saveCode(old);
    await state.savePendingCode(fresh);
    final (lockedWith, pendingId) = await using();
    expect(lockedWith, fresh.bytes);

    await state.promotePendingCode(pendingId!);
    final (current, noPending) = await using();
    expect(current, fresh.bytes);
    expect(noPending, isNull);
    expect(await state.hasPendingCode(), isFalse);
    expect([
      for (final h in await store.list(labelPrefix: kBackupCodeLabel)) h.label
    ], [
      kBackupCodeLabel
    ]);
  });
}
