import 'dart:async';
import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/upload_marks.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/file_decryptor.dart';
import 'package:miuchio/e2ee/file_pipeline.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/trace.dart';

import 'media_cache_key.dart';
import 'media_plaintext_cache.dart';
import 'media_sealed_cache.dart';

// A photo the server confirmed deleted, refused even if its fetch had already
// started
class MediaDeletedError implements Exception {
  final String mediaId;
  const MediaDeletedError(this.mediaId);
  @override
  String toString() => 'MediaDeletedError($mediaId)';
}

class MediaCacheManager {
  final MediaPlaintextCache _l1;
  final MediaSealedCache _l2;
  final MediaApiInterface _api;
  final AlbumKeyStore _aks;

  final Map<MediaCacheKey, ({Future<Uint8List> f, bool preview})> _inflightPt =
      {};
  final Map<MediaCacheKey, Future<Uint8List>> _inflightCt = {};
  // Drain pending writes before deletion so they cannot recreate cached blobs
  final Set<_Write> _writes = {};
  // Album generations prevent older fills from repopulating wiped caches
  final Map<String, int> _albumGen = {};
  // Confirmed deletions keep late fills out of RAM, the sealed cache guards
  // its own writes
  final UploadMarks _deleted = UploadMarks();
  final StreamController<String> _mediaDeleted =
      StreamController<String>.broadcast();
  // Holders of their own plaintext, like shelf covers, drop these
  Stream<String> get mediaDeleted => _mediaDeleted.stream;
  final Future<void> Function(String albumId, String mediaId, String? uploadId)
      _saveMark;
  final List<Duration> _markRetries;
  bool _closed = false;

  // Missing key tiles wait on these. The generation catches an install that
  // lands mid attempt
  final Map<String, int> _keyGen = {};
  final StreamController<String> _keysInstalled =
      StreamController<String>.broadcast();
  final StreamController<String> _keySyncFailed =
      StreamController<String>.broadcast();
  late final StreamSubscription<Uint8List> _installSub;
  Stream<String> get keysInstalled => _keysInstalled.stream;
  Stream<String> get keySyncFailed => _keySyncFailed.stream;
  int keyGeneration(String albumId) => _keyGen[albumId.toLowerCase()] ?? 0;
  // Requests a key sync so a missed realtime event cannot strand tiles
  void Function(String albumId)? onMissingKey;

  void _onKeyInstalled(Uint8List albumId) {
    if (_closed) return;
    final id = uuidFromBytes(albumId).toLowerCase();
    _keyGen[id] = (_keyGen[id] ?? 0) + 1;
    _keysInstalled.add(id);
  }

  // Tiles show the failure but still heal on a later install
  void notifyKeySyncFailed(String albumId) {
    if (!_closed) _keySyncFailed.add(albumId.toLowerCase());
  }

  MediaCacheManager({
    required MediaPlaintextCache plaintext,
    required MediaSealedCache ciphertext,
    required MediaApiInterface api,
    required AlbumKeyStore aks,
    // Tests swap these to fail the mark and shorten the waits
    Future<void> Function(String albumId, String mediaId, String? uploadId)?
        saveMark,
    List<Duration> markRetries = const [
      Duration(seconds: 2),
      Duration(seconds: 15),
      Duration(minutes: 1),
    ],
  })  : _l1 = plaintext,
        _l2 = ciphertext,
        _api = api,
        _aks = aks,
        _saveMark = saveMark ?? ciphertext.markDeleted,
        _markRetries = markRetries {
    _installSub = aks.installed.listen(_onKeyInstalled);
  }

  bool _isDeleted(MediaRecord r) => _deleted.covers(r.id, r.uploadId);

  // Preview records lack full file wraps and must not replace complete records
  Future<Uint8List> getDecrypted(MediaRecord r,
      {required bool thumb, bool preview = false}) async {
    final pt = await _getDecrypted(r, thumb: thumb, preview: preview);
    if (_isDeleted(r)) throw MediaDeletedError(r.id);
    return pt;
  }

