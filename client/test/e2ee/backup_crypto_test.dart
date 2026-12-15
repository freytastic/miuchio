import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:test/test.dart';

// Read relative to client/, like the other KAT tests
const String _katFile = '../test_vectors/backup_kat.json';

Uint8List _hex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16),
    ]);

String _toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final kat = jsonDecode(File(_katFile).readAsStringSync()) as Map;

  group('recovery code', () {
    for (final tv in (kat['recovery_code'] as List).cast<Map>()) {
      test('encodes and derives ${tv['canonical']}', () async {
        final code = RecoveryCode.fromBytes(_hex(tv['bytes_hex'] as String));
        expect(code.canonical, tv['canonical']);
        expect(code.display, tv['display']);
        expect(RecoveryCode.parse(code.display).bytes, code.bytes);
        expect(_toHex(await code.backupKey()), tv['backup_key_hex']);
      });
    }

    for (final tv in (kat['recovery_code_parse'] as List).cast<Map>()) {
      test('reads ${tv['name']}', () {
        expect(_toHex(RecoveryCode.parse(tv['input'] as String).bytes),
            tv['bytes_hex']);
      });
    }

    for (final tv in (kat['recovery_code_invalid'] as List).cast<Map>()) {
      test('refuses ${tv['name']}', () {
        expect(() => RecoveryCode.parse(tv['input'] as String),
            throwsA(isA<InvalidRecoveryCode>()));
      });
    }
  });

  group('padding', () {
    for (final tv in (kat['padding'] as List).cast<Map>()) {
      test('pads ${tv['plaintext_len']} bytes', () {
        final n = tv['plaintext_len'] as int;
        final pt = Uint8List(n)..fillRange(0, n, 0x41);
        final padded = padBackup(pt);
        expect(padded.length, tv['padded_len']);
        expect(unpadBackup(padded), pt);
      });
    }

    test('refuses a missing marker, a wrong length and an overlong pad', () {
      final good = padBackup(Uint8List.fromList([1, 2, 3]));
      final noMarker = Uint8List.fromList(good)..[3] = 0;
      for (final bad in [
        noMarker,
        Uint8List.sublistView(good, 0, good.length - 1),
        Uint8List(kBackupPadBlock * 2)..[0] = 0x80,
      ]) {
        expect(() => unpadBackup(bad), throwsA(isA<BackupUnreadable>()));
      }
    });
  });

  group('sealed file', () {
    final tv = (kat['sealed_file'] as List).cast<Map>().single;
    final code = RecoveryCode.fromBytes(_hex(tv['code_bytes_hex'] as String));
    final userId = _hex(tv['user_id_hex'] as String);
    final file = _hex(tv['file_hex'] as String);

    test('opens the fixed file', () async {
      final pt = await openBackup(
          key: await code.backupKey(), userId: userId, wire: file);
      expect(_toHex(pt), tv['plaintext_hex']);
    });

    test('round trips', () async {
      final key = await code.backupKey();
      final pt = Uint8List.fromList(utf8.encode('{"k":"v"}'));
      final sealed = await sealBackup(key: key, userId: userId, plaintext: pt);
      expect(sealed.length, 1 + 12 + 16 + kBackupPadBlock);
      expect(await openBackup(key: key, userId: userId, wire: sealed), pt);
    });

    test('refuses another code, another account, damage and other versions',
        () async {
      final key = await code.backupKey();
      final otherKey = await RecoveryCode.generate().backupKey();
      final otherUser = Uint8List.fromList(userId)..[0] ^= 1;
      final damaged = Uint8List.fromList(file)..[file.length - 1] ^= 1;
      final chacha = Uint8List.fromList(file)..[0] = 0x02;
      for (final (k, u, w) in [
        (otherKey, userId, file),
        (key, otherUser, file),
        (key, userId, damaged),
        (key, userId, chacha),
        (key, userId, Uint8List.sublistView(file, 0, 29)),
      ]) {
        await expectLater(openBackup(key: k, userId: u, wire: w),
            throwsA(isA<BackupUnreadable>()));
      }
    });
  });
}
