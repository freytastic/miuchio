import 'dart:typed_data';

import 'package:miuchio/data/models/album_summary.dart';

import 'activity_event.dart';

// What the last authoritative shelf summary said about one album
class AlbumSnapshot {
  final String albumId;
  final int mediaCount;
  final int mediaGeneration;
  final List<String> memberTokens;
  // When each was added, still sealed. Not kept with the snapshot
  final Map<String, Uint8List> memberTimes;
  final String? myRole;
  final String? selfToken;
  final bool rotationRequired;
  // Partial member lists cannot prove joins or departures
  final bool membersComplete;
  final DateTime? latestActivityAt;
  // The chosen cover and who set it, null while the newest photo leads
  final String? coverId;
  final String? coverSetBy;
  final List<RemovalRequest> removalRequests;
  final List<OwnerRemoval> ownerRemovals;

  const AlbumSnapshot({
    required this.albumId,
    required this.mediaCount,
    required this.mediaGeneration,
    required this.memberTokens,
    required this.myRole,
    required this.latestActivityAt,
    this.memberTimes = const {},
    this.selfToken,
    this.rotationRequired = false,
    this.membersComplete = true,
    this.coverId,
    this.coverSetBy,
    this.removalRequests = const [],
    this.ownerRemovals = const [],
  });

  SealedAt? timeOf(String? token) {
    final wire = memberTimes[token];
    return token == null || wire == null ? null : (of: token, wire: wire);
  }
}

// Reconstructs changes without network, storage, or hidden clocks
List<ActivityEvent> deriveActivity({
  // null means never observed; an empty map is a real empty baseline
  // Conflating them swallows the first invitation
  required Map<String, AlbumSnapshot>? previous,
  required Map<String, AlbumSnapshot> current,
  required DateTime now,
}) {
  // Reused member tokens need observation time to distinguish later rejoins
  // The recorder commits rows and snapshot together to prevent duplicates
  final seen = now.millisecondsSinceEpoch;

  // Emitting a row per historical photo would bury the user on first launch,
  // so the first pass only learns the baseline. Owner removals are the
  // exception, a restored phone would otherwise never hear of them
  if (previous == null) {
    return [
      for (final album in current.values)
        ..._removedByOwner(album, const [], seen),
    ];
  }

  final out = <ActivityEvent>[];

  for (final album in current.values) {
    var before = previous[album.albumId];
    // Only photos carry server time; membership is dated when observed
    final photoAt = album.latestActivityAt ?? now;

    if (before == null) {
      // History from before your invitation is not news to you
      if (album.myRole != 'admin') {
        out.add(InvitedToAlbum(
          id: 'invited:${album.albumId}:$seen',
          albumId: album.albumId,
          at: now,
          sealedAt: album.timeOf(album.selfToken),
        ));
        out.addAll(_removedByOwner(album, const [], seen));
        continue;
      }
      // Model a new owned album from its empty, owner only baseline
      final self = album.selfToken;
      before = AlbumSnapshot(
        albumId: album.albumId,
        mediaCount: 0,
        mediaGeneration: 0,
        memberTokens: self == null || !album.membersComplete
            ? album.memberTokens
            : [self],
        myRole: album.myRole,
        latestActivityAt: null,
      );
    }

    // media_generation counts uploads while mediaCount is net of deletions
    final added = album.mediaGeneration - before.mediaGeneration;
    if (added > 0) {
      out.add(PhotosAdded(
        id: 'added:${album.albumId}:${album.mediaGeneration}',
        albumId: album.albumId,
        at: photoAt,
        count: added,
      ));
    }

    final cover = album.coverId;
    final setBy = album.coverSetBy;
    if (cover != null &&
        setBy != null &&
        cover != before.coverId &&
        setBy != album.selfToken) {
      out.add(CoverChanged(
        id: coverChangeId(album.albumId, cover),
        albumId: album.albumId,
        at: now,
        setBy: setBy,
      ));
    }

    out.addAll(_removedByOwner(album, before.ownerRemovals, seen));

    final mine = album.myRole == 'admin';
    if (before.myRole != null &&
        album.myRole != null &&
        mine != (before.myRole == 'admin')) {
      out.add(OwnerChanged(
        id: 'owner:${album.albumId}:$seen',
        albumId: album.albumId,
        at: now,
        nowMine: mine,
      ));
    }

    // A member sliding into a capped list is not evidence of a join
    final rosterKnown = before.membersComplete && album.membersComplete;
    final was = rosterKnown ? before.memberTokens.toSet() : const <String>{};
    final is_ = rosterKnown ? album.memberTokens.toSet() : const <String>{};
    for (final token in is_.difference(was)) {
      out.add(MemberJoined(
        id: 'joined:${album.albumId}:$token:$seen',
        albumId: album.albumId,
        at: now,
        memberToken: token,
        sealedAt: album.timeOf(token),
      ));
    }
    for (final token in was.difference(is_)) {
      out.add(MemberLeft(
        id: 'left:${album.albumId}:$token:$seen',
        albumId: album.albumId,
        at: now,
        memberToken: token,
        rotationPending: album.rotationRequired,
      ));
    }
  }

  for (final gone in previous.keys.where((id) => !current.containsKey(id))) {
    out.add(RemovedFromAlbum(
      id: 'removed:$gone:$seen',
      albumId: gone,
      at: now,
    ));
  }

  return out;
}

List<ActivityEvent> _removedByOwner(
    AlbumSnapshot album, List<OwnerRemoval> before, int seen) {
  final known = {for (final r in before) r.uploadId};
  final removed = [
    for (final r in album.ownerRemovals)
      if (!known.contains(r.uploadId)) r
  ];
  if (removed.isEmpty) return const [];
  return [
    PhotosRemovedByOwner(
      id: 'ownerremoved:${album.albumId}:$seen',
      albumId: album.albumId,
      at: removed.map((r) => r.at).reduce((a, b) => a.isAfter(b) ? a : b),
      count: removed.length,
    )
  ];
}

String coverChangeId(String albumId, String coverId) =>
    'cover:$albumId:$coverId';

String removalRequestId(String albumId, RemovalRequest r) =>
    'removal:$albumId:${r.id}';

// Requests mirror the server rather than its history. previous holds only
// the requests already recorded, so the first observation offers them all
({List<(String, RemovalRequest)> open, List<String> gone}) diffRemovalRequests({
  required Map<String, AlbumSnapshot>? previous,
  required Map<String, AlbumSnapshot> current,
}) {
  final recorded = {
    for (final a in (previous ?? const <String, AlbumSnapshot>{}).values)
      for (final r in a.removalRequests) removalRequestId(a.albumId, r)
  };
  final live = {
    for (final a in current.values)
      for (final r in a.removalRequests) removalRequestId(a.albumId, r)
  };
  return (
    open: [
      for (final a in current.values)
        for (final r in a.removalRequests)
          if (!recorded.contains(removalRequestId(a.albumId, r))) (a.albumId, r)
    ],
    gone: [for (final id in recorded) if (!live.contains(id)) id],
  );
}