  Future<Uint8List> _getDecrypted(MediaRecord r,
      {required bool thumb, required bool preview}) async {
    if (_closed) throw StateError('media cache is shut down');
    if (_isDeleted(r)) throw MediaDeletedError(r.id);
    final k = MediaCacheKey.of(r, thumb ? CacheAsset.thumb : CacheAsset.file);

    final ram = _l1.get(k);
    if (ram != null) {
      Trace.event('media.get', fields: {..._keyFields(k), 'tier': 'l1'});
      return ram;
    }

    final pending = _inflightPt[k];
    if (pending != null) {
      Trace.event('media.get', fields: {..._keyFields(k), 'tier': 'dedupe_pt'});
      final gen = _genOf(k.albumId);
      final pt = await pending.f;
      // Persist the full record even when a preview started the shared fetch
      if (pending.preview && !preview && _writable(k, gen)) {
        _track(k, _l2.fillRecord(r));
      }
      return pt;
    }

    final f = _resolveAndStore(r, k, thumb: thumb, preview: preview);
    _inflightPt[k] = (f: f, preview: preview);
    try {
      return await f;
    } finally {
      _inflightPt.remove(k);
    }
  }

  Future<Uint8List> _resolveAndStore(MediaRecord r, MediaCacheKey k,
      {required bool thumb, required bool preview}) async {
    final gen = _genOf(k.albumId);
    // Sealed disk hits avoid another MK unwrap
    final disk = await Trace.measure<Uint8List?>(
      'media.l2Read',
      () => _l2.readBlob(k),
      fields: _keyFields(k),
      endFields: (result) => {
        'hit': result != null,
        'bytes': result?.length ?? 0,
      },
    );
    if (disk != null) {
      Trace.event('media.get', fields: {..._keyFields(k), 'tier': 'l2'});
    }
    final pt = disk ?? await _coldFill(r, k, thumb: thumb, preview: preview);
    if (_writable(k, gen)) _l1.put(k, pt);
    return pt;
  }

  static Map<String, Object?> _keyFields(MediaCacheKey k) => {
        'album': Trace.id(k.albumId),
        'media': Trace.id(k.mediaId),
        'epoch': k.epochTag,
        'asset': k.asset == CacheAsset.thumb ? 'thumb' : 'file',
      };

  Future<Uint8List> _coldFill(MediaRecord r, MediaCacheKey k,
      {required bool thumb, bool preview = false}) async {
    final pending = _inflightCt[k];
    if (pending != null) {
      Trace.event('media.get', fields: {..._keyFields(k), 'tier': 'dedupe_ct'});
      return pending;
    }
    final f = _doColdFill(r, k, thumb: thumb, preview: preview);
    _inflightCt[k] = f;
    try {
      return await f;
    } finally {
      _inflightCt.remove(k);
    }
  }

  Future<Uint8List> _doColdFill(MediaRecord r, MediaCacheKey k,
      {required bool thumb, required bool preview}) async {
    final gen = _genOf(k.albumId);
    Trace.event('media.get', fields: {..._keyFields(k), 'tier': 'l3'});
    final span = Trace.start('media.coldFill', fields: _keyFields(k));
    final tag = k.asset == CacheAsset.thumb ? 'thumb' : 'file';
    try {
      final url = await Trace.measure<String>(
        'media.presign',
        () => _api.requestDownloadURL(k.albumId, k.mediaId, asset: tag),
        fields: _keyFields(k),
        endFields: (result) => {'host': Trace.url(result)},
      );

      final expected =
          k.asset == CacheAsset.thumb ? (r.thumbSize ?? 0) : r.blobSize;
      final cipher = await Trace.measure<Uint8List>(
        'media.download',
        () => _api.downloadCiphertext(
          url,
          expectedBytes: expected,
          refreshUrl: () =>
              _api.requestDownloadURL(k.albumId, k.mediaId, asset: tag),
        ),
        fields: _keyFields(k),
        endFields: (result) => {'bytes': result.length},
      );

      final pt = await Trace.measure<Uint8List>(
        'media.decrypt',
        () => _decrypt(r, thumb: thumb, ciphertext: cipher),
        fields: _keyFields(k),
        endFields: (result) => {'bytes': result.length},
      );

      // Persist asynchronously so disk latency does not delay display
      if (_writable(k, gen)) {
        _track(
          k,
          Trace.measure<void>(
            'media.l2Write',
            () async {
              if (preview) {
                await _l2.writeRecordIfAbsent(r);
              } else if (!await _l2.fillRecord(r)) {
                return;
              }
              await _l2.writeBlob(k, pt);
            },
            fields: _keyFields(k),
            endFields: (_) => {'bytes': pt.length},
          ));
      }

      span.end(fields: {'bytes': pt.length});
      return pt;
    } catch (e) {
      span.fail(e is FileDecryptError ? e.reason : e.runtimeType.toString());
      if (e is FileDecryptError && e.reason == 'no_mk') {
        onMissingKey?.call(k.albumId);
      }
      DebugLog.record(DebugEvent.downloadFailed,
          reason: switch (e) {
            FileDecryptError() => e.reason,
            ApiError() => 'http_${e.httpStatus}',
            _ => Trace.reasonOf(e),
          },
          stage: tag,
          op: DebugLog.op('${k.albumId}/${k.mediaId}'));
      rethrow;
    }
  }

