import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/e2ee/authority_records.dart';

import 'interaction_ledger.dart';
import 'interaction_trouble.dart';
import 'write_gate.dart';

typedef ResolveSigner = Future<Uint8List?> Function(
    Uint8List albumId, Uint8List token, int generation, List<SignedNote> notes);

// The server's pages stopped describing one moment, so the pass starts over
class _PassMoved implements Exception {
  const _PassMoved();
}

class _Run {
  bool again = false;
  bool whole = false;
  InteractionStage stage = InteractionStage.load;
  late final Future<bool> done;
}

// Keeps each album's ledger in step with the server. One pass per album at a
// time, and nothing moves until every page of it has arrived. Every change to a
// ledger goes through _turns, on top of the one before it, and checking signers
// and storing the result is one step in _checks, so an older answer about a
// member never replaces a newer one
class InteractionSync {
  final InteractionApi _api;
  final InteractionStore _store;
  final ResolveSigner _resolve;
  // Null while the album may not be read: unsupported, not accepted or gone
  final InteractionScope? Function(String albumId) _scopeOf;
  final DateTime Function() _now;

  final Map<String, InteractionLedger> _ledgers = {};
  final Map<String, _Run> _running = {};
  // The newest change the server has named, from listings and live hints
  final Map<String, int> _served = {};
  final Map<String, SyncTrouble> _trouble = {};
  final Set<String> _rebuilds = {};
  // When the notes of a stay were last asked for again
  final Map<String, DateTime> _asked = {};
  final Map<String, int> _fences = {};
  final _changes = StreamController<String>.broadcast();
  final _writes = WriteGate();
  final _turns = Turns();
  final _checks = Turns();
  final _activity = Turns();
  bool _stopped = false;

  static const int _maxRestarts = 3;
  static const int _maxWaits = 4;
  static const int _parallel = 2;
  static const int _maxNoteRequests = 3;
  static const Duration _noteRetry = Duration(minutes: 10);

  InteractionSync({
    required InteractionApi api,
    required InteractionStore store,
    required ResolveSigner resolveSigner,
    required InteractionScope? Function(String albumId) scopeOf,
    DateTime Function()? now,
  })  : _api = api,
        _store = store,
        _resolve = resolveSigner,
        _scopeOf = scopeOf,
        _now = now ?? (() => DateTime.now().toUtc());

  // Album ids, each time a ledger moved
  Stream<String> get changes => _changes.stream;

  // Runs while a ledger owes Activity something, one run per album at a time
  Future<void> Function(InteractionLedger ledger)? onOwed;

  // Why the last pass of this album failed, null once one completes
  SyncTrouble? troubleWith(String albumId) => _trouble[albumId];

  Future<InteractionLedger?> ledger(String albumId) async {
    final scope = _scopeOf(albumId);
    if (scope == null || _stopped) return null;
    final held = _held(albumId);
    if (held != null) return held;
    final fence = _fence(albumId);
    final stored = await _store.load(scope);
    if (stored == null ||
        _stopped ||
        fence != _fence(albumId) ||
        _scopeOf(albumId) != scope) {
      return null;
    }
    // A pass may have finished during the read
    final now = _held(albumId);
    if (now != null) return now;
    if (stored.outgrown) _rebuilds.add(albumId);
    return _ledgers[albumId] = stored;
  }

  // Never a ledger from before a rejoin
  InteractionLedger? _held(String albumId) {
    final held = _ledgers[albumId];
    return held != null && held.scope == _scopeOf(albumId) ? held : null;
  }

  // False once the album was forgotten, whatever is still running for it
  bool holds(InteractionScope scope) =>
      !_stopped && _ledgers[scope.albumId]?.scope == scope;

  // True once this phone holds everything the server has named
  bool isCurrent(String albumId) {
    final held = _held(albumId);
    return held != null && held.cursor >= (_served[albumId] ?? held.cursor + 1);
  }

  void _raise(String albumId, int generation) {
    if (generation > (_served[albumId] ?? -1)) _served[albumId] = generation;
  }

