import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/interaction_format.dart';

import 'interaction_ledger.dart';
import 'interaction_sync.dart';
import 'interaction_trouble.dart';
import 'pending_interaction.dart';
import 'write_gate.dart';

enum RefusalReason {
  updatingKeys,
  photoChanged,
  notAllowed,
  albumFull,
  tooFast,
  hourFull,
  dayFull,
  paused,
  offline,
  unavailable,
  unresolved,
  other,
}

class InteractionRefused implements Exception {
  final RefusalReason reason;
  const InteractionRefused(this.reason);
  @override
  String toString() => 'InteractionRefused(${reason.name})';
}

// The album was left, or the app is wiping. There is nobody left to tell
class _Dropped implements Exception {
  const _Dropped();
}

class _Heart {
  final InteractionScope scope;
  final InteractionTarget target;
  bool wanted;
  PendingInteraction? sending;
  // Each tap may create one heart. One that vanished again was removed by
  // somebody, and only another tap brings it back
  int taps;
  int created = 0;

  _Heart(this.scope, this.target,
      {required this.wanted, this.sending, this.taps = 0});
}

// This person's hearts on a photo. Blocked says why there could be one more
// that this phone cannot open yet
typedef OwnHearts = ({List<String> ids, RefusalReason? blocked});

// Writes hearts and comments. Every creation keeps one id and one request
// until the server gives a definite answer, so a lost response never doubles it
class InteractionSender {
  final InteractionApi _api;
  final InteractionStore _store;
  final InteractionSync _sync;
  final AlbumKeyStore _keys;
  final Future<Uint8List> Function(Uint8List message) _sign;
  final InteractionScope? Function(String albumId) _scopeOf;
  // Settles an owed rotation and installs the album's current key
  final Future<void> Function(String albumId) _refreshKeys;
  // The admin term this phone trusts, null unless it is the owner
  final Future<int?> Function(String albumId, {bool refresh}) _ownerTerm;
  final Future<OwnHearts> Function(
      InteractionLedger ledger, InteractionTarget target) _ownHearts;
  final DateTime Function() _now;
  final List<Duration> _backoff;
  final Duration _keyWait;

  final Map<String, _Heart> _hearts = {};
  final Map<String, PendingInteraction> _comments = {};
  // By upload, with the album they go away with
  final Map<String, (String album, String text, RefusalReason reason)>
      _returned = {};
  final Map<String, (String album, RefusalReason reason)> _heartRefusals = {};
  // Stored by the server and not in the ledger yet
  final Map<String, (PendingInteraction sent, int seq)> _landed = {};
  final Set<String> _composing = {};
  final Set<String> _uncertain = {};
  final Set<(String album, String id)> _removed = {};
  // Creations that are over, so nothing stores them again
  final Set<String> _finished = {};
  final Map<String, int> _fences = {};
  final Set<Completer<void>> _waiting = {};
  final _changes = StreamController<String>.broadcast();
  final _writes = WriteGate();
  final _saves = Turns();
  bool _stopped = false;

  static const Duration retryWindow = Duration(hours: 24);

