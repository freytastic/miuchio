import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/wire_format.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/diagnostics/trace.dart';
import 'package:miuchio/domain/albums/album_cleanup.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'media_cache_key.dart';
import 'media_catalog.dart';

// Seals cached plaintext to its media and asset slot under the device cache key

const String _formatSentinel = 'format_v3';

const String _createAlbums = '''
  CREATE TABLE albums (
    album_id   TEXT PRIMARY KEY,
    album_json TEXT NOT NULL,
    sort_index INTEGER NOT NULL
  )
''';

// Albums whose local data must still be wiped, kept until a wipe finishes
const String _createAlbumCleanup = '''
  CREATE TABLE album_cleanup (
    album_id  TEXT PRIMARY KEY,
    confirmed INTEGER NOT NULL,
    version   INTEGER NOT NULL DEFAULT 0
  )
''';

// Pins visible shelf thumbnails during eviction
const String _createCovers = '''
  CREATE TABLE album_covers (
    album_id TEXT NOT NULL,
    media_id TEXT NOT NULL,
    slot     INTEGER NOT NULL,
    PRIMARY KEY (album_id, slot)
  )
''';

// Server confirmed deletions. Unlike invalidate, which only frees space, no
// later write can restore these, even after a restart. A mark names the upload
// so it cannot hide a later one, an empty upload_id covers them all
const String _createDeletedUploads = '''
  CREATE TABLE deleted_uploads (
    media_id   TEXT NOT NULL,
    upload_id  TEXT NOT NULL,
    album_id   TEXT NOT NULL,
    deleted_at INTEGER NOT NULL,
    PRIMARY KEY (media_id, upload_id)
  )
''';

// Any listing or download that could carry a deleted photo is long finished
const Duration _deletedMarkLifetime = Duration(days: 30);

const String _notDeleted = 'NOT EXISTS (SELECT 1 FROM deleted_uploads '
    "WHERE media_id = ? AND (upload_id = '' OR ? = '' OR upload_id = ?))";

List<Object?> _marksOf(String mediaId, String? uploadId) =>
    [mediaId, uploadId ?? '', uploadId ?? ''];

// Which upload a row's files belong to, compared before the row is replaced
// Previews leave out the upload and the full file's hash
String _identityOf(MediaRecord r) => [
      r.epochTag,
      r.thumbSha256 == null ? '-' : base64.encode(r.thumbSha256!),
      r.uploadId ?? '',
      if (r.blobSha256.any((b) => b != 0)) base64.encode(r.blobSha256) else '',
    ].join('|');

bool _replaces(String now, String? was) {
  if (was == null || now == was) return false;
  final a = now.split('|'), b = was.split('|');
  bool known(int i) => a[i].isNotEmpty && b[i].isNotEmpty;
  return a[0] != b[0] ||
      a[1] != b[1] ||
      known(2) && a[2] != b[2] ||
      known(3) && a[3] != b[3];
}

// An upload unknown on either side never counts as another one
bool _isOtherUpload(String? identity, String? uploadId) {
  final held = identity?.split('|')[2] ?? '';
  return uploadId != null && held.isNotEmpty && held != uploadId;
}

// Rows written before the column hold only the record
String? _storedIdentity(Map<String, Object?> row) {
  final identity = row['identity'] as String;
  if (identity.isNotEmpty) return identity;
  final json = row['legacy'] as String?;
  if (json == null || json.length <= 2) return null;
  try {
    return _identityOf(
        MediaRecord.fromJson(jsonDecode(json) as Map<String, dynamic>));
  } catch (_) {
    return null;
  }
}

const String _identityColumns = 'media_id, identity, '
    "CASE WHEN identity = '' THEN record_json END AS legacy";

