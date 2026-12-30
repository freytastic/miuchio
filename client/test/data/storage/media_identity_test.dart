import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/storage/media_cache_key.dart';
import 'package:miuchio/data/storage/media_sealed_cache.dart';
import 'package:miuchio/data/upload_marks.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _sha(int b) => Uint8List(32)..fillRange(0, 32, b);

MediaRecord _rec({String? upload = 'u1', int blob = 1, int thumb = 2}) =>
    MediaRecord(
      id: 'm',
      albumId: 'a',
      uploaderToken: 'tok',
      wrapNonce: Uint8List(12),
      wrapTagCT: Uint8List(48),
      epochTag: 0,
      blobSize: 1,
      blobSha256: _sha(blob),
      mediaType: 'photo',
      mimeType: null,
      createdAt: DateTime.utc(2026),
      thumbWrapNonce: Uint8List(12),
      thumbWrapTagCT: Uint8List(48),
      thumbSize: 1,
      thumbSha256: _sha(thumb),
      uploadId: upload,
    );

MediaCacheKey _thumb(MediaRecord r) => MediaCacheKey.of(r, CacheAsset.thumb);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;
  late MediaSealedCache cache;
  final photo = Uint8List.fromList([1, 2, 3]);

  Future<MediaSealedCache> open() =>
      MediaSealedCache.open(rootDir: dir, cacheRootKey: Uint8List(32));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('miuchio_identity');
    cache = await open();
  });

  tearDown(() async {
    await cache.close();
    dir.deleteSync(recursive: true);
  });

  test('a replacement under the same id never reads the old photo', () async {
    final old = _rec();
    final now = _rec(upload: 'u2', blob: 7, thumb: 8);
    await cache.reconcileAlbum('a', [old]);
    await cache.writeBlob(_thumb(old), photo);

    await cache.reconcileAlbum('a', [now]);
    expect(await cache.readBlob(_thumb(now)), isNull);
    expect(await cache.readBlob(_thumb(old)), isNull);

    expect(await cache.fillRecord(old), isFalse,
        reason: 'a slow download of the old upload may not take the slot back');
    expect((await cache.readRecord('m'))!.uploadId, 'u2');
  });

  test('learning more about the same upload keeps its files', () async {
    final preview = _rec(upload: null, blob: 0);
    await cache.writeRecordIfAbsent(preview);
    await cache.writeBlob(_thumb(preview), photo);
    await cache.writeRecord(_rec(upload: null));
    await cache.reconcileAlbum('a', [_rec()]);
    expect(await cache.readBlob(_thumb(_rec())), photo);
  });

  test('a delete mark hides its own upload and not the next one', () async {
    await cache.reconcileAlbum('a', [_rec()]);
    await cache.markDeleted('a', 'm', 'u1');
    await cache.reconcileAlbum('a', [_rec()]);
    expect(await cache.listRecordsForAlbum('a'), isEmpty);

    final next = _rec(upload: 'u2', blob: 7, thumb: 8);
    await cache.reconcileAlbum('a', [next]);
    await cache.writeBlob(_thumb(next), photo);
    expect((await cache.listRecordsForAlbum('a')).single.uploadId, 'u2');

    await cache.close();
    cache = await open();
    expect(await cache.readBlob(_thumb(next)), photo,
        reason: 'the startup sweep leaves the later upload alone');

    final marks = UploadMarks()..add('m', 'u1');
    expect(marks.covers('m', 'u1'), isTrue);
    expect(marks.covers('m', 'u2'), isFalse);
    expect(marks.add('m', null), isFalse);
  });

  test('a late delete of the first upload leaves the second alone', () async {
    final next = _rec(upload: 'u2', blob: 7, thumb: 8);
    await cache.reconcileAlbum('a', [next]);
    await cache.writeBlob(_thumb(next), photo);
    await cache.setCovers('a', ['m']);
    await cache.markDeleted('a', 'm', 'u1');
    expect((await cache.readRecord('m'))!.uploadId, 'u2');
    expect(await cache.readBlob(_thumb(next)), photo);
    expect(await cache.coversFor('a'), ['m']);

    await cache.markDeleted('a', 'm', 'u2');
    expect(await cache.readRecord('m'), isNull);
  });

  test('an unbound file opens only for the upload its row names', () async {
    await cache.reconcileAlbum('a', [_rec()]);
    const unbound = MediaCacheKey(
        albumId: 'a', mediaId: 'm', epochTag: 0, asset: CacheAsset.thumb);
    await cache.writeBlob(unbound, photo);
    expect(await cache.readBlob(_thumb(_rec(thumb: 9))), isNull);
    await cache.writeBlob(unbound, photo);
    expect(await cache.readBlob(_thumb(_rec())), photo);
  });

  test('photos and delete marks saved by the previous version carry over',
      () async {
    await cache.close();
    final path = p.join(dir.path, 'records.db');
    await deleteDatabase(path);
    final old = await openDatabase(path, version: 7, onCreate: (db, _) async {
      await db.execute('CREATE TABLE media_records (media_id TEXT PRIMARY KEY, '
          'album_id TEXT NOT NULL, record_json TEXT NOT NULL, '
          'blob_bytes INTEGER NOT NULL DEFAULT 0, '
          'thumb_bytes INTEGER NOT NULL DEFAULT 0, '
          'last_access INTEGER NOT NULL, sort_index INTEGER NOT NULL DEFAULT 0)');
      await db.execute('CREATE TABLE album_covers (album_id TEXT NOT NULL, '
          'media_id TEXT NOT NULL, slot INTEGER NOT NULL, '
          'PRIMARY KEY (album_id, slot))');
      await db.execute('CREATE TABLE deleted_media (media_id TEXT PRIMARY KEY, '
          'album_id TEXT NOT NULL, deleted_at INTEGER NOT NULL)');
      await db.insert('media_records', {
        'media_id': 'm',
        'album_id': 'a',
        'record_json': jsonEncode(_rec().toJson()),
        'last_access': 1,
      });
      await db.insert('deleted_media', {
        'media_id': 'gone',
        'album_id': 'a',
        'deleted_at': DateTime.now().millisecondsSinceEpoch,
      });
    });
    await old.close();

    cache = await open();
    // An empty digest seals exactly as the previous version did
    await cache.writeBlob(
        const MediaCacheKey(
            albumId: 'a', mediaId: 'm', epochTag: 0, asset: CacheAsset.thumb),
        photo);
    expect(await cache.readBlob(_thumb(_rec())), photo);

    // Closing waits for the file to be sealed to its upload
    await cache.close();
    cache = await open();
    expect(await cache.readBlob(_thumb(_rec())), photo);
    expect(await cache.readBlob(_thumb(_rec(thumb: 9))), isNull);

    final stale = MediaRecord.fromJson(_rec().toJson()..['id'] = 'gone');
    await cache.writeRecord(stale);
    expect(await cache.readRecord('gone'), isNull);
  });
}
