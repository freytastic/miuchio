import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/providers/app_state.dart';

// Independent of the album screen, so leaving mid request still settles the
// photo. A pending delete only hides the tile, saved files stay until the
// server confirms
Future<bool> deletePhoto({
  required AppState app,
  required MediaApi media,
  required MediaCacheManager? cache,
  required String albumId,
  required MediaRecord record,
}) async {
  final upload = record.uploadId;
  app.hideMedia(albumId, record.id, upload);
  try {
    // Refused if the id now holds another upload than the one shown
    await media.deleteMedia(albumId, record.id, upload: upload);
  } catch (_) {
    app.unhideMedia(albumId, record.id, upload);
    return false;
  }
  app.confirmMediaDeleted(albumId, record.id, upload);
  // A missed realtime event must not bring it back on an offline restart
  try {
    await cache?.markDeleted(albumId, record.id, upload);
  } catch (_) {}
  return true;
}
