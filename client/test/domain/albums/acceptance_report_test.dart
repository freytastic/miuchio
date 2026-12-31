import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/domain/albums/acceptance_report.dart';

AlbumModel _album(String id, {bool? accepted, int joins = 1}) =>
    AlbumModel.fromJson({
      'id': id,
      'joins': joins,
      if (accepted != null) 'accepted': accepted,
    });

void main() {
  test('reports only what this phone accepted and the server misses', () async {
    final sent = <(String, int)>[];
    var offline = true;
    final report = AcceptanceReport(
      albums: () => [
        _album('ours', accepted: false, joins: 2),
        _album('not yet', accepted: false),
        _album('known', accepted: true),
        _album('older server'),
      ],
      accepted: (id) => id != 'not yet',
      send: (id, joins) async {
        if (offline) throw StateError('offline');
        sent.add((id, joins));
      },
    );
    await report.run();
    offline = false;
    await report.run();
    await report.run();
    expect(sent, [('ours', 2)]);
  });

  test('an album from disk never says whether the server knows', () {
    final album = _album('a', accepted: false);
    expect(album.copyWith(mediaCount: 3).accepted, isFalse);
    expect(AlbumModel.fromJson(album.toJson()).accepted, isNull);
  });
}
