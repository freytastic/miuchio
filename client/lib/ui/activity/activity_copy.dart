import 'package:miuchio/domain/activity/activity_event.dart';

// Names are sealed per album, so a token alone cannot resolve one
class ActivityNames {
  final String Function(String albumId, String memberToken) memberName;
  final String Function(String albumId) albumTitle;
  const ActivityNames({required this.memberName, required this.albumTitle});
}

class LineCopy {
  final String lead;
  final String rest;
  final String where;
  final String? aside;
  final bool warn;
  const LineCopy({
    required this.lead,
    required this.rest,
    required this.where,
    this.aside,
    this.warn = false,
  });
}

// Covers removal and deletion while offline cleanup may still be queued
const String removedNote = 'You were removed, or the album was deleted. Its '
    'photos are being removed from this phone.';

// One photo asked about by one or more members
LineCopy requestLine(List<RemovalRequested> group, ActivityNames names) {
  final albumId = group.first.albumId;
  final who = [
    for (final e in group) names.memberName(albumId, e.requesterToken)
  ];
  final lead = switch (who.length) {
    1 => who[0],
    2 => '${who[0]} and ${who[1]}',
    3 => '${who[0]}, ${who[1]} and ${who[2]}',
    _ => '${who[0]}, ${who[1]} and ${who.length - 2} others',
  };
  return LineCopy(
    lead: lead,
    rest: ' asked to remove this',
    where: names.albumTitle(albumId),
  );
}

LineCopy lineFor(ActivityEvent e, ActivityNames names) {
  final where = names.albumTitle(e.albumId);
  return switch (e) {
    PhotosAdded() => _photos(e, names, where),
    MemberJoined() => LineCopy(
        lead: names.memberName(e.albumId, e.memberToken),
        rest: ' joined',
        where: where,
      ),
    CoverChanged() => LineCopy(
        lead: names.memberName(e.albumId, e.setBy),
        rest: ' changed the cover photo',
        where: where,
      ),
    MemberLeft() => LineCopy(
        lead: names.memberName(e.albumId, e.memberToken),
        rest: ' left',
        where: where,
        // Removal commits before rotation, which can still fail
        aside: e.rotationPending
            ? 'Miuchio is still locking '
                '${names.memberName(e.albumId, e.memberToken)} out. Until '
                "that's done, they may see new photos."
            : "${names.memberName(e.albumId, e.memberToken)} can't see "
                'anything added from now on.',
        warn: e.rotationPending,
      ),
    SafetyNumberChanged() => LineCopy(
        lead: names.memberName(e.albumId, e.peerToken),
        rest: "'s security code changed",
        where: where,
        aside: e.verified
            ? 'You compared it and it matched.'
            : "You haven't compared it yet.",
        warn: !e.verified,
      ),
    InvitedToAlbum() => LineCopy(
        lead: 'You', rest: ' were added to $where', where: 'On your shelf'),
    OwnerChanged() => LineCopy(
        lead: 'You',
        rest: e.nowMine ? "'re now the owner" : "'re no longer the owner",
        where: where,
        aside: e.nowMine ? 'You can now add and remove people.' : null,
      ),
    RemovedFromAlbum() => LineCopy(
        lead: 'You',
        rest: "'re no longer in $where",
        where: 'No longer on your shelf',
      ),
    RemovalRequested() => requestLine([e], names),
    PhotoHearted() => LineCopy(
        lead: names.memberName(e.albumId, e.author),
        rest: ' hearted your photo',
        where: where,
      ),
    PhotoCommented() => LineCopy(
        lead: names.memberName(e.albumId, e.author),
        rest: e.onMine ? ' left a note on your photo' : ' also left a note',
        where: where,
      ),
    PhotosRemovedByOwner() => LineCopy(
        lead: 'The owner',
        rest: e.count == 1
            ? ' removed your photo'
            : ' removed ${e.count} of your photos',
        where: where,
      ),
  };
}

// The shelf summary counts without attributing, so the row has to read
// properly with nobody named rather than inventing one
LineCopy _photos(PhotosAdded e, ActivityNames names, String where) {
  final plural = e.count == 1 ? 'photo' : 'photos';
  final who = e.uploaderToken;
  if (who == null) {
    return LineCopy(
      lead: '${e.count} $plural',
      rest: e.count == 1 ? ' was added' : ' were added',
      where: where,
    );
  }
  return LineCopy(
    lead: names.memberName(e.albumId, who),
    rest: ' added ${e.count} $plural',
    where: where,
  );
}

// An album row's short line, joined with " · " when it had several
String saidFor(ActivityEvent e, ActivityNames names) {
  switch (e) {
    case InvitedToAlbum():
      return 'You joined';
    case OwnerChanged():
      return e.nowMine ? 'You became the owner' : 'Ownership changed';
    case CoverChanged():
      return '${names.memberName(e.albumId, e.setBy)} changed the cover';
    default:
      final l = lineFor(e, names);
      return '${l.lead}${l.rest}';
  }
}

// Group stored UTC timestamps by the phone's local calendar date
String dayLabel(DateTime at, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final local = at.toLocal();
  final days = DateTime(today.year, today.month, today.day)
      .difference(DateTime(local.year, local.month, local.day))
      .inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return 'Earlier this week';
  if (days < 30) return 'Earlier this month';
  return 'Older';
}

// The page's own words, apart from the event lines
abstract class ActivityCopy {
  static const back = 'Back';
  static const activity = 'Activity';
  static const security = 'Security';
  static const securityHistory = 'Security history';
  static const securityLead =
      'Security codes and changes to who can see your albums';
  static const empty = 'Nothing here yet.';
  static const invitation = 'Album invitation';
  static const onShelf = 'On your shelf';
  static const offShelf = 'No longer on your shelf';
  static const review = 'Review';
  static const open = 'Open';
  static const compare = 'Compare codes';
  static const deletePhoto = 'Delete';
  static const keepPhoto = 'Keep';
  static const answerFailed = "Couldn't do that";
  static String codeChanged(String who) => "$who's security code changed";
  static String compareBody(String who) =>
      'Compare codes with $who in person before trusting new photos from '
      'them.';
}
