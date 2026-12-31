import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'interaction_ledger.dart';
import 'interaction_reader.dart';
import 'interaction_sender.dart';
import 'interaction_sync.dart';
import 'interaction_time.dart';
import 'interaction_trouble.dart';
import 'pending_interaction.dart';

class ThreadItem {
  // More than one only for hearts a person left in earlier stays
  final List<String> ids;
  final int seq;
  final String author;
  final String text;
  final bool mine;
  final InteractionTime time;
  final bool sending;
  final bool uncertain;

  const ThreadItem({
    required this.ids,
    required this.seq,
    required this.author,
    required this.text,
    required this.mine,
    required this.time,
    this.sending = false,
    this.uncertain = false,
  });

  // Empty for a tap the server has not been told about yet
  String get id => ids.isEmpty ? '' : ids.first;

  @override
  bool operator ==(Object other) =>
      other is ThreadItem &&
      listEquals(ids, other.ids) &&
      seq == other.seq &&
      author == other.author &&
      text == other.text &&
      mine == other.mine &&
      time.at == other.time.at &&
      time.seen == other.time.seen &&
      sending == other.sending &&
      uncertain == other.uncertain;

  @override
  int get hashCode =>
      Object.hash(id, seq, author, text, time.at, sending, uncertain);
}

// The hearts and comments of one upload as the open viewer shows them
class PhotoThread extends ChangeNotifier {
  final MediaRecord record;
  final InteractionSync _sync;
  final InteractionSender _sender;
  final InteractionReader _reader;
  final InteractionScope? Function(String albumId) _scopeOf;
  final Future<MediaRecord?> Function(MediaRecord record) _complete;
  final DateTime _albumCreatedAt;
  final DateTime Function() _now;
  final VoidCallback? onDispose;

  late final List<StreamSubscription<String>> _subs;
  InteractionTarget? _target;
  bool _disposed = false;
  bool _concealed = false;
  bool _reading = false;
  bool _again = false;
  // The sender may hold a refusal, which only a listener picks up
  bool _heard = false;
  // What listeners were last told, nothing is said twice
  List<Object?> _told = const [];
  Timer? _retry;
  int _retries = 0;

