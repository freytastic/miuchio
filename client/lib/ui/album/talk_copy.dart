import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/interaction_time.dart';

import 'photo_sheets.dart';

abstract final class TalkCopy {
  static const heartPhoto = 'Heart photo';
  static const takeBackHeart = 'Take back heart';
  static const seeHearts = 'See who hearted this photo';
  static String heartCount(int n) => n == 1 ? '1 heart' : '$n hearts';
  static const notesTitle = 'Photo notes';
  static const notes = 'Notes';
  static String noteCount(int n) => n == 1 ? '1 note' : '$n notes';
  static const openPhoto = 'Open photo';

  static const closeNotes = 'Close photo notes';
  static const noHearts = 'No hearts yet';
  static const heartedThis = 'hearted this';
  static const empty = 'No notes on this photo yet';
  static const loading = 'Loading notes';
  static const unopened = 'Some notes could not be opened';
  static const unverified = 'Some earlier activity could not be verified';
  static const offline =
      'You’re offline. New notes and hearts need a connection.';
  static const updatingKeys = 'Updating album keys';
  static const unavailable =
      'Notes aren’t available right now. Try again later.';
  static const stale = 'Couldn’t check for newer notes';
  static const sending = 'Sending';
  static const checking = 'Checking whether this was sent';

  static const hint = 'Leave a note for the album';
  static const send = 'Send';
  static String left(int n) => n < 0
      ? '${-n} too many'
      : n == 0
          ? 'That’s the most a comment can hold'
          : '$n left';

  static const heartsTitle = 'Hearts';
  static const closeHearts = 'Close hearts';
  static const nobody = 'No one has hearted this photo yet';
  static const manage = 'Manage';
  static const done = 'Done';
  static const takeBack = 'Take back';
  static const remove = 'Remove';
  static String removeHeartOf(String who) => 'Remove $who’s heart';
  static String removeNoteOf(String who) => 'Remove $who’s note';

  static const formerMember = 'Former member';
  static const gone = 'That’s no longer available.';
  static const unavailableItem = 'Unavailable item';
  static const delete = 'Delete';
  static const keep = 'Keep';

  static const deleteNoteTitle = 'Delete your note?';
  static const deleteNote = 'Delete note';
  // Without a name the title points at the one that was picked
  static String removeNoteTitle(String? who) =>
      who == null ? 'Remove this note?' : 'Remove $who’s note?';
  static const removeNote = 'Remove note';
  static const removeNoteBody = 'The note will disappear for everyone in the '
      'album. You can’t undo this.';
  static const keepNote = 'Keep note';
  static const deleteItemTitle = 'Delete this item?';
  static const deleteItemBody =
      'Nobody can open it, so there’s no telling whose it is or what it says. '
      'It disappears for everyone in the album.';
  static const deleteItem = 'Delete item';

  static String removeHeartTitle(String? who) =>
      who == null ? 'Remove this heart?' : 'Remove $who’s heart?';
  static String removeHeartBody(String? who) => who == null
      ? 'The heart will disappear for everyone in the album.'
      : 'The heart will disappear for everyone in the album. '
          '$who can heart this photo again.';
  static const keepHeart = 'Keep heart';
  static const removeHeart = 'Remove heart';

  static const deleteAll = 'Delete all from this person';
  static const deleteAllTitle = 'Delete all from this person?';
  static String deleteAllBody(String album) =>
      'All their notes and hearts in “$album” will disappear for everyone, '
      'on every photo and from every time they were in the album. Photos and '
      'everyone else’s notes stay.';
  static const deleteAllMain = 'Delete all';

  static String refused(RefusalReason why) => switch (why) {
        RefusalReason.updatingKeys =>
          'This album is updating its keys. Try again in a minute.',
        RefusalReason.photoChanged => 'This photo was replaced or deleted.',
        RefusalReason.notAllowed => 'You can’t do that in this album anymore.',
        RefusalReason.albumFull =>
          'This album can’t hold any more notes and hearts.',
        RefusalReason.tooFast => 'That’s a lot at once. Try again in a minute.',
        RefusalReason.hourFull => 'That’s a lot at once. Try again in an hour.',
        RefusalReason.dayFull =>
          'That’s a lot for one day in this album. Try again tomorrow.',
        RefusalReason.paused =>
          'Notes and hearts are paused right now. Try again later.',
        RefusalReason.offline =>
          'You’re offline. Try again when you’re connected.',
        RefusalReason.unavailable => unavailable,
        RefusalReason.unresolved =>
          'Couldn’t confirm whether that was sent. Check before you send it '
              'again.',
        RefusalReason.other => 'That didn’t work. Try again.',
      };

  static String when(BuildContext context, InteractionTime time,
      {DateTime? now}) {
    final at = time.at.toLocal();
    final today = (now ?? DateTime.now()).toLocal();
    if (!time.seen && today.difference(at) < const Duration(minutes: 1)) {
      return 'Now';
    }
    final said = '${formatPhotoDay(at, now: today)} ${clock(context, at)}';
    return time.seen ? 'Seen $said' : said;
  }

  static String clock(BuildContext context, DateTime at) =>
      MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()),
              alwaysUse24HourFormat:
                  MediaQuery.alwaysUse24HourFormatOf(context))
          .toLowerCase();

  // "Noor", "Noor and Sam", "Noor, Sam and 2 others". People who left share a
  // label, so they are counted instead of repeated
  static String together(List<String> people) {
    final known = [
      for (final p in people)
        if (p != formerMember) p
    ];
    final left = people.length - known.length;
    if (left > 1 && known.length < 2) {
      final former = '$left former members';
      return known.isEmpty ? former : '${known.single} and $former';
    }
    final named = [...known, if (left == 1) formerMember];
    if (people.length < 3) return named.join(' and ');
    final rest = people.length - 2;
    return '${named.take(2).join(', ')} and $rest '
        '${rest == 1 ? 'other' : 'others'}';
  }
}

// Other people's text with anything that could reorder or hide it taken out
String plainText(String text) => text.replaceAll(_unseen, '');

final RegExp _unseen = RegExp('[\\u0000-\\u0009\\u000B-\\u001F\\u007F-\\u009F'
    '\\u202A-\\u202E\\u2066-\\u2069]');

// What a comment is sent as, and how much of the limit it takes
String draftText(String typed) =>
    typed.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

int draftBytes(String typed) => utf8.encode(draftText(typed)).length;

// Which way a comment reads, by its first letter
TextDirection directionOf(String text) {
  for (final r in text.runes) {
    if (r >= 0x0590 && r <= 0x08FF || r >= 0xFB1D && r <= 0xFEFC) {
      return TextDirection.rtl;
    }
    if (r >= 0x41 && r <= 0x5A || r >= 0x61 && r <= 0x7A || r >= 0xC0) {
      return TextDirection.ltr;
    }
  }
  return TextDirection.ltr;
}
