import 'dart:typed_data';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/wire_format.dart';

import 'handle.dart';

// Recovery code, backup key and the sealed backup file. Every constant here is
// frozen: changing one makes every saved recovery code useless

const int kRecoveryCodeBytes = 32;
// 52 chars carry 260 bits, the last 4 are always zero
const int kRecoveryCodeChars = 52;
const int kRecoveryCodeGroup = 4;
const int kBackupPadBlock = 16 * 1024;

final Uint8List _kBackupKeyInfo =
    Uint8List.fromList('miuchio-backup-key-v1'.codeUnits);
final Uint8List _kBackupAadPrefix =
    Uint8List.fromList('miuchio-backup-v1'.codeUnits);

class InvalidRecoveryCode implements Exception {
  const InvalidRecoveryCode();
  @override
  String toString() => 'InvalidRecoveryCode';
}

// A wrong code, a damaged file and a forged file are deliberately one error
class BackupUnreadable implements Exception {
  const BackupUnreadable();
  @override
  String toString() => 'BackupUnreadable';
}

class RecoveryCode {
  final Uint8List bytes;

  RecoveryCode._(this.bytes);

  factory RecoveryCode.generate() =>
      RecoveryCode._(Csprng.bytes(kRecoveryCodeBytes));

  factory RecoveryCode.fromBytes(Uint8List bytes) {
    if (bytes.length != kRecoveryCodeBytes) throw const InvalidRecoveryCode();
    return RecoveryCode._(Uint8List.fromList(bytes));
  }

  // Refuses anything but exactly 52 alphabet chars with zero trailing bits
  factory RecoveryCode.parse(String input) {
    final String folded;
    try {
      folded = foldCrockford(input, kRecoveryCodeChars, 'recovery code');
    } on FormatException {
      throw const InvalidRecoveryCode();
    }
    final out = Uint8List(kRecoveryCodeBytes);
    var acc = 0;
    var bits = 0;
    var o = 0;
    for (final c in folded.codeUnits) {
      acc = (acc << 5) | kCrockfordAlphabet.indexOf(String.fromCharCode(c));
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        out[o++] = (acc >> bits) & 0xff;
        acc &= (1 << bits) - 1;
      }
    }
    if (o != kRecoveryCodeBytes || acc != 0) throw const InvalidRecoveryCode();
    return RecoveryCode._(out);
  }

  String get canonical {
    final sb = StringBuffer();
    var acc = 0;
    var bits = 0;
    for (final b in bytes) {
      acc = (acc << 8) | b;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        sb.write(kCrockfordAlphabet[(acc >> bits) & 0x1f]);
      }
      acc &= (1 << bits) - 1;
    }
    sb.write(kCrockfordAlphabet[(acc << (5 - bits)) & 0x1f]);
    return sb.toString();
  }

  List<String> get groups {
    final c = canonical;
    return [
      for (var i = 0; i < c.length; i += kRecoveryCodeGroup)
        c.substring(i, i + kRecoveryCodeGroup),
    ];
  }

  String get display => groups.join('-');

  Future<Uint8List> backupKey() => Hkdf.derive(
        ikm: bytes,
        salt: Uint8List(0),
        info: _kBackupKeyInfo,
        length: 32,
      );

  void zero() => bytes.fillRange(0, bytes.length, 0);
}

// 0x80 then zeros up to the next multiple of the block
Uint8List padBackup(Uint8List plaintext) {
  final total =
      ((plaintext.length + 1 + kBackupPadBlock - 1) ~/ kBackupPadBlock) *
          kBackupPadBlock;
  final out = Uint8List(total);
  out.setRange(0, plaintext.length, plaintext);
  out[plaintext.length] = 0x80;
  return out;
}

Uint8List unpadBackup(Uint8List padded) {
  if (padded.isEmpty || padded.length % kBackupPadBlock != 0) {
    throw const BackupUnreadable();
  }
  var i = padded.length - 1;
  while (i >= 0 && padded[i] == 0x00) {
    i--;
  }
  if (i < 0 || padded[i] != 0x80 || padded.length - i > kBackupPadBlock) {
    throw const BackupUnreadable();
  }
  return Uint8List.sublistView(padded, 0, i);
}

Uint8List _aad(Uint8List userId) {
  if (userId.length != 16) {
    throw ArgumentError('userId must be 16 bytes, got ${userId.length}');
  }
  return Uint8List.fromList([..._kBackupAadPrefix, ...userId]);
}

Future<Uint8List> sealBackup({
  required Uint8List key,
  required Uint8List userId,
  required Uint8List plaintext,
}) {
  final padded = padBackup(plaintext);
  return Aead.encrypt(
          version: kVerAesGcm, key: key, plaintext: padded, aad: _aad(userId))
      .whenComplete(() => padded.fillRange(0, padded.length, 0));
}

// Only VER 0x01 is a backup, whatever else the shared helper accepts
Future<Uint8List> openBackup({
  required Uint8List key,
  required Uint8List userId,
  required Uint8List wire,
}) async {
  if (wire.length < kHeaderLen + kBackupPadBlock || wire[0] != kVerAesGcm) {
    throw const BackupUnreadable();
  }
  final Uint8List padded;
  try {
    padded = await Aead.decrypt(wire: wire, key: key, aad: _aad(userId));
  } on AeadAuthFailed {
    throw const BackupUnreadable();
  }
  try {
    return Uint8List.fromList(unpadBackup(padded));
  } finally {
    padded.fillRange(0, padded.length, 0);
  }
}
