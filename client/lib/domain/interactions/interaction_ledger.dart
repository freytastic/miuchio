import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/e2ee/authority_records.dart';

// Raised when this app learns to read more, so what an earlier version had to
// skip is fetched again
const int kInteractionReads = 1;

// Whose view of which membership a ledger is. A rejoin starts a new one
class InteractionScope {
  final String account;
  final String albumId;
  final int membership;
  final String self;

  const InteractionScope({
    required this.account,
    required this.albumId,
    required this.membership,
    required this.self,
  });

  @override
  bool operator ==(Object other) =>
      other is InteractionScope &&
      account == other.account &&
      albumId == other.albumId &&
      membership == other.membership &&
      self == other.self;

  @override
  int get hashCode => Object.hash(account, albumId, membership, self);
}

// What is known about a heart or comment without opening it
class InteractionEntry {
  final String id;
  final int seq;
  final int epoch;
  final String author;
  final int generation;
  final String mediaId;
  final String uploadId;
  // When this phone first saw it
  final DateTime seenAt;

  const InteractionEntry({
    required this.id,
    required this.seq,
    required this.epoch,
    required this.author,
    required this.generation,
    required this.mediaId,
    required this.uploadId,
    required this.seenAt,
  });

  // One stay of one member, the unit member notes vouch for
  String get stay => stayOf(author, generation);

  static String stayOf(String author, int generation) => '$author:$generation';

  List<Object> toJson() => [
        id,
        seq,
        epoch,
        author,
        generation,
        mediaId,
        uploadId,
        seenAt.millisecondsSinceEpoch,
      ];

  factory InteractionEntry.fromJson(List<dynamic> j) => InteractionEntry(
        id: j[0] as String,
        seq: j[1] as int,
        epoch: j[2] as int,
        author: j[3] as String,
        generation: j[4] as int,
        mediaId: j[5] as String,
        uploadId: j[6] as String,
        seenAt: DateTime.fromMillisecondsSinceEpoch(j[7] as int, isUtc: true),
      );
}

// Everything one complete pass over the server's pages brought
class InteractionBatch {
  final bool snapshot;
  final int floor;
  final int through;
  final Map<String, RemoteInteraction> live = {};
  final Set<String> deleted = {};
  final Map<String, List<SignedNote>> notes = {};
  // Ids whose record this version of the app cannot read
  final Set<String> unread = {};
  bool incomplete = false;

  InteractionBatch(
      {required this.snapshot, required this.floor, required this.through});
}

// Stays looked at again. Each is either verified or waiting, never both
class CheckedStays {
  // In place of a key once two were vouched for one stay. Neither is believed
  // again
  static const disputed = '';

  final Map<String, String> signers = {};
  final Map<String, List<SignedNote>> waiting = {};
}

// One album's synchronized interactions. Entries sit in fixed pages so a
// change seals one page again and not the whole album
class InteractionLedger {
  static const pageSize = 100;

  final InteractionScope scope;
  final int cursor;
  final bool incomplete;
  final Map<String, InteractionEntry> entries;
  final Map<int, List<String>> pages;
  // New since the first sync and not yet weighed for Activity
  final Set<String> owed;
  // Something went away and Activity may still name it. Saved with the change,
  // because the server never repeats a deletion
  final bool sweep;
  // Held by the server in a form this app could not read
  final Set<String> unread;
  // The kInteractionReads those were skipped under
  final int reads;
  // Verified signing key of each stay, and the notes of those not verified yet
  final Map<String, String> signers;
  final Map<String, List<SignedNote>> notes;

  InteractionLedger({
    required this.scope,
    required this.cursor,
    this.incomplete = false,
    this.entries = const {},
    this.pages = const {},
    this.owed = const {},
    this.sweep = false,
    this.unread = const {},
    this.reads = kInteractionReads,
    this.signers = const {},
    this.notes = const {},
  });

  // The server has something in this album that is not here
  bool get partial => incomplete || unread.isNotEmpty;
  bool get outgrown => unread.isNotEmpty && reads != kInteractionReads;

  // Activity has not caught up with this ledger yet
  bool get owesActivity => sweep || owed.isNotEmpty;

  late final Map<String, List<InteractionEntry>> _byUpload = () {
    final out = <String, List<InteractionEntry>>{};
    for (final e in entries.values) {
      (out[e.uploadId] ??= []).add(e);
    }
    for (final list in out.values) {
      list.sort((a, b) => a.seq.compareTo(b.seq));
    }
    return out;
  }();

