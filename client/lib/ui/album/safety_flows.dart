import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/data/api/safety_api.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/domain/safety/reporter.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'photo_sheets.dart';
import 'safety_copy.dart';

typedef Say = void Function(String message);

// True when a report went out
Future<bool> reportPhoto(BuildContext context, MediaRecord record,
    {required Say say}) async {
  final reporter = context.read<Reporter>();
  final draft = await askPhotoReport(context);
  if (draft == null) return false;
  return _send(() => reporter.photo(record, draft), say);
}

Future<void> reportPerson(
  BuildContext context, {
  required String albumId,
  required String memberToken,
  required ReportDraft draft,
  required Say say,
}) =>
    _send(() => context.read<Reporter>().person(albumId, memberToken, draft),
        say);

Future<bool> _send(Future<void> Function() send, Say say) async {
  try {
    await send();
    say(SafetyCopy.reportSent);
    return true;
  } catch (_) {
    say(SafetyCopy.reportFailed);
    return false;
  }
}

// True once blocked. Says only a failure, the caller names what it did
Future<bool> block(
  SafetyApi api,
  SafetyStore store, {
  required String albumId,
  required String memberToken,
  required String? name,
  required Say say,
}) async {
  try {
    final b = await api.block(albumId, memberToken);
    await store.rememberBlock(b.id, name);
  } catch (_) {
    say(SafetyCopy.blockFailed);
    return false;
  }
  return true;
}
