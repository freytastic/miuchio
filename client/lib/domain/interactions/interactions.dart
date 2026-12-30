import 'dart:async';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'interaction_activity.dart';
import 'interaction_ledger.dart';
import 'interaction_reader.dart';
import 'interaction_sender.dart';
import 'interaction_sync.dart';
import 'photo_thread.dart';
import 'write_gate.dart';

// Hearts and comments as the rest of the app sees them
class Interactions {
  final InteractionStore _store;
  final InteractionSync _sync;
  final InteractionSender _sender;
  final InteractionReader _reader;
  final InteractionActivity _activity;
  final ActivityStore _rows;
  final ActivitySync _rowsSync;
  final Future<void> Function() _refreshUnread;
  final InteractionScope? Function(String albumId) _scopeOf;
  final Future<MediaRecord?> Function(MediaRecord record) _complete;
  final DateTime? Function(String albumId) _createdAt;
  final Set<PhotoThread> _threads = {};
  final _writes = WriteGate();
  Future<void> _listing = Future.value();

  Interactions({
    required InteractionStore store,
    required InteractionSync sync,
    required InteractionSender sender,
    required InteractionReader reader,
    required InteractionActivity activity,
    required ActivityStore rows,
    required ActivitySync rowsSync,
    required Future<void> Function() refreshUnread,
    required AlbumKeyStore keys,
    required InteractionScope? Function(String albumId) scopeOf,
    required Future<MediaRecord?> Function(MediaRecord record) complete,
    required DateTime? Function(String albumId) createdAt,
  })  : _store = store,
        _sync = sync,
        _sender = sender,
        _reader = reader,
        _activity = activity,
        _rows = rows,
        _rowsSync = rowsSync,
        _refreshUnread = refreshUnread,
        _scopeOf = scopeOf,
        _complete = complete,
        _createdAt = createdAt {
    _sync.onOwed = _settleActivity;
    keys.installed.listen((id) => unawaited(_sync.recheck(uuidFromBytes(id))));
  }

  // False while the server or this phone's view of the album rules it out
  bool available(String albumId) => _scopeOf(albumId) != null;

  PhotoThread thread(MediaRecord record) {
    late final PhotoThread thread;
    thread = PhotoThread(
      record: record,
      sync: _sync,
      sender: _sender,
      reader: _reader,
      scopeOf: _scopeOf,
      complete: _complete,
      albumCreatedAt: _createdAt(record.albumId) ?? record.createdAt,
      onDispose: () => _threads.remove(thread),
    );
    _threads.add(thread);
    return thread;
  }

  // The generations of an authoritative listing
  Future<void> listed(Map<String, int> generations) {
    unawaited(_sender.restore());
    return _listing = _sync.checkAll({
      for (final e in generations.entries)
        if (available(e.key)) e.key: e.value,
    });
  }

  // Once Activity holds everything the last listing brought
  Future<void> get caughtUp => _listing;

  // Whether Activity may still open this, once the server has been asked. A
  // first sync that is still running does not make it gone
  Future<bool> stands(InteractionEvent e) async {
    if (!available(e.albumId)) return false;
    await _sync
        .catchUp(e.albumId)
        .timeout(const Duration(seconds: 6), onTimeout: () => false);
    final ledger = await _sync.ledger(e.albumId);
    if (ledger == null) return available(e.albumId);
    return ledger.entries.containsKey(e.interactionId);
  }

  Future<String?> textOf(PhotoCommented e) async {
    final ledger = await _sync.ledger(e.albumId);
    final entry = ledger?.entries[e.interactionId];
    final target = InteractionTarget.of(e.record);
    if (ledger == null || entry == null || target == null) return null;
    return (await _reader.open(ledger, [entry], target)).bodies[entry.id]?.text;
  }

  void hint(String albumId, int generation) {
    if (available(albumId)) _sync.hint(albumId, generation);
  }

  void reconnected() {
    _sender.wake();
    _sync.retryTroubled();
  }

  void paused() {
    _reader.clear();
    for (final t in _threads) {
      t.conceal();
    }
  }

  void resumed() {
    _sender.wake();
    for (final t in _threads) {
      unawaited(t.reveal());
    }
  }

  // What a ledger owes Activity is only crossed off once it was written there
  Future<void> _settleActivity(InteractionLedger ledger) async {
    final album = ledger.scope.albumId;
    if (ledger.sweep) {
      await _write(ledger, () async {
        await _rows.dropInteractions((e) async =>
            e.albumId == album && !await _activity.stands(ledger, e));
        await _sync.swept(ledger);
        await _refreshUnread();
      });
    }
    // Weighing may ask the server for photos, so no wipe waits for it
    final news = await _activity.weigh(ledger);
    if (news.settled.isEmpty) return;
    await _write(ledger, () async {
      await _rows.record(news.events);
      await _sync.settle(ledger.scope, news.settled);
      await _refreshUnread();
    });
  }

  Future<void> _write(InteractionLedger ledger, Future<void> Function() act) =>
      _sync.holds(ledger.scope)
          ? _writes.run(_rowsSync.alarm(act))
          : Future.value();

  Future<void> forgetAlbum(String albumId) async {
    for (final t in _threads.toList()) {
      if (t.record.albumId == albumId) t.close();
    }
    await _sender.forget(albumId);
    await _sync.forget(albumId);
    await _writes.settled();
    _reader.clear();
    await _store.forgetAlbum(albumId);
    await _rows.dropInteractions((e) async => e.albumId == albumId);
    await _refreshUnread();
  }

  Future<bool> holdsAlbum(String albumId) => _store.holdsAlbum(albumId);

  Future<void> stop() async {
    for (final t in _threads.toList()) {
      t.close();
    }
    await _sender.stop();
    await _sync.stop();
    await _writes.settled();
    _reader.clear();
  }
}
