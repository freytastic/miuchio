import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/app/device_wipe.dart';
import 'package:miuchio/data/storage/session_moved_marker.dart';

void main() {
  // A failed wipe must leave the next launch a reason to clear again
  test('the wipe leaves the moved mark for after its check', () async {
    final dir = await Directory.systemTemp.createTemp('moved_mark');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/$kSessionMovedMarkerName').writeAsString('1');
    await File('${dir.path}/album.db').writeAsString('x');

    await emptyDir(dir);

    expect(dir.listSync().map((e) => e.uri.pathSegments.last),
        [kSessionMovedMarkerName]);
  });
}
