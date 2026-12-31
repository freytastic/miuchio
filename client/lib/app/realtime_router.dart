import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/realtime_service.dart';
import 'package:miuchio/data/models/album_summary.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/domain/albums/album_cleanup.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/epoch_processor.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/e2ee/member_removal.dart';
import 'package:miuchio/e2ee/rotation_recovery.dart';
import 'package:miuchio/ui/providers/app_state.dart';

// Routes live server events to the services that own them
class RealtimeRouter {
  final IdentityService identity;
  final EpochProcessor epochProcessor;
  final MediaCacheManager mediaCache;
  final AppState appState;
  final ActivitySync activitySync;
  final AlbumCleanupQueue albumCleanup;
  final MemberRemovalCoordinator memberRemoval;
  final RotationRecoveryScheduler rotationRecovery;
  final AlbumAuthority authority;
  final Interactions interactions;
  final void Function(String albumId) onAlbumDeleted;

  RealtimeRouter({
    required this.identity,
    required this.epochProcessor,
    required this.mediaCache,
    required this.appState,
    required this.activitySync,
    required this.albumCleanup,
    required this.memberRemoval,
    required this.rotationRecovery,
    required this.authority,
    required this.interactions,
    required this.onAlbumDeleted,
  });

  void handle(RealtimeEvent ev) {
    switch (ev.type) {
      case 'e2ee.opk_low':
        identity.replenishOpks();
      case 'e2ee.epoch_changed':
        _epochChanged(ev.payload);
      case 'e2ee.media_added':
        _mediaAdded(ev.payload);
      case 'e2ee.album_deleted':
        final albumStr = ev.payload['album_id'] as String?;
        if (albumStr != null) onAlbumDeleted(albumStr);
      case 'e2ee.media_deleted':
        _mediaDeleted(ev.payload);
      case 'e2ee.interactions_changed':
        final albumStr = ev.payload['album_id'];
        final generation = ev.payload['interaction_generation'];
        if (albumStr is String && generation is int) {
          interactions.hint(albumStr, generation);
        }
      case 'e2ee.member_added' || 'e2ee.member_updated':
        final albumStr = ev.payload['album_id'] as String?;
        if (albumStr == null) return;
        appState.refreshSummarySoon();
        appState.notifyMemberChanged(albumStr);
      case 'e2ee.member_revoked':
        _memberRevoked(ev.payload);
      case 'e2ee.admin_changed':
        _adminChanged(ev.payload);
      // Carries only the album id, the listing says what changed
      case 'e2ee.album_updated':
        appState.refreshSummarySoon();
    }
  }

  void _epochChanged(Map<String, dynamic> payload) {
    final albumStr = payload['album_id'] as String?;
    final epoch = payload['epoch'];
    final joined = payload['joined'] == true;
    if (albumStr == null || epoch is! int) return;
    final albumId = uuidToBytes(albumStr);
    if (albumId == null) return;
    epochProcessor
        .handleEvent(albumId: albumId, epoch: epoch, joined: joined)
        .catchError((_) {});
  }

  // The role on screen is the server's word either way. A record that fails
  // to verify only keeps this device trusting the admin it knew, so keys
  // the new admin vouches for are refused until the chain checks out
  void _adminChanged(Map<String, dynamic> payload) {
    final albumStr = payload['album_id'] as String?;
    if (albumStr == null) return;
    final albumId = uuidToBytes(albumStr);
    if (albumId == null) return;
    unawaited(() async {
      try {
        await authority.sync(albumId);
      } catch (_) {}
      appState.refreshSummarySoon();
      appState.notifyMemberChanged(albumStr);
    }());
  }

  void _mediaAdded(Map<String, dynamic> payload) {
    final albumStr = payload['album_id'] as String?;
    final mediaStr = payload['media_id'] as String?;
    if (albumStr == null || mediaStr == null) return;
    final recJson = payload['record'];
    if (recJson is Map<String, dynamic>) {
      try {
        final r = MediaRecord.fromJson(recJson);
        unawaited(mediaCache.acceptNewMedia(r));
      } catch (_) {
        unawaited(mediaCache.prefetch(albumStr, mediaStr));
      }
    } else {
      unawaited(mediaCache.prefetch(albumStr, mediaStr));
    }
    final gen = payload['media_generation'];
    if (gen is int) {
      appState.applyMediaAdded(albumStr, gen,
          preview: recJson is Map<String, dynamic>
              ? PreviewMedia.tryFromRecordJson(recJson)
              : null);
    }
    appState.notifyMediaAdded(albumStr, mediaStr);
    activitySync.nudge();
  }

  void _mediaDeleted(Map<String, dynamic> payload) {
    final albumStr = payload['album_id'] as String?;
    final ids = payload['media_ids'];
    if (albumStr == null || ids is! List) return;
    final named = payload['upload_ids'];
    final uploads =
        named is List && named.length == ids.length ? named : const [];
    unawaited(() async {
      var news = false;
      for (final (i, id) in ids.indexed) {
        if (id is! String) continue;
        // An older server names only the id, so what is held here is meant
        final said = i < uploads.length ? uploads[i] : null;
        final upload = said is String ? said : await mediaCache.uploadOf(id);
        if (appState.confirmMediaDeleted(albumStr, id, upload)) news = true;
        await mediaCache.markDeleted(albumStr, id, upload);
      }
      // Our own delete already had its listing, only the count is left
      if (news) {
        appState.notifyMediaRemoved(albumStr);
      } else {
        appState.refreshSummarySoon();
      }
    }());
  }

  void _memberRevoked(Map<String, dynamic> payload) {
    final albumStr = payload['album_id'] as String?;
    final tokenB64 = payload['member_token'] as String?;
    if (albumStr == null || tokenB64 == null) return;
    final albumId = uuidToBytes(albumStr);
    if (albumId == null) return;
    final token = base64.decode(base64.normalize(tokenB64));
    String? myTokenB64;
    for (final a in appState.albums) {
      if (a.id == albumStr) {
        myTokenB64 = a.memberToken;
        break;
      }
    }
    // Tokens are compared only for routing here, not as secrets
    final isSelf = myTokenB64 != null &&
        listEquals(base64.decode(base64.normalize(myTokenB64)), token);
    if (isSelf) {
      unawaited(albumCleanup.albumGone(albumStr).catchError((_) {}));
    } else {
      memberRemoval.onOtherRemoved(albumId, token);
      appState.refreshSummarySoon();
      unawaited(rotationRecovery.request(albumId));
    }
    appState.notifyMemberChanged(albumStr);
  }

  // Settles SPK state before processing wraps, even for accounts with no albums
  Future<void> catchUpAfterReconnect() async {
    try {
      await identity.settleSpkState();
    } catch (_) {/*diagnostics are logged inside */}

    final ids = <Uint8List>[];
    for (final a in appState.albums) {
      final b = uuidToBytes(a.id);
      if (b != null) ids.add(b);
    }
    if (ids.isEmpty) return;
    try {
      await epochProcessor.catchUpAll(ids);
      appState.refreshAlbumNames();
      await rotationRecovery.checkAll(ids);
    } catch (_) {}
  }
}
