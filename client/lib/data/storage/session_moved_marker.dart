import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const kSessionMovedMarkerName = 'miuchio_session_moved';

// Set when a restore on another phone ended this phone's session and its
// keys. The wipe keeps this file and it goes only once the wipe is verified,
// so a failed or interrupted wipe runs again at the next launch
abstract class SessionMovedMark {
  static Future<File> _file() async => File(p.join(
      (await getApplicationSupportDirectory()).path, kSessionMovedMarkerName));

  static Future<bool> isSet() async => (await _file()).exists();

  static Future<void> set() async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString('1', flush: true);
  }

  static Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }
}
