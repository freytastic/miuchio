import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/activity/activity_times.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/e2ee/sealed_time.dart';

import '../../_sodium_setup.dart';
import '../../secure_store/mock_secure_key_store.dart';

Uint8List _fill(int n, int v) => Uint8List.fromList(List.filled(n, v));

Future<AlbumKeyStore> _keys() async {
  final store = MockSecureKeyStore();
  await store.initialize();
  final keys = AlbumKeyStore(store);
  await keys.initialize();
  return keys;
}

void main() {
  const albumId = '11111111-1111-1111-1111-111111111111';
  const mediaId = '22222222-2222-2222-2222-222222222222';
  final album = uuidToBytes(albumId)!;
  final token = _fill(32, 7);
  final noticed = DateTime.utc(2026, 12, 30, 18, 30, 5);
  late AlbumKeyStore keys;
  late ActivityTimes times;

  setUpAll(ensureSodium);

  setUp(() async {
    keys = await _keys();
    await keys.install(album, 0, _fill(32, 1));
    times = ActivityTimes(
        keys: keys,
        createdAt: (_) => DateTime.utc(2026, 12, 1),
        now: () => noticed);
  });

  Future<MemberJoined> joined(DateTime at) async => MemberJoined(
        id: 'j',
        albumId: albumId,
        at: noticed,
        memberToken: base64.encode(token),
        sealedAt: (
          of: base64.encode(token),
          wire: await SealedTime.member(token).seal(keys, album, 0, at)
        ),
      );

  test('a join moves from when it was noticed to when it happened', () async {
    final e = await times.open(await joined(DateTime.utc(2026, 12, 29, 9, 41)));

    expect(e!.at, DateTime.utc(2026, 12, 29, 9, 41));
    expect(e.exact, isTrue);
    expect(e.sealedAt, isNull);
  });

  test('a time that cannot be true is left out', () async {
    expect(await times.open(await joined(DateTime.utc(2027, 1, 2))), isNull);
    expect(await times.open(await joined(DateTime.utc(2020))), isNull);
  });

  test('without the album key the row waits', () async {
    final e = await joined(DateTime.utc(2026, 12, 29, 9, 41));
    final early = ActivityTimes(
        keys: await _keys(), createdAt: (_) => DateTime.utc(2026, 12, 1));

    expect(await early.open(e), isNull);
    expect(e.sealedAt, isNotNull);
  });

  test('photos take the time of the newest one', () async {
    final at = DateTime.utc(2026, 12, 30, 14, 7);
    final record = MediaRecord(
      id: mediaId,
      albumId: albumId,
      uploaderToken: 'noor',
      wrapNonce: Uint8List(12),
      wrapTagCT: Uint8List(48),
      epochTag: 0,
      blobSize: 1,
      blobSha256: Uint8List(32),
      mediaType: 'photo',
      mimeType: null,
      createdAt: DateTime.utc(2026, 12, 30, 14),
      timeCt: await SealedTime.photo(uuidToBytes(mediaId)!)
          .seal(keys, album, 0, at),
    );
    final e = await times.open(PhotosAdded(
        id: 'p',
        albumId: albumId,
        at: record.createdAt,
        count: 3,
        uploaderToken: 'noor',
        previews: [MediaRecord.fromJson(record.toJson())])) as PhotosAdded;

    expect(e.at, at);
    expect(e.count, 3);
    expect(e.exact, isTrue);
    expect(await times.photo(record), at);
  });
}
