import 'dart:math';

import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'interaction_ledger.dart';
import 'interaction_reader.dart';
import 'interaction_time.dart';

// Which new hearts and comments are news for this person, and which rows a
// later change took back
class InteractionActivity {
  final InteractionReader _reader;
  // The album's confirmed photos, null when they could not be fetched
  final Future<List<MediaRecord>?> Function(String albumId) _media;
  final DateTime? Function(String albumId) _createdAt;

  InteractionActivity({
    required InteractionReader reader,
    required Future<List<MediaRecord>?> Function(String albumId) media,
    required DateTime? Function(String albumId) createdAt,
  })  : _reader = reader,
        _media = media,
        _createdAt = createdAt;

  // Anything not settled is weighed again once its key, note or photo is here
  Future<({List<InteractionEvent> events, Set<String> settled})> weigh(
      InteractionLedger ledger) async {
    final events = <InteractionEvent>[];
    final settled = <String>{};
    final album = ledger.scope.albumId;
    final created = _createdAt(album);
    if (ledger.owed.isEmpty || created == null) {
      return (events: events, settled: settled);
    }
    final media = await _media(album);
    if (media == null) return (events: events, settled: settled);
    final photos = {for (final r in media) r.uploadId: r};

    final byUpload = <String, List<InteractionEntry>>{};
    for (final id in ledger.owed) {
      final e = ledger.entries[id]!;
      (byUpload[e.uploadId] ??= []).add(e);
    }
    for (final MapEntry(key: upload, value: entries) in byUpload.entries) {
      final record = photos[upload];
      final target = record == null ? null : InteractionTarget.of(record);
      if (target == null) continue;
      final mine = record!.uploaderToken == ledger.scope.self;
      // Someone else's photo without a word from this person is not news
      final own = [
        for (final e in ledger.on(upload))
          if (e.author == ledger.scope.self) e,
      ];
      if (!mine && own.isEmpty) {
        settled.addAll(entries.map((e) => e.id));
        continue;
      }
      final opened = await _reader.open(ledger, entries, target);
      final joined = mine ? null : await _joined(ledger, own, target);
      for (final e in entries) {
        final body = opened.bodies[e.id];
        if (body == null) {
          if (opened.unopened[e.id] == Unopened.damaged) settled.add(e.id);
          continue;
        }
        final heart = body.kind == InteractionKind.heart;
        if (joined != null && (heart || e.seq < joined.comment)) {
          // An own item that cannot be opened yet may be the comment before it
          if (heart || e.seq < joined.unknown) settled.add(e.id);
          continue;
        }
        settled.add(e.id);
        final time = InteractionTime.of(
            sentAt: body.sentAt, seenAt: e.seenAt, albumCreatedAt: created);
        final at = time.at.isAfter(e.seenAt) ? e.seenAt : time.at;
        events.add(heart
            ? PhotoHearted(
                interactionId: e.id,
                albumId: album,
                at: at,
                seq: e.seq,
                author: e.author,
                record: record,
                exact: !time.seen)
            : PhotoCommented(
                interactionId: e.id,
                albumId: album,
                at: at,
                seq: e.seq,
                author: e.author,
                record: record,
                onMine: mine,
                exact: !time.seen));
      }
    }
    return (events: events, settled: settled);
  }

  // Which stored rows still stand after something was removed
  Future<bool> stands(InteractionLedger ledger, InteractionEvent event) async {
    final entry = ledger.entries[event.interactionId];
    if (entry == null) return false;
    if (event is! PhotoCommented || event.onMine) return true;
    final target = InteractionTarget.of(event.record);
    if (target == null) return false;
    final own = [
      for (final e in ledger.on(entry.uploadId))
        if (e.author == ledger.scope.self && e.seq < entry.seq) e,
    ];
    final joined = await _joined(ledger, own, target);
    return joined.comment < entry.seq || joined.unknown < entry.seq;
  }

  // Where this person's 1st comment sits, and their 1st item that cannot
  // be opened yet and so could be an earlier one. Past every entry when none
  Future<({int comment, int unknown})> _joined(InteractionLedger ledger,
      List<InteractionEntry> own, InteractionTarget target) async {
    final opened = await _reader.open(ledger, own, target);
    var comment = _never;
    var unknown = _never;
    for (final e in own) {
      if (opened.bodies[e.id]?.kind == InteractionKind.comment) {
        comment = min(comment, e.seq);
      } else if (opened.unopened[e.id] case final why?
          when why != Unopened.damaged) {
        unknown = min(unknown, e.seq);
      }
    }
    return (comment: comment, unknown: unknown);
  }

  static const int _never = 1 << 62;
}