class MediaSealedCache
    implements MediaCatalog, AlbumCatalog, AlbumCleanupStore {
  // Full photos are disposable while the database and thumbnails are durable
  final Directory _root;
  final Directory _durableRoot;
  final Database _db;
  final Uint8List _cacheKey;
  // Full photos and thumbnails have independent eviction budgets
  final int budgetBytes;
  final int durableBudgetBytes;

  MediaSealedCache._(this._root, this._durableRoot, this._db, this._cacheKey,
      this.budgetBytes, this.durableBudgetBytes);

  static Future<MediaSealedCache> open({
    Directory? rootDir,
    Directory? durableDir,
    required Uint8List cacheRootKey,
    int budgetBytes = 1024 * 1024 * 1024,
    int durableBudgetBytes = 512 * 1024 * 1024,
    // Tests move the clock to expire deletion marks
    DateTime Function() now = DateTime.now,
  }) async {
    // getApplicationCacheDirectory : Android app cache dir (covered by
    // allowBackup="false" in the manifest) / iOS Library/Caches (excluded from
    // iCloud backup by OS default). Sealed blobs never reach cloud backup
    final root = rootDir ??
        Directory(p.join(
            (await getApplicationCacheDirectory()).path, 'miuchio_media'));
    if (!root.existsSync()) root.createSync(recursive: true);
    // prepareInstall excludes Application Support from iOS backup
    // Tests passing only rootDir keep the legacy single root layout
    final durable = durableDir ??
        (rootDir ??
            Directory(p.join((await getApplicationSupportDirectory()).path,
                'miuchio_vault')));
    if (!durable.existsSync()) durable.createSync(recursive: true);
    final db = await openDatabase(
      p.join(durable.path, 'records.db'),
      version: 8,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE media_records (
            media_id    TEXT PRIMARY KEY,
            album_id    TEXT NOT NULL,
            record_json TEXT NOT NULL,
            blob_bytes  INTEGER NOT NULL DEFAULT 0,
            thumb_bytes INTEGER NOT NULL DEFAULT 0,
            last_access INTEGER NOT NULL,
            sort_index  INTEGER NOT NULL DEFAULT 0,
            identity    TEXT NOT NULL DEFAULT ''
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_records_album ON media_records(album_id)');
        await db.execute(
            'CREATE INDEX idx_records_access ON media_records(last_access)');
        await db.execute(_createCovers);
        await db.execute(_createAlbums);
        await db.execute(_createAlbumCleanup);
        await db.execute(_createDeletedUploads);
      },
      onUpgrade: (db, from, to) async {
        if (from < 2) await db.execute(_createCovers);
        // created_at is only hour precise, so persist explicit server order
        if (from < 3) {
          await db.execute('ALTER TABLE media_records '
              'ADD COLUMN sort_index INTEGER NOT NULL DEFAULT 0');
        }
        if (from < 4) await db.execute(_createAlbums);
        if (from < 5) await db.execute(_createAlbumCleanup);
        if (from == 5) {
          await db.execute('ALTER TABLE album_cleanup '
              'ADD COLUMN version INTEGER NOT NULL DEFAULT 0');
        }
        if (from < 8) {
          await db.execute(_createDeletedUploads);
          await db.execute('ALTER TABLE media_records '
              "ADD COLUMN identity TEXT NOT NULL DEFAULT ''");
        }
        if (from == 7) {
          await db.execute('INSERT INTO deleted_uploads '
              "SELECT media_id, '', album_id, deleted_at FROM deleted_media");
          await db.execute('DROP TABLE deleted_media');
        }
      },
    );
    final cache = MediaSealedCache._(
        root, durable, db, cacheRootKey, budgetBytes, durableBudgetBytes);
    await cache._migrateIfNeeded();
    await cache._sweepDeleted(now());
    return cache;
  }

  Future<void> close() async {
    await Future.wait(_rebinds.toList());
    await _flushTouches();
    await _db.close();
  }

  // Access times only order eviction, so they are batched off the display path
  final Set<String> _touched = {};
  Timer? _touchTimer;
  static const Duration _touchDelay = Duration(seconds: 2);
  static const int _touchChunk = 500;

  void _touch(String mediaId) {
    _touched.add(mediaId);
    _touchTimer ??= Timer(_touchDelay, () => unawaited(_flushTouches()));
  }

  Future<void> _flushTouches() async {
    _touchTimer?.cancel();
    _touchTimer = null;
    if (_touched.isEmpty) return;
    final ids = _touched.toList();
    _touched.clear();
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      await _db.transaction((txn) async {
        for (var i = 0; i < ids.length; i += _touchChunk) {
          final chunk = ids.sublist(i, math.min(i + _touchChunk, ids.length));
          await txn.rawUpdate(
            'UPDATE media_records SET last_access = ? WHERE media_id IN '
            '(${List.filled(chunk.length, '?').join(', ')})',
            [now, ...chunk],
          );
        }
      });
    } catch (_) {
      // A lost access time only shifts eviction order
    }
  }

  @override
  Future<List<AlbumModel>> loadAlbums() async {
    final rows = await _db.query('albums',
        columns: ['album_json'], orderBy: 'sort_index ASC');
    final out = <AlbumModel>[];
    for (final row in rows) {
      try {
        out.add(AlbumModel.fromJson(
            jsonDecode(row['album_json'] as String) as Map<String, dynamic>));
      } catch (_) {
        // One unreadable row must not cost the whole shelf
      }
    }
    return out;
  }

  @override
  Future<Map<String, CleanupRecord>> pending() async {
    final rows = await _db.query('album_cleanup');
    return {
      for (final r in rows)
        r['album_id'] as String: (
          confirmed: (r['confirmed'] as int) != 0,
          version: r['version'] as int,
        ),
    };
  }

  // Avoids UPSERT, which older Android SQLite lacks
  @override
  Future<void> put(String albumId, {required bool confirmed}) async {
    await _db.transaction((txn) async {
      await txn.rawInsert(
        'INSERT OR IGNORE INTO album_cleanup (album_id, confirmed, version) '
        'VALUES (?, 0, -1)',
        [albumId],
      );
      await txn.rawUpdate(
        'UPDATE album_cleanup SET confirmed = MAX(confirmed, ?), '
        'version = version + 1 WHERE album_id = ?',
        [confirmed ? 1 : 0, albumId],
      );
    });
  }

  @override
  Future<void> removeIfUnchanged(String albumId, int version) async {
    await _db.delete('album_cleanup',
        where: 'album_id = ? AND version = ?', whereArgs: [albumId, version]);
  }

  @override
  Future<void> dropAlbum(String albumId) async {
    await _db.delete('albums', where: 'album_id = ?', whereArgs: [albumId]);
  }

  @override
  Future<void> saveAlbums(List<AlbumModel> albums) async {
    await _db.transaction((txn) async {
      await txn.delete('albums');
      for (var i = 0; i < albums.length; i++) {
        await txn.insert('albums', {
          'album_id': albums[i].id,
          'album_json': jsonEncode(albums[i].toJson()),
          'sort_index': i,
        });
      }
    });
  }

  // Older layouts are wiped rather than read, which also recovers from a lost
  // key sentinel
  Future<void> _migrateIfNeeded() async {
    final sentinel = File(p.join(_durableRoot.path, _formatSentinel));
    if (sentinel.existsSync()) return;
    await _db.delete('media_records');
    await _db.delete('album_covers');
    for (final dir in {_root.path, _durableRoot.path}) {
      final d = Directory(dir);
      if (!d.existsSync()) continue;
      for (final e in d.listSync()) {
        if (e is File && _isBlobFile(e.path)) e.deleteSync();
      }
    }
    sentinel.writeAsStringSync('3');
  }

  static bool _isBlobFile(String path) =>
      path.endsWith('.kec') || path.endsWith('.bin') || path.endsWith('.tmp');

  Uint8List _aad(MediaCacheKey k, {bool bound = true}) => Uint8List.fromList(
        utf8.encode(k.mediaId) +
            utf8.encode(k.asset == CacheAsset.thumb ? 'thumb' : 'file') +
            utf8.encode(bound ? k.digest : ''),
      );

  // Thumbnails stay durable for offline rendering
  Directory _rootFor(CacheAsset asset) =>
      asset == CacheAsset.thumb ? _durableRoot : _root;

  File _blobFile(MediaCacheKey k) =>
      File(p.join(_rootFor(k.asset).path, k.diskFilename));

  Future<MediaRecord?> readRecord(String mediaId) async {
    final rows = await _db.query('media_records',
        columns: ['record_json'],
        where: 'media_id = ?',
        whereArgs: [mediaId],
        limit: 1);
    if (rows.isEmpty) return null;
    // A bytes only placeholder is not a complete record
    final raw = rows.first['record_json'] as String;
    if (raw.length <= 2) return null;
    try {
      return MediaRecord.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // Ignore byte accounting placeholders without render metadata
  @override
  Future<List<MediaRecord>> listRecordsForAlbum(String albumId,
      {int? limit, int offset = 0}) async {
    final rows = await _db.query('media_records',
        columns: ['record_json'],
        where: 'album_id = ? AND length(record_json) > 2',
        whereArgs: [albumId],
        orderBy: 'sort_index ASC',
        limit: limit,
        offset: limit == null ? null : offset);
    final out = <MediaRecord>[];
    for (final row in rows) {
      try {
        out.add(MediaRecord.fromJson(
            jsonDecode(row['record_json'] as String) as Map<String, dynamic>));
      } catch (_) {
        // Keep one corrupt row from hiding the rest of the album
      }
    }
    return out;
  }

  @override
  Future<void> reconcileAlbum(String albumId, List<MediaRecord> records) async {
    final clears = _clears[albumId];
    final keep = {for (final r in records) r.id};
    final existing = await _db.rawQuery(
        'SELECT $_identityColumns FROM media_records WHERE album_id = ?',
        [albumId]);
    final was = {
      for (final row in existing)
        row['media_id'] as String: _storedIdentity(row),
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      if (_clears[albumId] != clears) return;
      for (var i = 0; i < records.length; i++) {
        final r = records[i];
        final json = jsonEncode(r.toJson());
        final identity = _identityOf(r);
        await txn.rawInsert(
          'INSERT OR IGNORE INTO media_records '
          '(media_id, album_id, record_json, last_access, sort_index, identity) '
          'SELECT ?, ?, ?, ?, ?, ? WHERE $_notDeleted',
          [r.id, albumId, json, now, i, identity, ..._marksOf(r.id, r.uploadId)],
        );
        // A listing is not a view, so it must not refresh the LRU timestamp
        final updated = await txn.rawUpdate(
          'UPDATE media_records SET album_id = ?, record_json = ?, '
          'sort_index = ?, identity = ? WHERE media_id = ? AND $_notDeleted',
          [albumId, json, i, identity, r.id, ..._marksOf(r.id, r.uploadId)],
        );
        if (updated > 0 && _replaces(identity, was[r.id])) {
          await _dropFiles(txn, r.id);
        }
      }
    });

    for (final id in was.keys) {
      if (!keep.contains(id)) await invalidate(id);
    }
  }

  // Preserve byte accounting without REPLACE or API 30 only UPSERT syntax
  Future<void> writeRecord(MediaRecord r) => _writeRecord(r, replace: true);

  // A finished download may not take the slot back from a newer upload, false
  // then means its bytes must not be written either
  Future<bool> fillRecord(MediaRecord r) => _writeRecord(r, replace: false);

  Future<bool> _writeRecord(MediaRecord r, {required bool replace}) async {
    final json = jsonEncode(r.toJson());
    final identity = _identityOf(r);
    final now = DateTime.now().millisecondsSinceEpoch;
    final marks = _marksOf(r.id, r.uploadId);
    return _db.transaction((txn) async {
      final rows = await txn.rawQuery(
          'SELECT $_identityColumns FROM media_records WHERE media_id = ?',
          [r.id]);
      final replaced = rows.isNotEmpty &&
          _replaces(identity, _storedIdentity(rows.first));
      if (replaced && !replace) return false;
      // New arrivals stay first until the next server reconciliation
      await txn.rawInsert(
        'INSERT OR IGNORE INTO media_records '
        '(media_id, album_id, record_json, last_access, sort_index, identity) '
        'SELECT ?, ?, ?, ?, '
        'COALESCE((SELECT MIN(sort_index) - 1 FROM media_records '
        'WHERE album_id = ?), -1), ? WHERE $_notDeleted',
        [r.id, r.albumId, json, now, r.albumId, identity, ...marks],
      );
      final updated = await txn.rawUpdate(
        'UPDATE media_records SET album_id = ?, record_json = ?, '
        'last_access = ?, identity = ? WHERE media_id = ? AND $_notDeleted',
        [r.albumId, json, now, identity, r.id, ...marks],
      );
      if (updated > 0 && replaced) await _dropFiles(txn, r.id);
      return updated > 0;
    });
  }

  // Preview records may fill placeholders but never overwrite full records
  Future<void> writeRecordIfAbsent(MediaRecord r) async {
    final json = jsonEncode(r.toJson());
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      // Put new previews first, including when filling a placeholder row
      await txn.rawInsert(
        'INSERT OR IGNORE INTO media_records '
        '(media_id, album_id, record_json, last_access, sort_index) '
        'SELECT ?, ?, ?, ?, '
        'COALESCE((SELECT MIN(sort_index) - 1 FROM media_records '
        'WHERE album_id = ?), -1) WHERE $_notDeleted',
        [
          r.id,
          r.albumId,
          json,
          now,
          r.albumId,
          ..._marksOf(r.id, r.uploadId),
        ],
      );
      await txn.rawUpdate(
        "UPDATE media_records SET record_json = ?, last_access = ?, "
        "sort_index = COALESCE("
        "(SELECT MIN(sort_index) - 1 FROM media_records WHERE album_id = ?), -1) "
        "WHERE media_id = ? AND record_json = '{}'",
        [json, now, r.albumId, r.id],
      );
    });
  }

  Future<Uint8List?> readBlob(MediaCacheKey k) async {
    final f = _blobFile(k);
    if (!f.existsSync()) return null;
    Uint8List wire;
    try {
      wire = await Trace.measure('media.l2File', f.readAsBytes);
    } catch (_) {
      return null;
    }
    try {
      final pt = await Trace.measure('media.l2Open', () => _open(k, wire));
      _touch(k.mediaId);
      return pt;
    } on AeadAuthFailed {
      // Another upload's file, tampered or sealed under another key
      await _dropAsset(k.mediaId, k.asset);
      return null;
    } on FormatException {
      await _dropAsset(k.mediaId, k.asset);
      return null;
    }
  }

  Future<Uint8List> _open(MediaCacheKey k, Uint8List wire) async {
    try {
      return await Aead.decrypt(wire: wire, key: _cacheKey, aad: _aad(k));
    } on AeadAuthFailed {
      if (k.digest.isEmpty || !await _rowNames(k)) rethrow;
    }
    // Sealed before digests were bound. Its row names the upload it came from,
    // and a row that changes drops its files, so it can be sealed again
    final pt = await Aead.decrypt(
        wire: wire, key: _cacheKey, aad: _aad(k, bound: false));
    late final Future<void> rebind;
    rebind = _rebind(k, pt)
        .catchError((_) {})
        .whenComplete(() => _rebinds.remove(rebind));
    _rebinds.add(rebind);
    return pt;
  }

  Future<bool> _rowNames(MediaCacheKey k) async {
    final rows = await _db.rawQuery(
        'SELECT $_identityColumns FROM media_records WHERE media_id = ?',
        [k.mediaId]);
    final identity = rows.isEmpty ? null : _storedIdentity(rows.first);
    return identity?.split('|')[k.asset == CacheAsset.thumb ? 1 : 3] ==
        k.digest;
  }

  // Wipes wait for these, and a file deleted meanwhile stays deleted
  final Set<Future<void>> _rebinds = {};

  Future<void> _rebind(MediaCacheKey k, Uint8List plaintext) async {
    final sealed = await Aead.encrypt(
        version: kVerAesGcm,
        key: _cacheKey,
        plaintext: plaintext,
        aad: _aad(k));
    final f = _blobFile(k);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(sealed, flush: true);
    f.existsSync() ? tmp.renameSync(f.path) : tmp.deleteSync();
  }

  Future<void> writeBlob(MediaCacheKey k, Uint8List plaintext) async {
    final sealed = await Aead.encrypt(
        version: kVerAesGcm,
        key: _cacheKey,
        plaintext: plaintext,
        aad: _aad(k));
    final f = _blobFile(k);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(sealed, flush: true);
    await tmp.rename(f.path);
    final col = k.asset == CacheAsset.thumb ? 'thumb_bytes' : 'blob_bytes';
    final now = DateTime.now().millisecondsSinceEpoch;
    // Atomically create the row and update its asset size
    final deleted = await _db.transaction((txn) async {
      final live = await txn.rawQuery(
          'SELECT 1 WHERE $_notDeleted', _marksOf(k.mediaId, k.uploadId));
      if (live.isEmpty) return true;
      await txn.rawInsert(
        'INSERT OR IGNORE INTO media_records '
        "(media_id, album_id, record_json, last_access) VALUES (?, ?, '{}', ?)",
        [k.mediaId, k.albumId, now],
      );
      await txn.rawUpdate(
        'UPDATE media_records SET $col = ?, last_access = ? WHERE media_id = ?',
        [sealed.length, now, k.mediaId],
      );
      return false;
    });
    // A download that lands after the delete removes its own file. The mark
    // commits before markDeleted removes files, so one of the two catches it
    if (deleted) {
      if (f.existsSync()) f.deleteSync();
      return;
    }
    await _evictIfOverBudget();
  }

  // Photo pressure must not evict thumbnails
  Future<void> _evictIfOverBudget() async {
    await _flushTouches();
    await _evictDisposable();
    await _evictDurable();
    // Keep metadata only rows so albums remain available offline
    await _db.delete('media_records',
        where:
            'blob_bytes = 0 AND thumb_bytes = 0 AND length(record_json) <= 2');
  }

  Future<void> _evictDisposable() async {
    var total = await _sumOf('blob_bytes');
    if (total <= budgetBytes) return;
    final rows = await _db.query('media_records',
        columns: ['media_id', 'blob_bytes'], orderBy: 'last_access ASC');
    for (final row in rows) {
      if (total <= budgetBytes) break;
      final bytes = row['blob_bytes'] as int;
      if (bytes == 0) continue;
      await _dropAsset(row['media_id'] as String, CacheAsset.file);
      total -= bytes;
    }
  }

  Future<void> _evictDurable() async {
    var total = await _sumOf('thumb_bytes');
    if (total <= durableBudgetBytes) return;
    final pinned = await _pinnedMediaIds();
    final rows = await _db.query('media_records',
        columns: ['media_id', 'thumb_bytes'], orderBy: 'last_access ASC');
    for (final row in rows) {
      if (total <= durableBudgetBytes) break;
      final id = row['media_id'] as String;
      if (pinned.contains(id)) continue;
      final bytes = row['thumb_bytes'] as int;
      if (bytes == 0) continue;
      await _dropAsset(id, CacheAsset.thumb);
      total -= bytes;
    }
  }

  Future<int> _sumOf(String column) async {
    final rows = await _db
        .rawQuery('SELECT COALESCE(SUM($column), 0) AS t FROM media_records');
    return rows.first['t'] as int;
  }

  Future<Set<String>> _pinnedMediaIds() async {
    final rows = await _db.query('album_covers', columns: ['media_id']);
    return {for (final r in rows) r['media_id'] as String};
  }

  Future<void> _dropAsset(String mediaId, CacheAsset asset) async {
    final name =
        asset == CacheAsset.thumb ? '$mediaId.thumb.kec' : '$mediaId.kec';
    final f = File(p.join(_rootFor(asset).path, name));
    if (f.existsSync()) f.deleteSync();
    final col = asset == CacheAsset.thumb ? 'thumb_bytes' : 'blob_bytes';
    await _db.update('media_records', {col: 0},
        where: 'media_id = ?', whereArgs: [mediaId]);
  }

  // Before the row that replaces theirs commits, so a crash in between leaves
  // a row without files and never one with another upload's
  Future<void> _dropFiles(Transaction txn, String mediaId) async {
    _deleteFiles(mediaId);
    await txn.update('media_records', {'blob_bytes': 0, 'thumb_bytes': 0},
        where: 'media_id = ?', whereArgs: [mediaId]);
  }

  // Replace a cover registry atomically to prevent stale interleaving
  Future<void> setCovers(String albumId, List<String> mediaIds) async {
    await _db.transaction((txn) async {
      await txn
          .delete('album_covers', where: 'album_id = ?', whereArgs: [albumId]);
      for (var i = 0; i < mediaIds.length && i < 3; i++) {
        await txn.rawInsert(
          'INSERT OR REPLACE INTO album_covers (album_id, media_id, slot) '
          'SELECT ?, ?, ? WHERE $_notDeleted',
          [albumId, mediaIds[i], i, ..._marksOf(mediaIds[i], null)],
        );
      }
    });
  }

  Future<List<String>> coversFor(String albumId) async {
    final rows = await _db.query('album_covers',
        columns: ['media_id'],
        where: 'album_id = ?',
        whereArgs: [albumId],
        orderBy: 'slot ASC');
    return [for (final r in rows) r['media_id'] as String];
  }

  // Files go first: a failed delete then leaves the record behind, which keeps
  // the blob findable for the next attempt
  Future<void> invalidate(String mediaId) async {
    _deleteFiles(mediaId);
    await _db
        .delete('media_records', where: 'media_id = ?', whereArgs: [mediaId]);
    await _db
        .delete('album_covers', where: 'media_id = ?', whereArgs: [mediaId]);
  }

  // Throws only when the mark did not save. A file that fails to delete here
  // is left to the sweep on the next open. A later upload that took the id
  // keeps its row, cover and files
  Future<void> markDeleted(String albumId, String mediaId,
      [String? uploadId]) async {
    final dropped = await _db.transaction((txn) async {
      await txn.rawInsert(
        'INSERT OR IGNORE INTO deleted_uploads '
        '(media_id, upload_id, album_id, deleted_at) VALUES (?, ?, ?, ?)',
        [
          mediaId,
          uploadId ?? '',
          albumId,
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
      final rows = await txn.rawQuery(
          'SELECT $_identityColumns FROM media_records WHERE media_id = ?',
          [mediaId]);
      if (rows.isNotEmpty &&
          _isOtherUpload(_storedIdentity(rows.first), uploadId)) {
        return false;
      }
      await txn
          .delete('media_records', where: 'media_id = ?', whereArgs: [mediaId]);
      await txn
          .delete('album_covers', where: 'media_id = ?', whereArgs: [mediaId]);
      return true;
    });
    if (!dropped) return;
    try {
      _deleteFiles(mediaId);
    } catch (_) {}
  }

  // Includes the temp file an interrupted writeBlob leaves behind
  void _deleteFiles(String mediaId) {
    for (final asset in CacheAsset.values) {
      final name =
          asset == CacheAsset.thumb ? '$mediaId.thumb.kec' : '$mediaId.kec';
      final f = File(p.join(_rootFor(asset).path, name));
      if (f.existsSync()) f.deleteSync();
      final tmp = File('${f.path}.tmp');
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }

  // Finishes interrupted file deletes. A mark expires only after its files
  // are gone, however long the app stayed closed
  Future<void> _sweepDeleted(DateTime now) async {
    final cutoff = now.subtract(_deletedMarkLifetime).millisecondsSinceEpoch;
    try {
      final rows = await _db.rawQuery(
          'SELECT media_id, upload_id, deleted_at, EXISTS (SELECT 1 FROM '
          'media_records WHERE media_id = deleted_uploads.media_id) AS reused '
          'FROM deleted_uploads');
      final expired = <Map<String, Object?>>[];
      for (final r in rows) {
        // A later upload took the id and the files with it
        if (r['reused'] == 0) {
          try {
            _deleteFiles(r['media_id'] as String);
          } catch (_) {
            continue;
          }
        }
        if ((r['deleted_at'] as int) < cutoff) expired.add(r);
      }
      if (expired.isEmpty) return;
      final batch = _db.batch();
      for (final r in expired) {
        batch.delete('deleted_uploads',
            where: 'media_id = ? AND upload_id = ?',
            whereArgs: [r['media_id'], r['upload_id']]);
      }
      await batch.commit(noResult: true);
    } catch (_) {
      // The next open tries again
    }
  }

  // Stops a listing already being saved from outliving the clear
  final Map<String, int> _clears = {};

  Future<void> clearAlbum(String albumId) async {
    _clears[albumId] = (_clears[albumId] ?? 0) + 1;
    await Future.wait(_rebinds.toList());
    final rows = await _db.query('media_records',
        columns: ['media_id'], where: 'album_id = ?', whereArgs: [albumId]);
    for (final r in rows) {
      await invalidate(r['media_id'] as String);
    }
    await _db
        .delete('album_covers', where: 'album_id = ?', whereArgs: [albumId]);
  }

  Future<void> clearAll() async {
    await Future.wait(_rebinds.toList());
    await _db.delete('media_records');
    await _db.delete('album_covers');
    await _db.delete('deleted_uploads');
    // Clear both roots so durable thumbnails cannot survive deletion
    for (final dir in {_root.path, _durableRoot.path}) {
      final d = Directory(dir);
      if (!d.existsSync()) continue;
      for (final e in d.listSync()) {
        if (e is File && e.path.endsWith('.kec')) e.deleteSync();
      }
    }
  }

  Future<({int thumbs, int full})> usage() async =>
      (thumbs: await _sumOf('thumb_bytes'), full: await _sumOf('blob_bytes'));

  // Thumbnails stay so albums still open offline
  Future<void> clearFull() async {
    final rows = await _db.query('media_records',
        columns: ['media_id'], where: 'blob_bytes > 0');
    for (final row in rows) {
      await _dropAsset(row['media_id'] as String, CacheAsset.file);
    }
  }

  Future<int> totalBytes() async {
    final rows = await _db.rawQuery(
        'SELECT COALESCE(SUM(blob_bytes), 0) + COALESCE(SUM(thumb_bytes), 0) AS t FROM media_records');
    return (rows.first['t'] as int);
  }
}
