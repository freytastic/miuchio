import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/activity/activity_copy.dart';
import 'package:miuchio/ui/activity/activity_screen.dart';
import 'package:miuchio/ui/album/delete_photos_panel.dart';
import 'package:miuchio/ui/album/photo_delete.dart';
import 'package:miuchio/ui/people/security_code.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final store = context.read<ActivityFeed>();
    final trust = context.read<IdentityTrust>();
    final sync = context.read<ActivitySync>();
    final safety = context.watch<SafetyStore>();
    final names = ActivityNames(
      memberName: (albumId, token) =>
          state.memberDisplayName(albumId, token) ?? 'Someone',
      albumTitle: (id) => state.albumDisplayName(id) ?? 'an album',
    );

    return ActivityScreen(
      store: store,
      shelf: (albumId) => state.albums.any((a) => a.id == albumId)
          ? !safety.accepted(albumId)
          : null,
      refresh: () async {
        await sync.flush();
        await _settleVerified(store, trust);
      },
      // Photos in an album not yet opened stay hidden, as on the shelf
      thumb: (record) => safety.accepted(record.albumId)
          ? EncryptedThumbnail(
              record: record,
              cache: context.read<MediaCacheManager>(),
            )
          : const SizedBox.expand(),
      names: names,
      onOpenAlbum: (albumId) => Navigator.of(context).pop(albumId),
      onCompare: (e) => _compare(context, e, names, store, trust),
      onRemoval: (group, {required delete}) =>
          _answer(context, group, names, delete: delete),
      onUnreadChanged: state.setUnreadNotifications,
      changes: sync.changes,
    );
  }

  static Future<bool> _answer(
    BuildContext context,
    List<RemovalRequested> group,
    ActivityNames names, {
    required bool delete,
  }) async {
    final e = group.first;
    final app = context.read<AppState>();
    final media = context.read<MediaApi>();
    final cache = context.read<MediaCacheManager>();
    final activity = context.read<ActivityStore>();
    final messenger = ScaffoldMessenger.of(context);
    var done = false;
    if (delete) {
      // Asked about the owner's own photo, nobody else is told
      final me = app.albums
          .where((a) => a.id == e.albumId)
          .firstOrNull
          ?.memberToken;
      final others = e.record.uploaderToken == me ? 0 : 1;
      if (!await askDeletePhotos(context,
          album: names.albumTitle(e.albumId),
          photos: [e.record],
          others: others)) {
        return false;
      }
      done = await deletePhoto(
          app: app,
          media: media,
          cache: cache,
          albumId: e.albumId,
          record: e.record);
    } else {
      final upload = e.record.uploadId;
      try {
        if (upload != null) {
          await media.keepMedia(e.albumId, e.mediaId, upload);
          done = true;
        }
      } catch (_) {}
    }
    if (!done) {
      messenger.showSnackBar(
          const SnackBar(content: Text(ActivityCopy.answerFailed)));
      app.refreshSummarySoon();
      return false;
    }
    for (final r in group) {
      await activity.remove(r.id);
    }
    app.refreshSummarySoon();
    return true;
  }

  // Compare the alarm key, never a later roster key
  static Future<void> _compare(
    BuildContext context,
    SafetyNumberChanged e,
    ActivityNames names,
    ActivityFeed store,
    IdentityTrust trust,
  ) async {
    final ik = e.presentedIk;
    final album = uuidToBytes(e.albumId);
    // Rows recorded before the key was kept can only point at the album
    if (ik == null || album == null) {
      Navigator.of(context).pop(e.albumId);
      return;
    }
    final digits = await trust.safetyNumber(albumId: album, peerIkPub: ik);
    if (!context.mounted) return;

    Future<void>? verifying;
    await showSecurityCode(
      context,
      name: names.memberName(e.albumId, e.peerToken),
      digits: digits,
      state: TrustState.changed,
      subtitle: names.albumTitle(e.albumId),
      onVerify: () {
        verifying = () async {
          try {
            await trust.markVerified(
                albumId: album, memberToken: e.peerToken, peerIkPub: ik);
          } on VerificationNotSaved {
            // The album alarms again after a restart, so no "it matched"
            return;
          }
          await store.resolveVerified(e);
        }();
      },
    );
    // The sheet closes before its verification writes finish
    await verifying?.catchError((_) {});
  }

  // Settle only when this album's pin agrees with the verified key
  static Future<void> _settleVerified(
      ActivityFeed store, IdentityTrust trust) async {
    for (final r in await store.read(lane: ActivityLane.security)) {
      final e = r.event;
      if (e is! SafetyNumberChanged || e.verified) continue;
      final Uint8List? ik = e.presentedIk;
      final album = uuidToBytes(e.albumId);
      if (ik == null || album == null) continue;
      if (await trust.isResolved(
          albumId: album, memberToken: e.peerToken, peerIkPub: ik)) {
        await store.resolveVerified(e);
      }
    }
  }
}
