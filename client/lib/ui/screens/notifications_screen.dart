import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/data/storage/cover_cache.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/domain/activity/activity_derivation.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/activity/activity_copy.dart';
import 'package:miuchio/ui/activity/activity_screen.dart';
import 'package:miuchio/ui/album/delete_photos_panel.dart';
import 'package:miuchio/ui/album/photo_delete.dart';
import 'package:miuchio/ui/album/talk_copy.dart';
import 'package:miuchio/ui/people/security_code.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/screens/album_detail_screen.dart' show PhotoLink;
import 'package:miuchio/ui/shelf/shelf_data.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';

class _Cover extends StatelessWidget {
  final AlbumModel album;

  const _Cover(this.album);

  @override
  Widget build(BuildContext context) {
    context.watch<ShelfCovers?>();
    context.watch<CoverCache?>();
    if (album.previewMedia.isNotEmpty) {
      context.read<ShelfCovers?>()?.ensureCover(album.id, album.previewMedia);
    }
    final bytes = printPhoto(context, album, 0);
    return SizedBox.expand(
      child: bytes == null
          ? null
          : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
    );
  }
}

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
      author: (e) {
        final album = state.albums.where((a) => a.id == e.albumId).firstOrNull;
        if (album?.hasLeft(e.author, interaction: e.seq) ?? false) {
          return TalkCopy.formerMember;
        }
        return state.memberDisplayName(e.albumId, e.author) ?? 'Someone';
      },
      inviter: (albumId) {
        final id = uuidToBytes(albumId);
        final owner = id == null
            ? null
            : context.read<AlbumAuthority?>()?.chain(id)?.currentAdmin.token;
        if (owner == null) return null;
        final token = base64.encode(owner);
        final name = state.memberDisplayName(albumId, token);
        return name == null ? null : (token: token, name: name);
      },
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
      catchUp: () => _catchUp(state, sync, context.read<Interactions?>())
          .timeout(const Duration(seconds: 10), onTimeout: () {}),
      // Photos in an album not yet opened stay hidden, as on the shelf
      thumb: (record) => safety.accepted(record.albumId)
          ? EncryptedThumbnail(
              record: record,
              cache: context.read<MediaCacheManager>(),
            )
          : const SizedBox.expand(),
      cover: (e) {
        final album = state.albums.where((a) => a.id == e.albumId).firstOrNull;
        final now = album?.cover?.coverId;
        return album == null || now == null || e.id != coverChangeId(album.id, now)
            ? null
            : _Cover(album);
      },
      names: names,
      onOpenAlbum: (albumId) => Navigator.of(context).pop(albumId),
      onOpenTalk: (e) => _openTalk(context, e),
      quote: context.read<Interactions?>()?.textOf,
      onCompare: (e) => _compare(context, e, names, store, trust),
      onRemoval: (group, {required delete}) =>
          _answer(context, group, names, delete: delete),
      onUnreadChanged: state.setUnreadNotifications,
      changes: sync.changes,
    );
  }

  static Future<void> _catchUp(
      AppState state, ActivitySync sync, Interactions? interactions) async {
    await state.refreshSummaryOnReturn().catchError((_) {});
    await sync.flush();
    await interactions?.caughtUp;
  }

  static Future<void> _openTalk(
      BuildContext context, InteractionEvent e) async {
    final messenger = ScaffoldMessenger.of(context);
    final stands = await context.read<Interactions?>()?.stands(e) ?? false;
    if (!context.mounted) return;
    final upload = e.record.uploadId;
    if (!stands || upload == null) {
      messenger.showSnackBar(const SnackBar(content: Text(TalkCopy.gone)));
      return;
    }
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop(PhotoLink(
        albumId: e.albumId,
        uploadId: upload,
        comments: e is PhotoCommented,
      ));
    }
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