  void hint(String albumId, int generation) {
    _raise(albumId, generation);
    if ((_ledgers[albumId]?.cursor ?? -1) < generation) {
      unawaited(catchUp(albumId));
    }
  }

  // Generations as an authoritative listing names them. Returns once Activity
  // has weighed what they brought
  Future<void> checkAll(Map<String, int> generations) async {
    final albums = generations.keys.toList();
    var next = 0;
    Future<void> worker() async {
      while (next < albums.length && !_stopped) {
        final album = albums[next++];
        try {
          await _checkOne(album, generations[album]!);
        } catch (e) {
          noteInteractionFailure(InteractionStage.load, e);
        }
      }
    }

    await Future.wait([for (var i = 0; i < _parallel; i++) worker()]);
  }

  Future<void> _checkOne(String albumId, int generation) async {
    // An answer can be older than a live hint, never the other way round
    _raise(albumId, generation);
    final held = await ledger(albumId);
    if (held == null ||
        held.cursor != generation ||
        _rebuilds.contains(albumId) ||
        _trouble.containsKey(albumId)) {
      await catchUp(albumId);
    } else {
      await _reconsider(albumId);
    }
    await _settleActivity(albumId);
  }

  // Tries again where the last pass failed, now that the server answers
  void retryTroubled() {
    for (final album in _trouble.keys.toList()) {
      unawaited(catchUp(album));
    }
  }

  // False when the album could not be brought up to date
  Future<bool> catchUp(String albumId) {
    if (_stopped) return Future.value(false);
    final running = _running[albumId];
    if (running != null) {
      running.again = true;
      return running.done;
    }
    final run = _running[albumId] = _Run();
    return run.done = _drain(albumId, run);
  }

  // Asks for the whole album even though the cursor would still do
  Future<bool> rebuild(String albumId) {
    _rebuilds.add(albumId);
    return catchUp(albumId);
  }

