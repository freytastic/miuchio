import 'dart:typed_data';

import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/authority_records.dart';

// Finds the key a heart or comment must be signed with, for the exact stay it
// was written in. A name or the server's roster is never enough
class InteractionSigners {
  final AlbumAuthority _authority;
  final Future<Uint8List> Function() _ownIk;
  final Uint8List? Function(Uint8List albumId) _selfToken;
  // Signing keys this phone already bound to a member
  final Uint8List? Function(Uint8List albumId, Uint8List memberToken) _bound;

  InteractionSigners({
    required AlbumAuthority authority,
    required Future<Uint8List> Function() ownIk,
    required Uint8List? Function(Uint8List albumId) selfToken,
    required Uint8List? Function(Uint8List albumId, Uint8List memberToken)
        bound,
  })  : _authority = authority,
        _ownIk = ownIk,
        _selfToken = selfToken,
        _bound = bound;

  Future<Uint8List?> resolve(Uint8List albumId, Uint8List token, int generation,
      List<SignedNote> notes) async {
    final vouched =
        (await _authority.verifySender(albumId, token, generation, notes))
            ?.ikPub;
    final admin = _authority
        .chain(albumId)
        ?.admins
        .values
        .where((a) => a.generation == generation && _eq(a.token, token))
        .firstOrNull
        ?.ikPub;
    if (vouched != null && admin != null && !_eq(vouched, admin)) return null;
    final ik = vouched ?? admin;

    // Nobody else can sign with this phone's key, so an old stay needs no note
    if (ik == null) return _isSelf(albumId, token) ? _ownIk() : null;
    return await admits(albumId, token, ik) ? ik : null;
  }

  // Whether a key verified earlier still agrees with what this phone holds
  Future<bool> admits(Uint8List albumId, Uint8List token, Uint8List ik) async {
    if (_isSelf(albumId, token)) return _eq(ik, await _ownIk());
    final bound = _bound(albumId, token);
    return bound == null || _eq(ik, bound);
  }

  bool _isSelf(Uint8List albumId, Uint8List token) {
    final self = _selfToken(albumId);
    return self != null && _eq(self, token);
  }

  static bool _eq(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a[i] ^ b[i];
    }
    return d == 0;
  }
}
