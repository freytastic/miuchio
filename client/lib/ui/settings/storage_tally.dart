import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/storage/media_catalog.dart';

typedef AlbumUse = ({AlbumModel album, int photos, int bytes});
typedef AccountUse = ({int used, int quota});

// Storage remembers its last answer so opening the page again shows it at
// once. An album is recounted when its photo count moved, and the server is
// asked again when your own uploads changed, both at least every 10 minutes
class StorageTally {
  StorageTally._();

  static final instance = StorageTally._();
  static const _stale = Duration(minutes: 10);

  String? _user;
  AccountUse? _account;
  DateTime? _fetchedAt;
  int? _knownAtFetch;
  final Map<String, ({int count, int photos, int bytes, DateTime at})> _albums =
      {};

  // Another account on this phone never sees the last one's numbers
  void _own(String? user) {
    if (user == _user) return;
    _user = user;
    _account = null;
    _fetchedAt = null;
    _knownAtFetch = null;
    _albums.clear();
  }

  AccountUse? cachedAccount(String? user) {
    _own(user);
    return _account;
  }

  List<AlbumUse> cachedSplit(String? user, List<AlbumModel> albums) {
    _own(user);
    return _sorted([
      for (final a in albums)
        if (_albums[a.id] case final c? when c.bytes > 0)
          (album: a, photos: c.photos, bytes: c.bytes),
    ]);
  }

  // Only your own uploads count toward your space, and every one of them was
  // sent from this phone, so the local catalog splits it exactly
  Future<List<AlbumUse>> split(
      String? user, List<AlbumModel> albums, MediaCatalog catalog) async {
    _own(user);
    _albums.removeWhere((id, _) => !albums.any((a) => a.id == id));
    for (final a in albums) {
      final me = a.memberToken;
      if (me == null) continue;
      // The catalog can fill in later without the count moving, so a count
      // that held still is trusted only for a while
      final had = _albums[a.id];
      if (had != null &&
          had.count == a.mediaCount &&
          DateTime.now().difference(had.at) < _stale) {
        continue;
      }
      final mine = (await catalog.listRecordsForAlbum(a.id))
          .where((r) => r.uploaderToken == me);
      if (user != _user) return const [];
      _albums[a.id] = (
        count: a.mediaCount,
        photos: mine.length,
        bytes: mine.fold<int>(0, (n, r) => n + r.blobSize + (r.thumbSize ?? 0)),
        at: DateTime.now(),
      );
    }
    return cachedSplit(user, albums);
  }

  // A failed fetch keeps showing the last known answer
  Future<AccountUse?> account(String? user, int known, UserService api) async {
    _own(user);
    final at = _fetchedAt;
    if (_account != null &&
        at != null &&
        DateTime.now().difference(at) < _stale &&
        known == _knownAtFetch) {
      return _account;
    }
    final fresh = await api.getStorage();
    if (user != _user) return null;
    if (fresh != null) {
      _account = fresh;
      _fetchedAt = DateTime.now();
      _knownAtFetch = known;
    }
    return _account;
  }

  List<AlbumUse> _sorted(List<AlbumUse> list) =>
      list..sort((a, b) => b.bytes.compareTo(a.bytes));
}