  // Reuse FileDecryptor integrity checks without a second download
  Future<Uint8List> _decrypt(MediaRecord r,
      {required bool thumb, required Uint8List ciphertext}) async {
    Future<Uint8List> stub(String _) async => ciphertext;
    if (thumb) {
      return FileDecryptor.downloadAndDecryptThumb(
          aks: _aks, record: r, presignedUrl: 'cache://', download: stub);
    }
    return FileDecryptor.downloadAndDecrypt(
        aks: _aks, record: r, presignedUrl: 'cache://', download: stub);
  }

  Future<void> acceptNewMedia(MediaRecord r) async {
    if (_closed) return;
    try {
      await _l2.writeRecord(r);
      if (!r.hasThumb) return;
      final thumbK = MediaCacheKey.of(r, CacheAsset.thumb);
      if (await _l2.readBlob(thumbK) == null) {
        await _coldFill(r, thumbK, thumb: true);
        // Warming must finish the disk write
        await _settleWrites((k) => k == thumbK);
      }
    } catch (_) {}
  }

  Future<void> prefetch(String albumId, String mediaId) async {
    try {
      final all = await _api.listMedia(albumId);
      for (final x in all) {
        if (x.id == mediaId) {
          await acceptNewMedia(x);
          return;
        }
      }
    } catch (_) {}
  }

  // Keep full upload bytes out of L1 so batches do not evict visible media
  Future<void> seedFromUpload({
    required String albumId,
    required UploadEnvelope env,
    required String uploaderToken,
    bool fullToL1 = true,
  }) async {
    if (_closed) return;
    final mid = env.mediaIdString;
    final record = MediaRecord(
      id: mid,
      albumId: albumId,
      uploaderToken: uploaderToken,
      wrapNonce: env.wrapNonce,
      wrapTagCT: env.wrapTagCT,
      epochTag: env.epoch,
      blobSize: env.blobSize,
      blobSha256: env.blobSha256,
      mediaType: env.mediaType,
      mimeType: env.mimeType,
      // A later listing restores server ordering
      createdAt: DateTime.now().toUtc(),
      thumbWrapNonce: env.thumbWrapNonce,
      thumbWrapTagCT: env.thumbWrapTagCT,
      thumbSize: env.hasThumb ? env.thumbSize : null,
      thumbSha256: env.thumbSha256,
      timeCt: env.timeCt,
    );
    await _l2.writeRecord(record);
    await Trace.measure<void>(
      'media.seedUpload',
      () async {
        final fileK = MediaCacheKey.of(record, CacheAsset.file);
        final file = env.filePlaintext;
        if (file != null) {
          if (fullToL1 && !_closed) _l1.put(fileK, file);
          await _l2.writeBlob(fileK, file);
        }
        if (env.hasThumb && env.thumbPlaintext != null) {
          final thumbK = MediaCacheKey.of(record, CacheAsset.thumb);
          if (!_closed) _l1.put(thumbK, env.thumbPlaintext!);
          await _l2.writeBlob(thumbK, env.thumbPlaintext!);
        }
      },
      fields: {
        'album': Trace.id(albumId),
        'media': Trace.id(mid),
        'file_bytes': env.filePlaintext?.length ?? 0,
        'thumb_bytes': env.thumbPlaintext?.length ?? 0,
      },
    );
  }

