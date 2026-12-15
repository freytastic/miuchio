import 'dart:typed_data';

import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/avatar_ref.dart';
import 'package:miuchio/domain/avatar/avatar_publisher.dart';

// A restore brings back keys, not the name and photo this phone kept locally
// Every album still shows them to the other members, so read them back from
// the newest album that has them. Nothing runs once both are known here
class ProfileRecovery {
  final Future<String?> Function() _storedName;
  final void Function(String name) _setName;
  final Future<String?> Function(
      String albumId, String memberToken, String? nameCt) _openName;
  final OwnAvatar _avatar;
  final Future<void> Function(Uint8List jpeg,
      {required String albumId, required String avatarId}) _adoptAvatar;
  final Future<Uint8List?> Function(
      String albumId, String memberToken, AvatarRef ref) _openAvatar;

  ProfileRecovery({
    required Future<String?> Function() storedName,
    required void Function(String name) setName,
    required Future<String?> Function(
            String albumId, String memberToken, String? nameCt)
        openName,
    required OwnAvatar avatar,
    required Future<void> Function(Uint8List jpeg,
            {required String albumId, required String avatarId})
        adoptAvatar,
    required Future<Uint8List?> Function(
            String albumId, String memberToken, AvatarRef ref)
        openAvatar,
  })  : _storedName = storedName,
        _setName = setName,
        _openName = openName,
        _avatar = avatar,
        _adoptAvatar = adoptAvatar,
        _openAvatar = openAvatar;

  // Run after album keys caught up, so the newest copies can be opened
  Future<void> recover(List<AlbumModel> albums) async {
    final selves = [
      for (final a in [
        ...albums
      ]..sort((x, y) => y.updatedAt.compareTo(x.updatedAt)))
        if (a.memberToken case final token?)
          for (final m in a.memberPreviews)
            if (m.memberToken == token) (albumId: a.id, self: m),
    ];
    if (await _storedName() == null) {
      for (final s in selves) {
        if (s.self.nameCt == null) continue;
        final name =
            await _openName(s.albumId, s.self.memberToken, s.self.nameCt);
        if (name != null && name.isNotEmpty) {
          _setName(name);
          break;
        }
      }
    }
    if (_avatar.state == OwnAvatarState.unknown) {
      for (final s in selves) {
        final ref = s.self.avatar;
        if (ref == null) continue;
        final jpeg = await _openAvatar(s.albumId, s.self.memberToken, ref);
        if (jpeg != null) {
          await _adoptAvatar(jpeg, albumId: s.albumId, avatarId: ref.avatarId);
          break;
        }
      }
    }
  }
}