  InteractionSender({
    required InteractionApi api,
    required InteractionStore store,
    required InteractionSync sync,
    required AlbumKeyStore keys,
    required Future<Uint8List> Function(Uint8List message) sign,
    required InteractionScope? Function(String albumId) scopeOf,
    required Future<void> Function(String albumId) refreshKeys,
    required Future<int?> Function(String albumId, {bool refresh}) ownerTerm,
    required Future<OwnHearts> Function(
            InteractionLedger ledger, InteractionTarget target)
        ownHearts,
    DateTime Function()? now,
    List<Duration> backoff = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 60),
    ],
    Duration keyWait = const Duration(seconds: 20),
  })  : _api = api,
        _store = store,
        _sync = sync,
        _keys = keys,
        _sign = sign,
        _scopeOf = scopeOf,
        _refreshKeys = refreshKeys,
        _ownerTerm = ownerTerm,
        _ownHearts = ownHearts,
        _now = now ?? (() => DateTime.now().toUtc()),
        _backoff = backoff,
        _keyWait = keyWait;

  // Upload ids, each time something about to be sent or removed moved
  Stream<String> get changes => _changes.stream;

  // Null when no tap is waiting on the server
  bool? heartWanted(String uploadId) => _hearts[uploadId]?.wanted;

  PendingInteraction? commentOn(String uploadId) => _comments[uploadId];

  // The answer to it was lost and is being asked for again
  bool isUncertain(String id) => _uncertain.contains(id);

  bool isRemoved(String albumId, String id) => _removed.contains((albumId, id));

  List<PendingInteraction> landedOn(String uploadId, int cursor) {
    _landed.removeWhere((_, l) => l.$1.uploadId == uploadId && l.$2 <= cursor);
    return [
      for (final (sent, _) in _landed.values)
        if (sent.uploadId == uploadId) sent,
    ];
  }

  // A comment the server refused, handed back once as the draft it was
  (String text, RefusalReason reason)? takeReturned(String uploadId) {
    final back = _returned.remove(uploadId);
    return back == null ? null : (back.$2, back.$3);
  }

  RefusalReason? takeHeartRefusal(String uploadId) =>
      _heartRefusals.remove(uploadId)?.$2;

  // Taps only move what is wanted, one loop per upload settles it
  void setHeart(InteractionScope scope, InteractionTarget target, bool on) {
    if (_stopped) return;
    final upload = uuidFromBytes(target.uploadId);
    final running = _hearts[upload];
    if (running != null) {
      if (running.wanted == on) return;
      running.wanted = on;
      running.taps++;
      _emit(upload);
      final sending = running.sending;
      if (sending != null) {
        unawaited(_save(running.sending = sending.withdraw(!on)));
      }
      return;
    }
    _settleHeart(upload, _Heart(scope, target, wanted: on, taps: 1));
  }

  void _settleHeart(String upload, _Heart heart) {
    final album = heart.scope.albumId;
    _hearts[upload] = heart;
    _emit(upload);
    unawaited(() async {
      try {
        await _runHeart(heart);
      } on InteractionRefused catch (e) {
        _heartRefusals[upload] = (album, e.reason);
      } on _Dropped {
        return;
      } catch (e) {
        noteInteractionFailure(InteractionStage.send, e);
        _heartRefusals[upload] = (album, RefusalReason.other);
      } finally {
        if (identical(_hearts[upload], heart)) _hearts.remove(upload);
        _emit(upload);
      }
    }());
  }

  Future<void> _runHeart(_Heart heart) async {
    final album = heart.scope.albumId;
    final fence = _fence(album);
    while (true) {
      final sending = heart.sending;
      if (sending != null) {
        var settled = true;
        try {
          if (heart.wanted) {
            settled = await _deliver(sending,
                wanted: () => heart.wanted,
                onChanged: (p) => heart.sending = p.withdraw(!heart.wanted));
          } else {
            await _recall(sending);
          }
        } finally {
          if (settled) heart.sending = null;
        }
        // Taken back meanwhile, and still stored until the server removed it
        if (!settled) continue;
        await _sync.catchUp(album);
      }
      final (:ids, :blocked) = await _heldHearts(heart);
      _check(heart.scope, fence);
      final wanted = heart.wanted;
      if (wanted == ids.isNotEmpty) return;
      if (wanted) {
        if (heart.taps == heart.created) return;
        if (blocked != null) throw InteractionRefused(blocked);
        final p = await _prepare(heart.scope, heart.target,
            InteractionBody.heart(sentAt: InteractionBody.minuteOf(_now())));
        if (heart.wanted) {
          heart.created = heart.taps;
          heart.sending = p;
        } else {
          await _drop(p.id);
        }
      } else {
        for (final id in ids) {
          await _delete(heart.scope, fence, id, asOwner: false);
        }
        await _sync.catchUp(album);
      }
    }
  }

  Future<({Set<String> ids, RefusalReason? blocked})> _heldHearts(
      _Heart heart) async {
    final album = heart.scope.albumId;
    final ledger = await _ledger(heart.scope);
    final own = await _ownHearts(ledger, heart.target);
    return (
      ids: {
        ...own.ids,
        for (final p
            in landedOn(uuidFromBytes(heart.target.uploadId), ledger.cursor))
          if (p.body.kind == InteractionKind.heart) p.id,
      }..removeWhere((id) => isRemoved(album, id)),
      blocked: own.blocked,
    );
  }

  // Nothing is written before this phone knows what the album holds
  Future<InteractionLedger> _ledger(InteractionScope scope) async {
    final albumId = scope.albumId;
    final fence = _fence(albumId);
    final held = await _sync.ledger(albumId);
    if (held != null) return held;
    await _sync.catchUp(albumId);
    final now = await _sync.ledger(albumId);
    if (now != null) return now;
    _check(scope, fence);
    throw InteractionRefused(_reasonFor(_sync.troubleWith(albumId)));
  }

  // Returns once the comment waits on the server. If it is refused the text
  // comes back through takeReturned
  Future<void> comment(
      InteractionScope scope, InteractionTarget target, String text) async {
    final upload = uuidFromBytes(target.uploadId);
    if (_stopped || _comments.containsKey(upload) || !_composing.add(upload)) {
      return;
    }
    _returned.remove(upload);
    final PendingInteraction pending;
    try {
      pending = await _prepare(
          scope,
          target,
          InteractionBody.comment(text,
              sentAt: InteractionBody.minuteOf(_now())));
    } on _Dropped {
      return;
    } catch (e) {
      if (e is! InteractionRefused) {
        noteInteractionFailure(InteractionStage.send, e);
      }
      _returned[upload] = (
        scope.albumId,
        text,
        e is InteractionRefused ? e.reason : RefusalReason.other,
      );
      _emit(upload);
      return;
    } finally {
      _composing.remove(upload);
    }
    _sendComment(upload, pending);
  }

  void _sendComment(String upload, PendingInteraction pending) {
    final album = pending.scope.albumId;
    _comments[upload] = pending;
    _emit(upload);
    unawaited(() async {
      try {
        await _deliver(pending, onChanged: (p) => _comments[upload] = p);
        await _sync.catchUp(album);
      } on InteractionRefused catch (e) {
        _returned[upload] = (album, pending.body.text, e.reason);
      } on _Dropped {
        return;
      } catch (e) {
        noteInteractionFailure(InteractionStage.send, e);
        _returned[upload] = (album, pending.body.text, RefusalReason.other);
      } finally {
        if (_comments[upload]?.id == pending.id) _comments.remove(upload);
        _emit(upload);
      }
    }());
  }

  // Hides it at once and puts it back when the server refuses
  Future<void> remove(InteractionScope scope, String uploadId, List<String> ids,
      {required bool asOwner}) async {
    final fence = _fence(scope.albumId);
    final left = {for (final id in ids) (scope.albumId, id)};
    _removed.addAll(left);
    _emit(uploadId);
    try {
      for (final id in ids) {
        await _delete(scope, fence, id, asOwner: asOwner);
        left.remove((scope.albumId, id));
      }
      await _sync.catchUp(scope.albumId);
    } on _Dropped {
      return;
    } catch (_) {
      _removed.removeAll(left);
      rethrow;
    } finally {
      _emit(uploadId);
    }
  }

  Future<void> removeAllBy(InteractionScope scope, String id) async {
    final fence = _fence(scope.albumId);
    await _asOwner(
        scope,
        fence,
        (term) => _api.removeByAuthor(scope.albumId, id,
            generation: scope.membership, adminTerm: term));
    await _sync.catchUp(scope.albumId);
  }

  // Creations a previous run never heard back about
  Future<void> restore() async {
    if (_stopped) return;
    for (final p in await _writes.run(_store.pending())) {
      final scope = _scopeOf(p.scope.albumId);
      if (_stopped || scope == null) continue;
      if (scope != p.scope || _finished.contains(p.id)) {
        await _drop(p.id);
        continue;
      }
      // One at a time on a photo. This may be the one being sent, any other
      // comes up on a later listing
      final upload = p.uploadId;
      final comment = p.body.kind == InteractionKind.comment;
      if (comment
          ? _comments.containsKey(upload) || _composing.contains(upload)
          : _hearts.containsKey(upload)) {
        continue;
      }
      _uncertain.add(p.id);
      if (comment) {
        _sendComment(upload, p);
      } else {
        _settleHeart(upload,
            _Heart(p.scope, p.target, wanted: !p.withdrawn, sending: p));
      }
    }
  }

  // The network is back or the app returned, so ask again now
  void wake() {
    for (final w in _waiting.toList()) {
      if (!w.isCompleted) w.complete();
    }
  }

  Future<PendingInteraction> _prepare(InteractionScope scope,
      InteractionTarget target, InteractionBody body) async {
    final album = scope.albumId;
    final fence = _fence(album);
    final ledger = await _ledger(scope);
    _check(scope, fence);
    final id = const Uuid().v4();
    final epoch = await _keys.latestEpoch(target.albumId);
    if (epoch < 0) throw const InteractionRefused(RefusalReason.updatingKeys);
    final pending = PendingInteraction(
      id: id,
      scope: scope,
      target: target,
      body: body,
      epoch: epoch,
      base: ledger.cursor,
      firstTried: _now(),
      payload: await _seal(id, scope, target, body, epoch),
    );
    _check(scope, fence);
    await _save(pending);
    return pending;
  }

  Future<String> _seal(String id, InteractionScope scope,
      InteractionTarget target, InteractionBody body, int epoch) async {
    final key = await _keys.useMk(target.albumId, epoch,
        (mk) => InteractionCodec.deriveKey(mk, target.albumId, epoch));
    try {
      return base64.encode(await InteractionCodec.seal(
        key: key,
        context: InteractionContext(
          target: target,
          interactionId: uuidToBytes(id)!,
          epoch: epoch,
          author: base64.decode(scope.self),
          generation: scope.membership,
        ),
        body: body,
        sign: _sign,
      ));
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  // Asks until the answer is definite, then the stored request goes. onChanged
  // returns the request as it stands with what was wanted meanwhile. False when
  // it was taken back, and then it stays stored for _recall
  Future<bool> _deliver(PendingInteraction pending,
      {required PendingInteraction Function(PendingInteraction p) onChanged,
      bool Function()? wanted}) async {
    bool takenBack() => wanted != null && !wanted();
    final album = pending.scope.albumId;
    final fence = _fence(album);
    var p = pending;
    var lost = 0;
    var reseals = 0;
    try {
      while (true) {
        _check(p.scope, fence);
        if (takenBack()) return false;
        if (_expired(p)) {
          if (await _resolveBySync(p)) return true;
          if (_uncertain.add(p.id)) _emit(p.uploadId);
          await _pause(lost++);
          continue;
        }
        try {
          final seq = await _api.create(album, p.request);
          _check(p.scope, fence);
          if (takenBack()) return false;
          _landed[p.id] = (p, seq);
          _sync.hint(album, seq);
          await _drop(p.id);
          return true;
        } on ApiError catch (e) {
          _check(p.scope, fence);
          if (_needsNewKey(e) && reseals++ < 3) {
            p = onChanged(await _reseal(p, fence));
            await _save(p);
            continue;
          }
          if (e.code == 'E_INTERACTION_DELETED') {
            await _drop(p.id);
            return true;
          }
          if (e.code == 'E_CURSOR_STALE' || e.code == 'E_INTERACTION_REUSED') {
            if (await _resolveBySync(p)) return true;
          } else if (!_isLost(e)) {
            throw InteractionRefused(_reasonOf(e));
          }
        } on _Dropped {
          rethrow;
        } on InteractionRefused {
          rethrow;
        } catch (e) {
          // The request may or may not have arrived
          noteInteractionFailure(InteractionStage.send, e);
        }
        if (_uncertain.add(p.id)) _emit(p.uploadId);
        await _pause(lost++);
      }
    } on _Dropped {
      rethrow;
    } on InteractionRefused {
      // An earlier try may have arrived all the same
      if (takenBack()) return false;
      await _drop(p.id);
      rethrow;
    } catch (e) {
      // Only sealing again fails like this, after the server said it was not
      // stored
      noteInteractionFailure(InteractionStage.send, e);
      await _drop(p.id);
      throw const InteractionRefused(RefusalReason.other);
    } finally {
      _uncertain.remove(p.id);
    }
  }

  // Taken back before its answer came, now or in a previous run. The server
  // removes it if it arrived, and is not sent one only to remove it again
  Future<void> _recall(PendingInteraction p) async {
    final album = p.scope.albumId;
    final fence = _fence(album);
    try {
      for (var lost = 0;; lost++) {
        _check(p.scope, fence);
        try {
          await _api.delete(album, p.id, generation: p.scope.membership);
          break;
        } on ApiError catch (e) {
          // Stays stored, so a later listing asks again
          if (!_isLost(e)) throw InteractionRefused(_reasonOf(e));
        } catch (e) {
          noteInteractionFailure(InteractionStage.send, e);
        }
        await _pause(lost);
      }
      _check(p.scope, fence);
      _removed.add((album, p.id));
      await _drop(p.id);
    } finally {
      _uncertain.remove(p.id);
    }
  }

  // Past the point of a safe retry, only the album itself can say whether it
  // arrived. It is asked for everything before that counts as a no. False when
  // it could not be asked
  Future<bool> _resolveBySync(PendingInteraction p) async {
    final album = p.scope.albumId;
    for (final ask in [_sync.catchUp, _sync.rebuild]) {
      if (!await ask(album)) return false;
      final ledger = await _sync.ledger(album);
      if (ledger == null) return false;
      if (ledger.entries.containsKey(p.id)) {
        await _drop(p.id);
        return true;
      }
    }
    throw const InteractionRefused(RefusalReason.unresolved);
  }

  Future<PendingInteraction> _reseal(PendingInteraction p, int fence) async {
    final album = p.scope.albumId;
    final bytes = p.target.albumId;
    final installed = Completer<void>();
    final sub = _keys.installed.listen((id) {
      if (uuidFromBytes(id) == album && !installed.isCompleted) {
        installed.complete();
      }
    });
    try {
      await _refreshKeys(album);
      if (await _keys.latestEpoch(bytes) <= p.epoch) {
        await installed.future.timeout(_keyWait, onTimeout: () {});
      }
    } finally {
      await sub.cancel();
    }
    _check(p.scope, fence);
    final epoch = await _keys.latestEpoch(bytes);
    if (epoch <= p.epoch) {
      throw const InteractionRefused(RefusalReason.updatingKeys);
    }
    final next = p.resealed(
        epoch: epoch,
        payload: await _seal(p.id, p.scope, p.target, p.body, epoch));
    _check(p.scope, fence);
    return next;
  }

  Future<void> _delete(InteractionScope scope, int fence, String id,
      {required bool asOwner}) async {
    Future<void> send([int? term]) => _api.delete(scope.albumId, id,
        generation: scope.membership, adminTerm: term);
    if (asOwner) {
      await _asOwner(scope, fence, send);
    } else {
      try {
        await _twice(() => send());
      } on ApiError catch (e) {
        throw InteractionRefused(_reasonOf(e));
      }
      _check(scope, fence);
    }
    _landed.remove(id);
    _removed.add((scope.albumId, id));
  }

  Future<void> _asOwner(InteractionScope scope, int fence,
      Future<void> Function(int term) act) async {
    for (final refresh in [false, true]) {
      final term = await _ownerTerm(scope.albumId, refresh: refresh);
      _check(scope, fence);
      if (term == null) break;
      try {
        await _twice(() => act(term));
        _check(scope, fence);
        return;
      } on ApiError catch (e) {
        if (e.code != 'E_OWNER_CHANGED') throw InteractionRefused(_reasonOf(e));
      }
    }
    throw const InteractionRefused(RefusalReason.notAllowed);
  }

  // A removal names one id, so repeating a lost one is harmless
  static Future<void> _twice(Future<void> Function() act) async {
    try {
      return await act();
    } on ApiError {
      rethrow;
    } catch (_) {}
    try {
      return await act();
    } on ApiError {
      rethrow;
    } catch (e) {
      noteInteractionFailure(InteractionStage.send, e);
      throw InteractionRefused(_reasonFor(SyncTrouble.of(e)));
    }
  }

  Future<void> _pause(int lost) async {
    if (_stopped) throw const _Dropped();
    final woken = Completer<void>();
    _waiting.add(woken);
    final timer = Timer(_backoff[lost.clamp(0, _backoff.length - 1)], () {
      if (!woken.isCompleted) woken.complete();
    });
    await woken.future;
    timer.cancel();
    _waiting.remove(woken);
  }

  // A clock that went backwards cannot say how long it has been
  bool _expired(PendingInteraction p) {
    final waited = _now().difference(p.firstTried);
    return waited > retryWindow || waited < const Duration(minutes: -5);
  }

  void _check(InteractionScope scope, int fence) {
    if (_stopped ||
        fence != _fence(scope.albumId) ||
        _scopeOf(scope.albumId) != scope) {
      throw const _Dropped();
    }
  }

  // One write after the other for each creation, and none once it is over
  Future<void> _save(PendingInteraction p) =>
      _writes.run(_saves.run(p.id, () async {
        if (!_finished.contains(p.id)) await _store.savePending(p);
      }));

  Future<void> _drop(String id) {
    _finished.add(id);
    return _writes.run(_saves.run(id, () => _store.dropPending(id)));
  }

  int _fence(String albumId) => _fences[albumId] ?? 0;

  void _emit(String uploadId) {
    if (!_changes.isClosed) _changes.add(uploadId);
  }

  // Nothing about the album is stored again once this returns
  Future<void> forget(String albumId) async {
    _fences[albumId] = _fence(albumId) + 1;
    _hearts.removeWhere((_, h) => h.scope.albumId == albumId);
    _comments.removeWhere((_, c) => c.scope.albumId == albumId);
    _landed.removeWhere((_, l) => l.$1.scope.albumId == albumId);
    _returned.removeWhere((_, r) => r.$1 == albumId);
    _heartRefusals.removeWhere((_, r) => r.$1 == albumId);
    _removed.removeWhere((r) => r.$1 == albumId);
    wake();
    await _writes.settled();
  }

  Future<void> stop() async {
    _stopped = true;
    _hearts.clear();
    _comments.clear();
    _landed.clear();
    _returned.clear();
    _heartRefusals.clear();
    _removed.clear();
    wake();
    await _writes.settled();
    if (!_changes.isClosed) await _changes.close();
  }
}

bool _needsNewKey(ApiError e) =>
    e.code == 'E_EPOCH_REPLAY' || e.code == 'E_EPOCH_PENDING_ROTATION';

// A proxy or a crash answered, or the session did, so the outcome is unknown
bool _isLost(ApiError e) =>
    e.isAuth ||
    e.httpStatus >= 500 &&
        e.code != 'E_INTERACTIONS_PAUSED' &&
        e.code != 'E_INTERACTIONS_UNAVAILABLE';

RefusalReason _reasonFor(SyncTrouble? trouble) => switch (trouble) {
      SyncTrouble.offline => RefusalReason.offline,
      SyncTrouble.server => RefusalReason.unavailable,
      SyncTrouble.local || null => RefusalReason.other,
    };

RefusalReason _reasonOf(ApiError e) => switch (e.code) {
      'E_EPOCH_REPLAY' ||
      'E_EPOCH_PENDING_ROTATION' =>
        RefusalReason.updatingKeys,
      'E_UPLOAD_CHANGED' || 'E_NOT_FOUND' => RefusalReason.photoChanged,
      'E_MEMBERSHIP_CHANGED' ||
      'E_MEMBER_REVOKED' ||
      'E_MEMBER_ACTIVE' ||
      'E_NOT_MEMBER' ||
      'E_OWNER_CHANGED' ||
      'E_FORBIDDEN' =>
        RefusalReason.notAllowed,
      'E_INTERACTION_LIMIT' => RefusalReason.albumFull,
      'E_RATE_LIMITED' => switch (e.detail['window_seconds']) {
          final int s when s > 3600 => RefusalReason.dayFull,
          final int s when s > 60 => RefusalReason.hourFull,
          _ => RefusalReason.tooFast,
        },
      'E_INTERACTIONS_PAUSED' ||
      'E_INTERACTIONS_UNAVAILABLE' =>
        RefusalReason.paused,
      _ => RefusalReason.other,
    };