  // Oldest first
  List<InteractionEntry> on(String uploadId) => _byUpload[uploadId] ?? const [];

  InteractionLedger copyWith({Set<String>? owed, bool? sweep}) =>
      _with(owed: owed, sweep: sweep);

  InteractionLedger withStays(CheckedStays stays) => _with(
      signers: _signersAfter(this, stays), notes: _notesAfter(this, stays));

  InteractionLedger _with({
    Set<String>? owed,
    bool? sweep,
    Map<String, String>? signers,
    Map<String, List<SignedNote>>? notes,
  }) =>
      InteractionLedger(
        scope: scope,
        cursor: cursor,
        incomplete: incomplete,
        entries: entries,
        pages: pages,
        owed: owed ?? this.owed,
        sweep: sweep ?? this.sweep,
        unread: unread,
        reads: reads,
        signers: signers ?? this.signers,
        notes: notes ?? this.notes,
      );

  static Map<String, String> _signersAfter(
          InteractionLedger? held, CheckedStays stays) =>
      {...?held?.signers, ...stays.signers}
        ..removeWhere((stay, _) => stays.waiting.containsKey(stay));

  static Map<String, List<SignedNote>> _notesAfter(
          InteractionLedger? held, CheckedStays stays) =>
      {...?held?.notes, ...stays.waiting}
        ..removeWhere((stay, _) => stays.signers.containsKey(stay));

  // The ledger after a batch and the pages it touched. A snapshot replaces
  // everything, only its first sightings carry over. Items are news when they
  // came after a cursor the server could still continue from
  static ({InteractionLedger ledger, Set<int> dirty}) fold({
    required InteractionScope scope,
    required InteractionLedger? held,
    required InteractionBatch batch,
    required CheckedStays stays,
    required DateTime now,
  }) {
    final base = batch.snapshot ? null : held;
    final entries = {...?base?.entries};
    final pages = {
      for (final p in (base?.pages ?? const <int, List<String>>{}).entries)
        p.key: [...p.value],
    };
    final dirty = <int>{};

    final gone = {
      for (final id in batch.deleted)
        if (entries.remove(id) != null) id,
    };
    if (gone.isNotEmpty) {
      for (final p in pages.entries) {
        final before = p.value.length;
        p.value.removeWhere(gone.contains);
        if (p.value.length != before) dirty.add(p.key);
      }
    }

    final added = <String>[];
    final arrivals = batch.live.values.toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    var last = pages.keys.fold(0, (a, b) => a > b ? a : b);
    for (final r in arrivals) {
      final known = entries.containsKey(r.id);
      entries[r.id] = InteractionEntry(
        id: r.id,
        seq: r.seq,
        epoch: r.epoch,
        author: r.author,
        generation: r.generation,
        mediaId: r.mediaId,
        uploadId: r.uploadId,
        seenAt: held?.entries[r.id]?.seenAt ?? now,
      );
      if (known) continue;
      added.add(r.id);
      if ((pages[last]?.length ?? 0) >= pageSize) last++;
      (pages[last] ??= []).add(r.id);
      dirty.add(last);
    }

    final notes = _notesAfter(held, stays);
    if (notes.isNotEmpty) {
      final present = {for (final e in entries.values) e.stay};
      notes.removeWhere((stay, _) => !present.contains(stay));
    }
    return (
      ledger: InteractionLedger(
        scope: scope,
        cursor: batch.through,
        incomplete: batch.incomplete,
        entries: entries,
        pages: {
          for (final p in pages.entries)
            if (p.value.isNotEmpty) p.key: p.value,
        },
        owed: {
          for (final id in held?.owed ?? const <String>{})
            if (entries.containsKey(id)) id,
          if (held != null && held.cursor >= batch.floor)
            for (final id in added)
              if (!held.entries.containsKey(id) &&
                  entries[id]!.seq > held.cursor &&
                  entries[id]!.author != scope.self)
                id,
        },
        sweep: batch.snapshot || gone.isNotEmpty || (held?.sweep ?? false),
        unread: {...?base?.unread, ...batch.unread}..removeAll(batch.deleted),
        reads: base?.reads ?? kInteractionReads,
        signers: _signersAfter(held, stays),
        notes: notes,
      ),
      dirty: dirty,
    );
  }
}
