import 'dart:typed_data';

import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/mk_seal.dart';

// When something was added, to the minute, sealed under the album MK by the
// phone that did it, so the server stores it without being able to read it
//   time_ct = u32_be(epoch) || VER||NONCE||TAG||CT(u64_be seconds)
// The AAD binds it to one photo or one member of one album
class SealedTime {
  static const int length = 4 + 1 + 12 + 16 + 8;

  static final Uint8List _photoTag =
      Uint8List.fromList('miuchio.photo-time-v1'.codeUnits);
  static final Uint8List _memberTag =
      Uint8List.fromList('miuchio.member-time-v1'.codeUnits);

  final Uint8List _tag;
  final Uint8List _id;

  SealedTime.photo(Uint8List mediaId)
      : _tag = _photoTag,
        _id = mediaId;

  SealedTime.member(Uint8List memberToken)
      : _tag = _memberTag,
        _id = memberToken;

  Future<Uint8List> seal(
      AlbumKeyStore keys, Uint8List albumId, int epoch, DateTime at) {
    final clear = Uint8List(8);
    ByteData.sublistView(clear)
        .setUint64(0, InteractionBody.minuteOf(at), Endian.big);
    return MkSeal.seal(keys, albumId, epoch, clear, (e) => _aad(albumId, e));
  }

  // Seconds as the other phone claims them, null until it can be opened
  Future<int?> open(
      AlbumKeyStore keys, Uint8List albumId, Uint8List wire) async {
    if (wire.length != length) return null;
    final clear =
        await MkSeal.open(keys, albumId, wire, (e) => _aad(albumId, e));
    if (clear == null) return null;
    return ByteData.sublistView(clear).getUint64(0, Endian.big);
  }

  Uint8List _aad(Uint8List albumId, int epoch) {
    final u32 = Uint8List(4);
    ByteData.sublistView(u32).setUint32(0, epoch, Endian.big);
    return Uint8List.fromList([..._tag, ...albumId, ..._id, ...u32]);
  }
}
