import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/domain/interactions/interaction_time.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/sealed_time.dart';

import 'activity_event.dart';

// Opens the time the other phone wrote down for a photo or a member
class ActivityTimes {
  final AlbumKeyStore _keys;
  final DateTime? Function(String albumId) _createdAt;
  final DateTime Function() _now;

  ActivityTimes(
      {required AlbumKeyStore keys,
      required DateTime? Function(String albumId) createdAt,
      DateTime Function()? now})
      : _keys = keys,
        _createdAt = createdAt,
        _now = now ?? DateTime.now;

  // Null while the key is missing, and for a time that cannot be true
  Future<ActivityEvent?> open(ActivityEvent e) async {
    final sealed = e.sealedAt;
    final album = uuidToBytes(e.albumId);
    final created = _createdAt(e.albumId);
    if (sealed == null || album == null || created == null) return null;
    final slot = _slot(e, sealed.of);
    if (slot == null) return null;
    final sentAt = await slot.open(_keys, album, sealed.wire);
    if (sentAt == null) return null;
    // A photo's own time is the server's hour, so it says nothing about when
    // this phone first heard of it
    final seenAt = e is PhotosAdded ? _now() : e.at;
    final time = InteractionTime.of(
        sentAt: sentAt, seenAt: seenAt, albumCreatedAt: created);
    if (time.seen) return null;
    return e.timed(time.at.isAfter(seenAt) ? seenAt : time.at);
  }

  static SealedTime? _slot(ActivityEvent e, String of) {
    if (e is PhotosAdded) {
      final Uint8List? media = uuidToBytes(of);
      return media == null ? null : SealedTime.photo(media);
    }
    try {
      return SealedTime.member(base64.decode(base64.normalize(of)));
    } on FormatException {
      return null;
    }
  }
}
