import 'package:miuchio/data/models/album_model.dart';

// Tells the server which albums were accepted on this phone, since it sends
// no alerts about an album before that
class AcceptanceReport {
  final Iterable<AlbumModel> Function() _albums;
  final bool Function(String albumId) _accepted;
  final Future<void> Function(String albumId, int joins) _send;
  final Set<(String, int)> _sent = {};

  AcceptanceReport({
    required Iterable<AlbumModel> Function() albums,
    required bool Function(String albumId) accepted,
    required Future<void> Function(String albumId, int joins) send,
  })  : _albums = albums,
        _accepted = accepted,
        _send = send;

  Future<void> run() async {
    for (final a in _albums().toList()) {
      if (a.accepted != false || !_accepted(a.id)) continue;
      final stay = (a.id, a.joins);
      if (!_sent.add(stay)) continue;
      try {
        await _send(a.id, a.joins);
      } catch (_) {
        // The next listing tries again
        _sent.remove(stay);
      }
    }
  }
}
