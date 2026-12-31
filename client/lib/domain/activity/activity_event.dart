import 'dart:typed_data';

import 'package:miuchio/e2ee/media_record.dart';

// Security groups identity and access changes; Albums groups content
enum ActivityLane { security, albums }

// Album history ages out; security history remains as the access record
const Duration kActivityWindow = Duration(days: 90);

// Whose time it is, the photo's media id or the member's token, and the blob
typedef SealedAt = ({String of, Uint8List wire});

sealed class ActivityEvent {
  // Stable across rederivation, so one upload cannot become a new row on
  // every launch
  final String id;
  final String albumId;
  final DateTime at;
  // Whether at is when it happened, by the phone that did it. Otherwise only
  // its day means anything
  final bool exact;

  const ActivityEvent({
    required this.id,
    required this.albumId,
    required this.at,
    this.exact = false,
  });

  ActivityLane get lane;

  // The time still sealed, until this phone has the album key it needs
  SealedAt? get sealedAt => null;

  ActivityEvent timed(DateTime at) => this;
}

// A pinned peer identity no longer matches what the server serves
class SafetyNumberChanged extends ActivityEvent {
  final String peerToken;
  // Exact key that raised the alarm; Compare must not reread a mutable roster
  // Null only for legacy rows
  final Uint8List? presentedIk;
  final bool verified;
  const SafetyNumberChanged({
    required super.id,
    required super.albumId,
    required super.at,
    required this.peerToken,
    this.presentedIk,
    this.verified = false,
  });

  SafetyNumberChanged asVerified() => SafetyNumberChanged(
        id: id,
        albumId: albumId,
        at: at,
        peerToken: peerToken,
        presentedIk: presentedIk,
        verified: true,
      );

  @override
  ActivityLane get lane => ActivityLane.security;
}

class InvitedToAlbum extends ActivityEvent {
  @override
  final SealedAt? sealedAt;
  const InvitedToAlbum({
    required super.id,
    required super.albumId,
    required super.at,
    super.exact,
    this.sealedAt,
  });

  @override
  ActivityLane get lane => ActivityLane.security;

  @override
  InvitedToAlbum timed(DateTime at) =>
      InvitedToAlbum(id: id, albumId: albumId, at: at, exact: true);
}

class RemovedFromAlbum extends ActivityEvent {
  const RemovedFromAlbum({
    required super.id,
    required super.albumId,
    required super.at,
  });

  @override
  ActivityLane get lane => ActivityLane.security;
}

class MemberJoined extends ActivityEvent {
  final String memberToken;
  @override
  final SealedAt? sealedAt;
  const MemberJoined({
    required super.id,
    required super.albumId,
    required super.at,
    required this.memberToken,
    super.exact,
    this.sealedAt,
  });

  @override
  ActivityLane get lane => ActivityLane.security;

  @override
  MemberJoined timed(DateTime at) => MemberJoined(
      id: id, albumId: albumId, at: at, memberToken: memberToken, exact: true);
}

class MemberLeft extends ActivityEvent {
  final String memberToken;
  // Revocation commits before recovery rotation, which may remain owed
  // The row must not promise a rotation that has not happened
  final bool rotationPending;
  const MemberLeft({
    required super.id,
    required super.albumId,
    required super.at,
    required this.memberToken,
    this.rotationPending = false,
  });

  @override
  ActivityLane get lane => ActivityLane.security;

  MemberLeft settled() => MemberLeft(
        id: id,
        albumId: albumId,
        at: at,
        memberToken: memberToken,
      );
}

// Owning an album decides who can add and remove people
class OwnerChanged extends ActivityEvent {
  final bool nowMine;
  const OwnerChanged({
    required super.id,
    required super.albumId,
    required super.at,
    required this.nowMine,
  });

  @override
  ActivityLane get lane => ActivityLane.security;
}

// Only a chosen cover is news, going back to the newest photo is not
class CoverChanged extends ActivityEvent {
  final String setBy;
  const CoverChanged({
    required super.id,
    required super.albumId,
    required super.at,
    required this.setBy,
  });

  @override
  ActivityLane get lane => ActivityLane.albums;
}

// uploaderToken is null until a media fetch attributes it: the shelf summary
// says how many arrived but never who sent them
class PhotosAdded extends ActivityEvent {
  final int count;
  final String? uploaderToken;
  // The uploader's newest few, so the row can show the photos themselves
  // Kept whole because a thumbnail cannot be opened without its wrap
  final List<MediaRecord> previews;
  const PhotosAdded({
    required super.id,
    required super.albumId,
    required super.at,
    required this.count,
    this.uploaderToken,
    this.previews = const [],
    super.exact,
  });

  @override
  ActivityLane get lane => ActivityLane.albums;

  // The newest photo speaks for the row
  @override
  SealedAt? get sealedAt {
    final newest = previews.firstOrNull;
    final wire = newest?.timeCt;
    return exact || wire == null ? null : (of: newest!.id, wire: wire);
  }

  @override
  PhotosAdded timed(DateTime at) => PhotosAdded(
        id: id,
        albumId: albumId,
        at: at,
        count: count,
        uploaderToken: uploaderToken,
        previews: previews,
        exact: true,
      );
}

// A member asked you, the owner, to remove a photo. Stays until the photo is
// deleted or kept
class RemovalRequested extends ActivityEvent {
  final String requesterToken;
  final String mediaId;
  final MediaRecord record;
  const RemovalRequested({
    required super.id,
    required super.albumId,
    required super.at,
    required this.requesterToken,
    required this.mediaId,
    required this.record,
  });

  @override
  ActivityLane get lane => ActivityLane.albums;
}

class PhotosRemovedByOwner extends ActivityEvent {
  final int count;
  const PhotosRemovedByOwner({
    required super.id,
    required super.albumId,
    required super.at,
    required this.count,
  });

  @override
  ActivityLane get lane => ActivityLane.albums;
}

// Someone's heart or comment. Keeps where it is and never what it said
sealed class InteractionEvent extends ActivityEvent {
  final String interactionId;
  final int seq;
  final String author;
  final MediaRecord record;
  const InteractionEvent({
    required super.id,
    required super.albumId,
    required super.at,
    required this.interactionId,
    required this.seq,
    required this.author,
    required this.record,
    required super.exact,
  });

  @override
  ActivityLane get lane => ActivityLane.albums;
}

class PhotoHearted extends InteractionEvent {
  const PhotoHearted({
    required super.interactionId,
    required super.albumId,
    required super.at,
    required super.seq,
    required super.author,
    required super.record,
    super.exact = true,
  }) : super(id: 'heart:$albumId:$interactionId');
}

class PhotoCommented extends InteractionEvent {
  // Your own photo, else one you commented on before
  final bool onMine;
  const PhotoCommented({
    required super.interactionId,
    required super.albumId,
    required super.at,
    required super.seq,
    required super.author,
    required super.record,
    required this.onMine,
    super.exact = true,
  }) : super(id: 'comment:$albumId:$interactionId');
}
