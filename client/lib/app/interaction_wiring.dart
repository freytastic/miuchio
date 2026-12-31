import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/data/storage/identity_pin_store.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/data/storage/media_sealed_cache.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/domain/interactions/interaction_activity.dart';
import 'package:miuchio/domain/interactions/interaction_ledger.dart';
import 'package:miuchio/domain/interactions/interaction_reader.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/interaction_signers.dart';
import 'package:miuchio/domain/interactions/interaction_sync.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_trust.dart' show hexAlbumId;
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/secure_store/key_handle_adapter.dart';
import 'package:miuchio/ui/providers/app_state.dart';

Interactions wireInteractions({
  required InteractionApi api,
  required InteractionStore store,
  required AppState appState,
  required SafetyStore safety,
  required AlbumAuthority authority,
  required IdentityService identity,
  required IdentityPinStore pins,
  required AlbumKeyStore keys,
  required MediaApi mediaApi,
  required MediaSealedCache catalog,
  required ActivityStore activity,
  required ActivitySync activitySync,
  required Future<void> Function() refreshUnread,
  required Uint8List? Function(Uint8List albumId) selfToken,
  required Future<void> Function(Uint8List albumId) settleRotation,
  required Future<void> Function(Uint8List albumId) catchUpKeys,
}) {
  AlbumModel? listed(String albumId) =>
      appState.albums.where((a) => a.id == albumId).firstOrNull;

  // An album nobody opened yet stays closed to this too
  InteractionScope? scopeOf(String albumId) {
    final album = listed(albumId);
    final account = appState.userId;
    final self = appState.selfMemberToken(albumId);
    if (album?.interactionGeneration == null ||
        account == null ||
        self == null ||
        !safety.accepted(albumId)) {
      return null;
    }
    return InteractionScope(
      account: account,
      albumId: albumId,
      membership: album!.joins,
      self: self,
    );
  }

  Future<List<MediaRecord>?> photosOf(String albumId) async {
    try {
      return await mediaApi.listing(
          appState.userId, albumId, appState.mediaStamp(albumId));
    } catch (_) {
      return null;
    }
  }

  final signers = InteractionSigners(
    authority: authority,
    ownIk: identity.currentIkPub,
    selfToken: selfToken,
    bound: (albumId, token) =>
        pins.signerIk(hexAlbumId(albumId), base64.encode(token)),
  );
  final reader = InteractionReader(store, keys, admits: signers.admits);
  final sync = InteractionSync(
    api: api,
    store: store,
    scopeOf: scopeOf,
    resolveSigner: signers.resolve,
  );
  final sender = InteractionSender(
    api: api,
    store: store,
    sync: sync,
    keys: keys,
    scopeOf: scopeOf,
    sign: (message) => identity.useIk<Uint8List>((seed) async =>
        Sign.sign(await KeyHandleAdapter.toEd25519(seed), message)),
    refreshKeys: (albumId) async {
      final id = uuidToBytes(albumId)!;
      try {
        await settleRotation(id);
        await catchUpKeys(id);
      } catch (_) {
        // The caller looks at which key is installed
      }
    },
    ownerTerm: (albumId, {refresh = false}) async {
      if (!appState.isAdminOf(albumId)) return null;
      final id = uuidToBytes(albumId)!;
      if (refresh) await authority.sync(id);
      return authority.chain(id)?.latestTerm;
    },
    ownHearts: reader.ownHearts,
  );
  return Interactions(
    store: store,
    sync: sync,
    sender: sender,
    reader: reader,
    rows: activity,
    rowsSync: activitySync,
    refreshUnread: refreshUnread,
    keys: keys,
    scopeOf: scopeOf,
    createdAt: (albumId) => listed(albumId)?.createdAt,
    activity: InteractionActivity(
      reader: reader,
      media: photosOf,
      createdAt: (albumId) => listed(albumId)?.createdAt,
    ),
    // A photo this phone uploaded has no upload id until a listing names it
    complete: (record) async {
      bool fits(MediaRecord r) => r.uploadId != null && r.sameContent(record);
      final held = await catalog.readRecord(record.id);
      if (held != null && fits(held)) return held;
      return (await photosOf(record.albumId))?.where(fits).firstOrNull;
    },
  );
}
