import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/sealed_time.dart';

import '../_sodium_setup.dart';
import '../secure_store/mock_secure_key_store.dart';

Uint8List _fill(int n, int v) => Uint8List.fromList(List.filled(n, v));

void main() {
  final album = _fill(16, 0xA1);
  final at = DateTime.utc(2026, 12, 30, 14, 7, 42);
  final minute = DateTime.utc(2026, 12, 30, 14, 7).millisecondsSinceEpoch ~/ 1000;
  late AlbumKeyStore keys;

  setUpAll(ensureSodium);

  setUp(() async {
    final store = MockSecureKeyStore();
    await store.initialize();
    keys = AlbumKeyStore(store);
    await keys.initialize();
    await keys.install(album, 0, _fill(32, 1));
  });

  test('keeps the minute, never the second, in a blob of one size', () async {
    final photo = SealedTime.photo(_fill(16, 2));
    final wire = await photo.seal(keys, album, 0, at);

    expect(wire, hasLength(SealedTime.length));
    expect(await photo.open(keys, album, wire), minute);
  });

  test('opens after the album changed its key', () async {
    final member = SealedTime.member(_fill(32, 3));
    final wire = await member.seal(keys, album, 0, at);
    await keys.install(album, 1, _fill(32, 9));

    expect(await member.open(keys, album, wire), minute);
  });

  test('one photo or member cannot carry the time of another', () async {
    final id = _fill(16, 2);
    final wire = await SealedTime.photo(id).seal(keys, album, 0, at);

    expect(await SealedTime.photo(_fill(16, 3)).open(keys, album, wire), isNull);
    expect(await SealedTime.member(id).open(keys, album, wire), isNull);
  });
}
