import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'photo_sheets.dart';
import 'talk_copy.dart';

// When each photo was added. The day comes from the server at once, the clock
// joins it when the sealed time opens
class PhotoTimes extends ChangeNotifier {
  final Future<DateTime?> Function(MediaRecord record)? _open;
  final Map<String, DateTime?> _at = {};
  bool _gone = false;

  PhotoTimes(this._open);

  void load(MediaRecord r) {
    if (_open != null && !_at.containsKey(r.id)) unawaited(_load(r));
  }

  Future<void> _load(MediaRecord r) async {
    _at[r.id] = null;
    final at = await _open!(r).catchError((_) => null);
    if (_gone || at == null) return;
    _at[r.id] = at;
    notifyListeners();
  }

  String line(BuildContext context, MediaRecord r, {DateTime? now}) =>
      switch (_at[r.id]) {
        final at? =>
          '${formatPhotoDay(at, now: now)} ${TalkCopy.clock(context, at)}',
        null => formatPhotoDay(r.createdAt, now: now),
      };

  String full(BuildContext context, MediaRecord r) => switch (_at[r.id]) {
        final at? => '${formatFullDay(at)}, ${TalkCopy.clock(context, at)}',
        null => formatFullDay(r.createdAt),
      };

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}
