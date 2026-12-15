import 'dart:io';

import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const kRestoreMarkerName = 'miuchio_restore_pending';

// A file rather than secure storage, so a reinstall that wipes the keychain
// also drops the marker
class RestoreMarkerFile implements RestoreMarker {
  final File file;
  RestoreMarkerFile(this.file);

  static Future<RestoreMarkerFile> open() async =>
      RestoreMarkerFile(File(p.join(
          (await getApplicationSupportDirectory()).path, kRestoreMarkerName)));

  @override
  Future<bool> exists() => file.exists();

  @override
  Future<void> save() async {
    await file.parent.create(recursive: true);
    await file.writeAsString('1', flush: true);
  }

  @override
  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}
