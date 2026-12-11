import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/app/profile_recovery.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/album_summary.dart';
import 'package:miuchio/data/models/avatar_ref.dart';
import 'package:miuchio/domain/avatar/avatar_publisher.dart';

AvatarRef _ref(String id) => AvatarRef(
    avatarId: id,
    blobSize: 1,
    blobSha256: Uint8List(32),
    keyCt: Uint8List(1));

AlbumModel _album(String id, int day, {String? name, String? avatar}) =>
    AlbumModel(
      id: id,
      nameCt: null,
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, day),
      memberToken: 'me',
      memberPreviews: [
        const MemberPreview(memberToken: 'other', nameCt: 'theirs'),
        MemberPreview(
            memberToken: 'me',
            nameCt: name,
            avatar: avatar == null ? null : _ref(avatar)),
      ],
    );

class _Own implements OwnAvatar {
  @override
  OwnAvatarState state;
  _Own(this.state);
  @override
  Uint8List? get jpeg => null;
  @override
  String? get revision => null;
  @override
  String? publishedTo(String albumId) => null;
  @override
  Future<void> markPublished(String a, String b, String c) async {}
}

void main() {
  late String? stored;
  late List<String> names;
  late List<(String, String)> adopted;

  ProfileRecovery recovery(OwnAvatarState avatar) => ProfileRecovery(
        storedName: () async => stored,
        setName: names.add,
        openName: (albumId, token, ct) async =>
            token == 'me' ? '$ct from $albumId' : null,
        avatar: _Own(avatar),
        adoptAvatar: (jpeg, {required albumId, required avatarId}) async =>
            adopted.add((albumId, avatarId)),
        openAvatar: (albumId, token, ref) async =>
            token == 'me' ? Uint8List(1) : null,
      );

  setUp(() {
    stored = null;
    names = [];
    adopted = [];
  });

  final albums = [
    _album('old', 1, name: 'Ali', avatar: 'av-old'),
    _album('new', 9, name: 'Aliya', avatar: 'av-new'),
    _album('bare', 12),
  ];

  test('a restored phone takes its own name and photo from the newest album',
      () async {
    await recovery(OwnAvatarState.unknown).recover(albums);
    expect(names, ['Aliya from new']);
    expect(adopted, [('new', 'av-new')]);
  });

  test('what this phone already knows is never replaced', () async {
    stored = 'Kept';
    await recovery(OwnAvatarState.removed).recover(albums);
    expect(names, isEmpty);
    expect(adopted, isEmpty);
  });
}