  static const List<Duration> _retryAfter = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 60),
  ];

  PhotoThread({
    required this.record,
    required InteractionSync sync,
    required InteractionSender sender,
    required InteractionReader reader,
    required InteractionScope? Function(String albumId) scopeOf,
    required Future<MediaRecord?> Function(MediaRecord record) complete,
    required DateTime albumCreatedAt,
    this.onDispose,
    DateTime Function()? now,
  })  : _sync = sync,
        _sender = sender,
        _reader = reader,
        _scopeOf = scopeOf,
        _complete = complete,
        _albumCreatedAt = albumCreatedAt,
        _now = now ?? (() => DateTime.now().toUtc()) {
    _subs = [
      _sync.changes.where((a) => a == record.albumId).listen((_) => _read()),
      _sender.changes.where((u) => u == _uploadId).listen((_) {
        _heard = true;
        _read();
      }),
    ];
    unawaited(_start());
  }

  List<ThreadItem> hearts = const [];
  // Oldest first by the server's order, whatever the clocks said
  List<ThreadItem> comments = const [];
  // Items nobody can open. The owner may still remove them
  List<String> damaged = const [];
  int unverified = 0;
  // Not openable yet, for want of a key or because reading it failed
  int waiting = 0;
  bool hearted = false;
  bool heartSending = false;
  // Everything the server has named is here
  bool current = false;
  // The server holds items it could not serve
  bool incomplete = false;
  bool offline = false;
  bool failed = false;
  // The album is gone from this phone, nothing here may stay on screen
  bool closed = false;

  // Drops what is on screen while the app is away, reveal brings it back
  void conceal() {
    _concealed = true;
    _retry?.cancel();
    hearts = const [];
    comments = const [];
    current = false;
    _tell();
  }

  void _tell() {
    _heard = false;
    _told = _shown;
    notifyListeners();
  }

  List<Object?> get _shown => [
        ...hearts,
        null,
        ...comments,
        null,
        ...damaged,
        unverified,
        waiting,
        hearted,
        heartSending,
        commentSending,
        current,
        incomplete,
        offline,
        failed,
        canAct,
      ];

  // What is held comes back first, whatever the network does
  Future<void> reveal() async {
    _concealed = false;
    await _read();
    await refresh();
  }

  void close() {
    closed = true;
    conceal();
  }

  bool get canAct =>
      !closed && _target != null && _scopeOf(record.albumId) != null;
  bool get commentSending =>
      comments.any((c) => c.sending && c.mine) || _composing;
  bool _composing = false;

  String? get _uploadId =>
      _target == null ? record.uploadId : uuidFromBytes(_target!.uploadId);

  Future<void> _start() async {
    _target = InteractionTarget.of(record);
    await _read();
    if (!_disposed && !_sync.isCurrent(record.albumId)) await refresh();
  }

  Future<void> refresh() async {
    await _sync.catchUp(record.albumId);
    if (!_disposed) await _read();
  }

  // A photo this phone just uploaded may not be listed yet
  Future<void> _findTarget() async {
    if (_target != null || closed) return;
    final full = await _complete(record).catchError((_) => null);
    if (!_disposed && full != null) _target = InteractionTarget.of(full);
  }

  // Asks again by itself while something keeps this photo from being current
  void _retryLater() {
    if (_target != null && !offline && !failed) {
      _retry?.cancel();
      _retries = 0;
      return;
    }
    if (_retry?.isActive ?? false) return;
    final wait = _retryAfter[_retries.clamp(0, _retryAfter.length - 1)];
    _retries++;
    _retry = Timer(wait, () => unawaited(refresh()));
  }

  void toggleHeart() {
    final scope = _scopeOf(record.albumId);
    final target = _target;
    if (scope == null || target == null) return;
    final on = _sender.heartWanted(uuidFromBytes(target.uploadId)) ?? hearted;
    _sender.setHeart(scope, target, !on);
  }

  Future<void> send(String text) async {
    final scope = _scopeOf(record.albumId);
    final target = _target;
    if (scope == null || target == null || commentSending) return;
    _composing = true;
    _tell();
    try {
      await _sender.comment(scope, target, text);
    } finally {
      _composing = false;
      if (!_disposed) await _read();
    }
  }

  Future<void> remove(List<String> ids, {required bool asOwner}) async {
    final scope = _scopeOf(record.albumId);
    final upload = _uploadId;
    if (scope == null || upload == null) return;
    await _sender.remove(scope, upload, ids, asOwner: asOwner);
  }

  Future<void> removeAllBy(String id) async {
    final scope = _scopeOf(record.albumId);
    if (scope != null) await _sender.removeAllBy(scope, id);
  }

  (String text, RefusalReason reason)? takeReturned() {
    final upload = _uploadId;
    return upload == null ? null : _sender.takeReturned(upload);
  }

  RefusalReason? takeHeartRefusal() {
    final upload = _uploadId;
    return upload == null ? null : _sender.takeHeartRefusal(upload);
  }

  Future<void> _read() async {
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        await _compose();
      } while (_again && !_disposed);
    } finally {
      _reading = false;
    }
  }

  Future<void> _compose() async {
    await _findTarget();
    final target = _target;
    final scope = _scopeOf(record.albumId);
    if (_disposed || closed || _concealed || scope == null) return;
    if (target == null) return _retryLater();
    final upload = uuidFromBytes(target.uploadId);
    final ledger = await _sync.ledger(record.albumId);
    final entries = [
      for (final e in ledger?.on(upload) ?? const <InteractionEntry>[])
        if (!_sender.isRemoved(record.albumId, e.id)) e,
    ];
    final opened = ledger == null
        ? OpenedInteractions()
        : await _reader.open(ledger, entries, target);
    if (_disposed ||
        closed ||
        _concealed ||
        _scopeOf(record.albumId) != scope) {
      return;
    }

    final byHeart = <String, ThreadItem>{};
    final talk = <ThreadItem>[];
    for (final e in entries) {
      final body = opened.bodies[e.id];
      if (body == null) continue;
      final item = ThreadItem(
        ids: [
          if (body.kind == InteractionKind.heart) ...?byHeart[e.author]?.ids,
          e.id,
        ],
        seq: e.seq,
        author: e.author,
        text: body.text,
        mine: e.author == scope.self,
        time: _time(body, e.seenAt),
      );
      if (body.kind == InteractionKind.heart) {
        byHeart[e.author] = item;
      } else {
        talk.add(item);
      }
    }

    final cursor = ledger?.cursor ?? -1;
    for (final p in _sender.landedOn(upload, cursor)) {
      if (_sender.isRemoved(record.albumId, p.id)) continue;
      p.body.kind == InteractionKind.heart
          ? byHeart[scope.self] ??= _own(p, scope)
          : talk.add(_own(p, scope));
    }
    final comment = _sender.commentOn(upload);
    if (comment != null && !talk.any((c) => c.id == comment.id)) {
      talk.add(_own(comment, scope,
          sending: true, uncertain: _sender.isUncertain(comment.id)));
    }

    final wanted = _sender.heartWanted(upload);
    if (wanted == false) byHeart.remove(scope.self);
    if (wanted == true) {
      byHeart[scope.self] ??= ThreadItem(
        ids: const [],
        seq: 0,
        author: scope.self,
        text: '',
        mine: true,
        time: _time(
            InteractionBody.heart(sentAt: InteractionBody.minuteOf(_now())),
            _now()),
        sending: true,
      );
    }

    hearts = byHeart.values.toList();
    comments = talk;
    hearted = byHeart.containsKey(scope.self);
    heartSending = wanted != null;
    damaged = _of(opened, Unopened.damaged);
    unverified = _of(opened, Unopened.unverified).length;
    waiting = _of(opened, Unopened.missingKey).length +
        _of(opened, Unopened.failed).length;
    current = _sync.isCurrent(record.albumId);
    incomplete = ledger?.partial ?? false;
    final trouble = _sync.troubleWith(record.albumId);
    offline = trouble == SyncTrouble.offline;
    failed = trouble != null && !offline;
    _retryLater();
    if (_heard || !listEquals(_shown, _told)) _tell();
  }

  static List<String> _of(OpenedInteractions o, Unopened why) => [
        for (final e in o.unopened.entries)
          if (e.value == why) e.key,
      ];

  ThreadItem _own(PendingInteraction p, InteractionScope scope,
          {bool sending = false, bool uncertain = false}) =>
      ThreadItem(
        ids: [p.id],
        seq: 0,
        author: scope.self,
        text: p.body.text,
        mine: true,
        time: _time(p.body, p.firstTried),
        sending: sending,
        uncertain: uncertain,
      );

  InteractionTime _time(InteractionBody body, DateTime seenAt) =>
      InteractionTime.of(
        sentAt: body.sentAt,
        seenAt: seenAt,
        albumCreatedAt: _albumCreatedAt,
      );

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    onDispose?.call();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