  int _genOf(String albumId) => _albumGen[albumId] ?? 0;

  bool _writable(MediaCacheKey k, int gen) =>
      !_closed &&
      gen == _genOf(k.albumId) &&
      !_deleted.covers(k.mediaId, k.uploadId);

  // Prevent older fills from writing after an album wipe
  void fence(String albumId) => _albumGen[albumId] = _genOf(albumId) + 1;

  void _track(MediaCacheKey k, Future<void> write) {
    late final _Write w;
    w = _Write(
        k,
        write
            .then((_) {}, onError: (Object _) {})
            .whenComplete(() => _writes.remove(w)));
    _writes.add(w);
  }

  Future<void> _settleWrites(bool Function(MediaCacheKey k) which) =>
      Future.wait([
        for (final w in _writes.toList())
          if (which(w.k)) w.f,
      ]);

  // Wait for writes pending when this call starts
  Future<void> flushWrites() => _settleWrites((_) => true);

  // Server confirmed deletions only. A mark that fails to save retries in the
  // background, without it an offline restart could show the photo again
  Future<void> markDeleted(String albumId, String mediaId,
      [String? uploadId]) async {
    _deleted.add(mediaId, uploadId);
    _l1.removeByMediaId(mediaId, uploadId);
    // A later upload under the same id stays on the shelf
    final held = uploadId == null ? null : await uploadOf(mediaId);
    if (!_closed && (held == null || held == uploadId)) {
      _mediaDeleted.add(mediaId);
    }
    try {
      await _saveMark(albumId, mediaId, uploadId);
    } catch (_) {
      unawaited(_retryMark(albumId, mediaId, uploadId));
    }
  }

  Future<String?> uploadOf(String mediaId) async {
    try {
      return (await _l2.readRecord(mediaId))?.uploadId;
    } catch (_) {
      return null;
    }
  }

  Future<void> _retryMark(
      String albumId, String mediaId, String? uploadId) async {
    for (final wait in _markRetries) {
      await Future<void>.delayed(wait);
      if (_closed) return;
      try {
        await _saveMark(albumId, mediaId, uploadId);
        return;
      } catch (_) {}
    }
  }

  Future<void> clearAlbum(String albumId) async {
    fence(albumId);
    await _settleWrites((k) => k.albumId == albumId);
    _l1.clearAlbum(albumId);
    await _l2.clearAlbum(albumId);
  }

  Future<({int thumbs, int full})> usage() => _l2.usage();

  Future<void> clearFullPhotos() async {
    await _settleWrites((k) => k.asset == CacheAsset.file);
    _l1.clearAll();
    await _l2.clearFull();
  }

  void onAppPaused() {
    _l1.clearAll();
  }

  Future<void> clearAll() async {
    await flushWrites();
    _l1.clearAll();
    await _l2.clearAll();
  }

  // Drain work that could write plaintext before completing the wipe
  Future<void> shutdown({Duration wait = const Duration(seconds: 20)}) async {
    _closed = true;
    unawaited(_installSub.cancel());
    unawaited(_keysInstalled.close());
    unawaited(_keySyncFailed.close());
    unawaited(_mediaDeleted.close());
    try {
      final running = [
        for (final p in _inflightPt.values) p.f,
        ..._inflightCt.values,
        for (final w in _writes) w.f,
      ];
      await Future.wait(running.map((f) => f.then((_) {}, onError: (_) {})))
          .timeout(wait);
      await flushWrites().timeout(wait);
    } finally {
      _l1.wipe();
    }
  }
}

class _Write {
  final MediaCacheKey k;
  final Future<void> f;
  _Write(this.k, this.f);
}