  Future<bool> _drain(String albumId, _Run run) async {
    final fence = _fence(albumId);
    var waits = 0;
    try {
      do {
        run.again = false;
        await _pass(albumId, run);
        final held = _held(albumId);
        if (held != null &&
            held.cursor < (_served[albumId] ?? 0) &&
            waits++ < _maxWaits) {
          run.again = true;
          // The server names a change it does not serve yet
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      } while (run.again && !_stopped && _scopeOf(albumId) != null);
      _trouble.remove(albumId);
      return true;
    } catch (e) {
      if (!_stopped && fence == _fence(albumId)) {
        if (run.whole) _rebuilds.add(albumId);
        _trouble[albumId] =
            e is _PassMoved ? SyncTrouble.server : SyncTrouble.of(e);
        noteInteractionFailure(run.stage, e);
      }
      return false;
    } finally {
      _running.remove(albumId);
      _emit(albumId);
    }
  }

  Future<void> _pass(String albumId, _Run run) async {
    final scope = _scopeOf(albumId);
    if (scope == null) return;
    final fence = _fence(albumId);
    run.stage = InteractionStage.load;
    final held = await ledger(albumId);
    run.stage = InteractionStage.fetch;
    run.whole = _rebuilds.remove(albumId);
    final batch = await _fetch(albumId, run.whole ? null : held?.cursor);
    if (batch.snapshot && held != null && batch.through < held.cursor) {
      // The server went back to an earlier state, so its word replaces ours
      _served[albumId] = batch.through;
    } else {
      _raise(albumId, batch.through);
    }
    if (held != null &&
        !batch.snapshot &&
        batch.through == held.cursor &&
        batch.incomplete == held.incomplete) {
      run.stage = InteractionStage.verify;
      return _reconsider(albumId);
    }
    bool gone() =>
        _stopped || fence != _fence(albumId) || _scopeOf(albumId) != scope;
    await _checks.run(albumId, () async {
      if (gone()) return;
      run.stage = InteractionStage.verify;
      final known = _held(albumId);
      final stays = await _check(albumId, _staysIn(known, batch), known);
      run.stage = InteractionStage.commit;
      await _turns.run(albumId, () async {
        if (gone()) return;
        final next = InteractionLedger.fold(
          scope: scope,
          held: _held(albumId),
          batch: batch,
          stays: stays,
          now: _now(),
        );
        await _writes.run(_store.commit(
          next.ledger,
          dirty: next.dirty,
          replace: batch.snapshot,
          payloads: {for (final r in batch.live.values) r.id: r.payload},
          deleted: batch.deleted,
        ));
        if (!gone()) _ledgers[albumId] = next.ledger;
      });
    });
    run.whole = false;
    _emit(albumId);
    unawaited(_settleActivity(albumId));
  }

  Future<InteractionBatch> _fetch(String albumId, int? cursor) async {
    var from = cursor;
    for (var attempt = 0;; attempt++) {
      try {
        return await _pages(albumId, from);
      } on _PassMoved {
        if (attempt >= _maxRestarts) rethrow;
      } on ApiError catch (e) {
        if (e.code != 'E_CURSOR_STALE' || attempt >= _maxRestarts) rethrow;
        from = null;
      }
    }
  }

  Future<InteractionBatch> _pages(String albumId, int? cursor) async {
    var page = await _api.page(albumId, cursor: cursor);
    final batch = InteractionBatch(
        snapshot: cursor == null, floor: page.floor, through: page.through);
    while (true) {
      for (final r in page.live) {
        batch.live[r.id] = r;
      }
      batch.deleted.addAll(page.deleted);
      batch.unread.addAll(page.unread);
      batch.incomplete |= page.incomplete;
      _sortNotes(page.notes, batch.notes);
      final next = page.next;
      if (next == null) break;
      page = await _api.page(albumId,
          cursor: cursor, through: batch.through, after: next);
      if (page.floor != batch.floor || page.through != batch.through) {
        throw const _PassMoved();
      }
    }
    batch.live.removeWhere((id, _) => batch.deleted.contains(id));
    return batch;
  }

  static void _sortNotes(
      List<SignedNote> notes, Map<String, List<SignedNote>> byStay) {
    for (final n in notes) {
      final stay = InteractionEntry.stayOf(
          base64.encode(n.note.memberToken), n.note.generation);
      (byStay[stay] ??= []).add(n);
    }
  }

  // The stays a batch says something about, with every note seen for each. One
  // already verified is looked at again when notes come with it, since they
  // may name another key
  static Map<String, List<SignedNote>> _staysIn(
      InteractionLedger? held, InteractionBatch batch) {
    final out = <String, List<SignedNote>>{...?held?.notes};
    for (final r in batch.live.values) {
      final stay = InteractionEntry.stayOf(r.author, r.generation);
      final notes = batch.notes[stay];
      if (notes == null && (held?.signers.containsKey(stay) ?? false)) continue;
      out[stay] = notes ?? out[stay] ?? const [];
    }
    return out;
  }

  Future<CheckedStays> _check(String albumId,
      Map<String, List<SignedNote>> stays, InteractionLedger? held) async {
    final out = CheckedStays();
    final verified = held?.signers ?? const <String, String>{};
    for (final MapEntry(key: stay, value: notes) in stays.entries) {
      final cut = stay.lastIndexOf(':');
      try {
        final ik = await _resolve(
          uuidToBytes(albumId)!,
          base64.decode(stay.substring(0, cut)),
          int.parse(stay.substring(cut + 1)),
          notes,
        );
        final known = verified[stay];
        if (ik == null) {
          out.waiting[stay] = notes;
        } else {
          final key = base64.encode(ik);
          out.signers[stay] =
              known == null || known == key ? key : CheckedStays.disputed;
        }
      } catch (e) {
        // Failing to look says nothing about a key that was verified before
        if (!verified.containsKey(stay)) out.waiting[stay] = notes;
        noteInteractionFailure(InteractionStage.verify, e);
      }
    }
    return out;
  }

  // A key or an admin record arrived without any interaction changing
  Future<void> recheck(String albumId) async {
    if (_stopped) return;
    try {
      await _reconsider(albumId);
      unawaited(_settleActivity(albumId));
      _emit(albumId);
    } catch (e) {
      noteInteractionFailure(InteractionStage.verify, e);
    }
  }

  // Looks again at authors nobody vouched for yet
  Future<void> _reconsider(String albumId) async {
    final held = await ledger(albumId);
    if (held == null || held.notes.isEmpty) return;
    final fresh = await _askForNotes(albumId, held);
    await _checks.run(albumId, () async {
      final now = _held(albumId);
      if (_stopped || now == null || now.notes.isEmpty) return;
      final stays = await _check(
          albumId,
          {
            for (final n in now.notes.entries) n.key: fresh[n.key] ?? n.value,
          },
          now);
      if (stays.signers.isEmpty && fresh.isEmpty) return;
      await _edit(now.scope, (l) => l.withStays(stays));
    });
    _emit(albumId);
  }

  // Notes come beside the items they belong to, so asking for one item again
  // brings any its author has gained since
  Future<Map<String, List<SignedNote>>> _askForNotes(
      String albumId, InteractionLedger held) async {
    final out = <String, List<SignedNote>>{};
    var requests = 0;
    for (final stay in held.notes.keys) {
      if (out.containsKey(stay)) continue;
      final key = '$albumId|$stay';
      final asked = _asked[key];
      if (asked != null && _now().difference(asked).abs() < _noteRetry) {
        continue;
      }
      final item = held.entries.values.where((e) => e.stay == stay).firstOrNull;
      if (item == null) continue;
      if (requests++ >= _maxNoteRequests) break;
      _asked[key] = _now();
      try {
        final page =
            await _api.page(albumId, through: held.cursor, after: item.seq - 1);
        final found = <String, List<SignedNote>>{};
        _sortNotes(page.notes, found);
        found.removeWhere((s, _) => !held.notes.containsKey(s));
        out.addAll(found);
      } catch (e) {
        noteInteractionFailure(InteractionStage.fetch, e);
        break;
      }
    }
    return out;
  }

  // Changes what is known about a ledger without moving its cursor
  Future<void> _edit(InteractionScope scope,
          InteractionLedger Function(InteractionLedger now) change) =>
      _turns.run(scope.albumId, () async {
        final now = _ledgers[scope.albumId];
        if (_stopped || now == null || now.scope != scope) return;
        final next = change(now);
        if (identical(next, now)) return;
        await _writes.run(_store.saveState(next));
        // Forgotten during the write
        if (identical(_ledgers[scope.albumId], now)) {
          _ledgers[scope.albumId] = next;
        }
      });

  // In order per album, so a slow run cannot record what a later change took
  // away
  Future<void> _settleActivity(String albumId) =>
      _activity.run(albumId, () async {
        final now = _held(albumId);
        if (_stopped || now == null || !now.owesActivity) return;
        try {
          await onOwed?.call(now);
        } catch (e) {
          noteInteractionFailure(InteractionStage.activity, e);
        }
      });

  // Takes weighed items off the list, whatever the ledger learned meanwhile
  Future<void> settle(InteractionScope scope, Set<String> done) => _edit(
      scope,
      (now) => now.owed.any(done.contains)
          ? now.copyWith(owed: now.owed.difference(done))
          : now);

  // Activity no longer names anything this ledger lost. A later loss stays owed
  Future<void> swept(InteractionLedger ledger) => _edit(
      ledger.scope,
      (now) => now.sweep && identical(now.entries, ledger.entries)
          ? now.copyWith(sweep: false)
          : now);

  void _emit(String albumId) {
    if (!_changes.isClosed) _changes.add(albumId);
  }

  int _fence(String albumId) => _fences[albumId] ?? 0;

  // A pass already under way stores nothing once this returns
  Future<void> forget(String albumId) async {
    _fences[albumId] = _fence(albumId) + 1;
    _ledgers.remove(albumId);
    _served.remove(albumId);
    _trouble.remove(albumId);
    _rebuilds.remove(albumId);
    _asked.removeWhere((k, _) => k.startsWith('$albumId|'));
    await _writes.settled();
  }

  Future<void> stop() async {
    _stopped = true;
    await _writes.settled();
    _ledgers.clear();
    if (!_changes.isClosed) await _changes.close();
  }
}
