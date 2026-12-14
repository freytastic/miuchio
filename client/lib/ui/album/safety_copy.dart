import 'package:miuchio/domain/safety/reporter.dart';

abstract final class SafetyCopy {
  static const report = 'Report';
  static const reportPhotoTitle = 'Report this photo';
  static const reportPhotoAction = 'Report photo';
  static String reportPersonTitle(String? name) =>
      name == null ? 'Report this person' : 'Report $name';
  static const reportAsk = 'Why are you reporting this?';
  static const reportNote = 'Add a note (optional)';
  static const reportNoteMax = 500;
  static const reportPhotoConsent =
      'Only I see this photo and your answer. No one in the album is told.';
  static const reportSend = 'Send report';
  static const reportReviewer =
      'Only the reviewer sees your report. No one in the album is notified.';
  static const addNote = 'Add a note';
  static const reportSent = 'Report sent';
  static const reportFailed = "Couldn't send. Try again.";
  static const cancel = 'Cancel';

  static String reason(ReportReason r) => switch (r) {
        ReportReason.sexual => 'Inappropriate',
        ReportReason.violence => 'Violent or disturbing',
        ReportReason.harassment => 'Bullying or hateful',
        ReportReason.childSafety => 'A child may be at risk',
        ReportReason.other => 'Something else',
      };

  static const block = 'Block';
  static String blockTitle(String? name) =>
      name == null ? 'Block this person?' : 'Block $name?';
  static const blockAndRemove = 'Block and remove';
  static String blockAsk(String name) =>
      'You and $name won’t be able to add each other to albums.';
  static String alsoRemove(String name) => 'Also remove $name';
  static const alsoLeave = 'Also leave this album';
  static String loseAccess(String name) => '$name will lose access.';
  static const chooseBeforeLeave =
      'You’ll choose what happens to your photos before you leave.';
  static String bothStay(String title) => 'You’ll both stay in “$title”.';
  static const continueLeave = 'Continue';
  static String blockName(String name) => 'Block $name';
  static const blockedAndLeft = 'Blocked and left the album';
  static const blockFailed = "Couldn't block them. Try again.";
  static String blocked(String? name) =>
      name == null ? 'Blocked' : '$name is blocked';

  static const codeTitle = 'Security code';
  static String codeChanged(String name) =>
      'This code changed. Check it again with $name.';
  static const codeChangedShort = 'Code changed';
  static const codeUnavailable = 'Code unavailable';
  static const codeMismatchTitle = 'Leave this code unverified';
  static String codeMismatchBody(String name) =>
      'Contact $name another way before sharing more photos.';
  static const codeAskTitle = 'Did every digit match?';
  static String codeAskBody(String name) =>
      'Only verify if you compared all three rows with $name.';
  static String codeCompare(String name) =>
      'Compare with $name in person or on a call. Tap a row to keep your '
      'place.';
  static const allMatch = 'All digits match';
  static const noMatch = 'They don’t match';
  static const goBack = 'Go back';
  static const yesVerify = 'Yes, verify';
  static const verified = 'Verified';
  static const done = 'Done';
  static const close = 'Close';

  static const untitled = 'Untitled album';
  static String gateInvitedBy(String? name) =>
      '${name ?? 'Someone'} invited you to';
  static const gateBody = 'Photos stay hidden until you open it.';
  static const gateOpen = 'Open album';
  static const gateLeave = 'Leave';
  static const gateBlockAndLeave = 'Block and leave';
  static String gateBlockTitle(String? name) =>
      'Block ${name ?? 'them'} and leave?';
  static String gateBlockBody(String? name, String title) =>
      'You’ll block ${name ?? 'them'} and leave $title without opening it.';
  static String gateLeaveTitle(String title) => 'Leave “$title”?';
  static const gateLeaveBody = 'You’ll need another invitation to come back.';
  static const gateCancel = 'Cancel';
  static const gateLeaveFailed = "Couldn't leave the album. Try again.";

  static const blockedTitle = 'Blocked';
  static const blockedSubtitle = 'People you block can’t add you to albums.';
  static const noneBlocked = 'No one is blocked';
  static const blockedEmpty = 'People you block will appear here.';
  static const blockedLoadFailed = "Couldn't load your blocked list.";
  static String blockedCount(int n) => n == 1 ? '1 person' : '$n people';
  static const unknownPerson = 'Unknown person';
  // Today and Yesterday are the only days without a space, and read lower
  // case inside the line
  static String blockedOn(String day) =>
      'Blocked ${day.contains(' ') ? day : day.toLowerCase()}';
  static String unblockLabel(String? name, String day) =>
      'Unblock ${name ?? 'person blocked $day'}';
  static const unblock = 'Unblock';
  static String unblockAsk(String? name) => 'Unblock ${name ?? 'this person'}?';
  // The date stands in for a name this phone no longer has
  static String unblockBody(String? since) =>
      '${since == null ? '' : 'You blocked them on $since. '}You’ll be able to '
      'add each other to albums again.';
  static String unblocked(String? name) =>
      name == null ? 'Person unblocked' : '$name unblocked';
  static const nameMissing = 'Why is a name missing?';
  static const nameMissingBody = 'Miuchio remembers blocked names on this '
      'phone. After a reinstall, a name may be missing, but the person stays '
      'blocked.';
  static const unblockFailed = "Couldn't unblock them. Try again.";

  static const addBlocked = "You can't add this person.";
}
