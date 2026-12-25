import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/api/safety_api.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/e2ee/media_record.dart';

import 'photo_sheets.dart';
import 'safety_copy.dart';

typedef Say = void Function(String message);

// True once the owner was asked
Future<bool> askRemoval(
  BuildContext context,
  MediaRecord record, {
  required String ownerToken,
  required String? owner,
  required Say say,
}) async {
  final media = context.read<MediaApi>();
  final ok = await confirmSheet(
    context,
    key: 'ask-removal',
    title: SafetyCopy.askTitle,
    body: SafetyCopy.askBody(owner),
    confirm: SafetyCopy.askSend,
    cancel: SafetyCopy.cancel,
  );
  final upload = record.uploadId;
  if (!ok) return false;
  try {
    if (upload == null) throw StateError('photo listed before upload ids');
    await media.requestRemoval(record.albumId, record.id, ownerToken, upload);
  } catch (_) {
    say(SafetyCopy.askFailed);
    return false;
  }
  say(SafetyCopy.asked(owner));
  return true;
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
