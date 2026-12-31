import 'dart:convert';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/e2ee/interaction_format.dart';

import 'interaction_ledger.dart';

// One creation whose answer is not known yet. The exact request is kept so a
// retry can never become a second heart or comment
class PendingInteraction {
  final String id;
  final InteractionScope scope;
  final InteractionTarget target;
  final InteractionBody body;
  final int epoch;
  // The last change this phone held when the person acted, never moved later
  final int base;
  final DateTime firstTried;
  final String payload;
  // A heart taken back before its answer came
  final bool withdrawn;

  const PendingInteraction({
    required this.id,
    required this.scope,
    required this.target,
    required this.body,
    required this.epoch,
    required this.base,
    required this.firstTried,
    required this.payload,
    this.withdrawn = false,
  });

  String get mediaId => uuidFromBytes(target.mediaId);
  String get uploadId => uuidFromBytes(target.uploadId);

  PendingInteraction resealed({required int epoch, required String payload}) =>
      _with(epoch: epoch, payload: payload);

  PendingInteraction withdraw(bool on) => _with(withdrawn: on);

  PendingInteraction _with({int? epoch, String? payload, bool? withdrawn}) =>
      PendingInteraction(
        id: id,
        scope: scope,
        target: target,
        body: body,
        epoch: epoch ?? this.epoch,
        base: base,
        firstTried: firstTried,
        payload: payload ?? this.payload,
        withdrawn: withdrawn ?? this.withdrawn,
      );

  Map<String, dynamic> get request => {
        'interaction_id': id,
        'media_id': mediaId,
        'upload_id': uploadId,
        'blob_sha256': base64.encode(target.blobSha256),
        if (target.thumbSha256 != null)
          'thumb_sha256': base64.encode(target.thumbSha256!),
        'generation': scope.membership,
        'epoch': epoch,
        'format': kInteractionFormat,
        'base': base,
        'payload': payload,
      };

  Map<String, dynamic> toJson() => {
        'account': scope.account,
        'album': scope.albumId,
        'self': scope.self,
        'kind': body.kind.index,
        'text': body.text,
        'sent_at': body.sentAt,
        'tried': firstTried.millisecondsSinceEpoch,
        'withdrawn': withdrawn,
        'request': request,
      };

  factory PendingInteraction.fromJson(Map<String, dynamic> j) {
    final r = j['request'] as Map<String, dynamic>;
    final thumb = r['thumb_sha256'] as String?;
    final sentAt = j['sent_at'] as int;
    return PendingInteraction(
      id: r['interaction_id'] as String,
      scope: InteractionScope(
        account: j['account'] as String,
        albumId: j['album'] as String,
        membership: r['generation'] as int,
        self: j['self'] as String,
      ),
      target: InteractionTarget.named(
        albumId: j['album'] as String,
        mediaId: r['media_id'] as String,
        uploadId: r['upload_id'] as String,
        blobSha256: base64.decode(r['blob_sha256'] as String),
        thumbSha256: thumb == null ? null : base64.decode(thumb),
      )!,
      body: InteractionKind.values[j['kind'] as int] == InteractionKind.heart
          ? InteractionBody.heart(sentAt: sentAt)
          : InteractionBody.comment(j['text'] as String, sentAt: sentAt),
      epoch: r['epoch'] as int,
      base: r['base'] as int,
      firstTried:
          DateTime.fromMillisecondsSinceEpoch(j['tried'] as int, isUtc: true),
      payload: r['payload'] as String,
      withdrawn: j['withdrawn'] == true,
    );
  }
}
