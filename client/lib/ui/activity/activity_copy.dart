import 'package:flutter/widgets.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/album/talk_copy.dart';

typedef Inviter = ({String token, String name});

// Names are sealed per album, so a token alone cannot resolve one
class ActivityNames {
  final String Function(String albumId, String memberToken) memberName;
  final String Function(String albumId) albumTitle;
  final String Function(InteractionEvent e)? _author;
  final Inviter? Function(String albumId)? _inviter;
  const ActivityNames({
    required this.memberName,
    required this.albumTitle,
    String Function(InteractionEvent e)? author,
    Inviter? Function(String albumId)? inviter,
  })  : _author = author,
        _inviter = inviter;

  // Who added you, null when they cannot be named
  Inviter? inviter(String albumId) => _inviter?.call(albumId);

  // Who wrote it, which may be someone no longer in the album
  String author(InteractionEvent e) =>
      _author?.call(e) ?? memberName(e.albumId, e.author);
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
  return LineCopy(
    lead: _together(who),
    rest: ' asked to remove this',
    where: names.albumTitle(albumId),
  );
}

String _together(List<String> who) => switch (who.length) {
      1 => who[0],
      2 => '${who[0]} and ${who[1]}',
      3 => '${who[0]}, ${who[1]} and ${who[2]}',
      _ => '${who[0]}, ${who[1]} and ${who.length - 2} others',
    };

// Events of one day that read as one row: a person's photos in an album, the
// hearts on a photo, a person's notes on a photo
String rowKey(ActivityEvent e) => switch (e) {
      PhotosAdded() => 'photos:${e.albumId}:${e.uploaderToken}',
      PhotoHearted() => 'hearts:${e.record.uploadId}',
      PhotoCommented() => 'notes:${e.record.uploadId}:${e.author}',
      _ => e.id,
    };

// Each person who hearted, the latest first
List<InteractionEvent> heartedBy(List<ActivityEvent> group) {
  final people = <String>{};
  return [
    for (final e in group)
      if (e is PhotoHearted && people.add(e.author)) e
  ];
}

// Part of a timeline row, strong for the names in it
typedef Said = ({String text, bool strong});

Said _name(String text) => (text: text, strong: true);
Said _say(String text) => (text: text, strong: false);

// One row of the timeline, its events newest first
List<Said> sentenceFor(List<ActivityEvent> group, ActivityNames names) {
  final e = group.first;
  final album = _name(names.albumTitle(e.albumId));
  String member(String token) => names.memberName(e.albumId, token);
  switch (e) {
    case PhotosAdded(:final uploaderToken):
      final count =
          group.whereType<PhotosAdded>().fold(0, (n, p) => n + p.count);
      if (uploaderToken == null) {
        return [
          _say(count == 1 ? 'A photo was' : '$count photos were'),
          _say(' added in '),
          album,
        ];
      }
      return [
        _name(member(uploaderToken)),
        _say(' added ${_count(count, 'photo')} in '),
        album,
      ];
    case PhotoHearted():
      return [
        _name(TalkCopy.together(
            [for (final h in heartedBy(group)) names.author(h)])),
        _say(' hearted your photo'),
      ];
    case PhotoCommented(:final onMine):
      final notes = _count(group.length, 'note');
      return [
        _name(names.author(e)),
        _say(onMine ? ' left $notes on your photo' : ' also left $notes'),
      ];
    case CoverChanged():
      return [_name(member(e.setBy)), _say(' changed the cover of '), album];
    case MemberJoined():
      return [_name(member(e.memberToken)), _say(' joined '), album];
    case MemberLeft():
      return [_name(member(e.memberToken)), _say(' left '), album];
    case OwnerChanged():
      return [
        _say('You’re ${e.nowMine ? 'now' : 'no longer'} the owner of '),
        album,
      ];
    case InvitedToAlbum():
      return [_say('You joined '), album];
    case RemovedFromAlbum():
      return [_say('You’re no longer in '), album];
    case PhotosRemovedByOwner():
      return [
        _say('The owner removed '
            '${e.count == 1 ? 'your photo' : '${e.count} of your photos'}'
            ' from '),
        album,
      ];
    case SafetyNumberChanged():
      return [_name(member(e.peerToken)), _say('’s security code changed')];
    case RemovalRequested():
      return [
        _name(member(e.requesterToken)),
        _say(' asked to remove a photo from '),
        album,
      ];
  }
}

// An album that waits to be opened says only who added you
List<Said> invitationTo(String albumId, ActivityNames names) {
  final album = _name(names.albumTitle(albumId));
  final by = names.inviter(albumId);
  return by == null
      ? [_say('You’re invited to '), album]
      : [_name(by.name), _say(' invited you to '), album];
}

String _count(int n, String one) => n == 1 ? 'a $one' : '$n ${one}s';

// The time when the phone that did it said so, else only the day, which the
// heading already gives for today and yesterday
String? whenFor(BuildContext context, ActivityEvent e, {DateTime? now}) {
  final day = dayLabel(e.at, now: now);
  if (day != 'Today' && day != 'Yesterday') return formatPhotoDay(e.at, now: now);
  return e.exact ? TalkCopy.clock(context, e.at) : null;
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
    InteractionEvent() => LineCopy(
        lead: names.author(e),
        rest: e is PhotoHearted ? ' hearted your photo' : ' left a note',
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
