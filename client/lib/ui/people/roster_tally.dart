import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/last_answer.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/ui/providers/app_state.dart';

// Holds member lists only, trust is worked out again on every read so a
// remembered list never carries an old verdict
class RosterTally {
  RosterTally._();

  static final instance = RosterTally._();

  final Map<String, LastAnswer<List<AlbumMember>>> _albums = {};

  LastAnswer<List<AlbumMember>> _of(String albumId) =>
      _albums[albumId] ??= LastAnswer();

  // The listing catches a change whose event this phone missed
  Object _stamp(AppState state, String albumId) {
    final a = state.albums.where((a) => a.id == albumId).firstOrNull;
    return (state.memberChangesIn(albumId), a?.activeMemberCount, a?.joins);
  }

  Future<List<AlbumMember>> _ask(
          AppState state, String albumId, AlbumService api) =>
      _of(albumId).ask(state.userId, _stamp(state, albumId), () async {
        final members = await api.listMembers(albumId);
        // Your own row is always listed, so none at all is a failed fetch
        if (members.isEmpty) throw StateError('members unavailable');
        return members;
      });

  List<AlbumMember>? held(AppState state, String albumId) =>
      _albums[albumId]?.peek(state.userId);

  // Asked of the list in hand, a slow older one can arrive after a newer one
  // was kept
  bool isCurrent(AppState state, String albumId, List<AlbumMember> members) =>
      identical(members, held(state, albumId)) &&
      _albums[albumId]!.isCurrent(state.userId, _stamp(state, albumId));

  Future<List<AlbumMember>> load(
      AppState state, AlbumModel album, AlbumService api) async {
    try {
      return await _ask(state, album.id, api);
    } catch (_) {
      return held(state, album.id) ?? const [];
    }
  }

  // An open album always asks, no event says that someone's key changed
  Future<List<AlbumMember>> refresh(
      AppState state, AlbumModel album, AlbumService api) async {
    expire(album.id);
    try {
      return await _ask(state, album.id, api);
    } catch (_) {
      return const [];
    }
  }

  void expire(String albumId) => _albums[albumId]?.expire();

  void forgetAlbum(String albumId) => _albums.remove(albumId);

  void clear() => _albums.clear();
}
