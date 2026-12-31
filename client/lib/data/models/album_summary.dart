import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/data/models/avatar_ref.dart';

class PreviewMedia {
  final String mediaId;
  final int epochTag;
  final Uint8List thumbWrapNonce;
  final Uint8List thumbWrapTagCT;
  final int thumbSize;
  final Uint8List thumbSha256;

  const PreviewMedia({
    required this.mediaId,
    required this.epochTag,
    required this.thumbWrapNonce,
    required this.thumbWrapTagCT,
    required this.thumbSize,
    required this.thumbSha256,
  });

  Map<String, dynamic> toJson() => {
        'media_id': mediaId,
        'epoch_tag': epochTag,
        'thumb_wrap_nonce': base64.encode(thumbWrapNonce),
        'thumb_wrap_tag_ct': base64.encode(thumbWrapTagCT),
        'thumb_size': thumbSize,
        'thumb_sha256': base64.encode(thumbSha256),
      };

  static PreviewMedia? tryFromRecordJson(Map<String, dynamic> json) {
    try {
      if (json['thumb_size'] == null) return null;
      Uint8List b(String k) =>
          base64.decode(base64.normalize(json[k] as String));
      return PreviewMedia(
        mediaId: json['id'] as String,
        epochTag: (json['epoch_tag'] as num).toInt(),
        thumbWrapNonce: b('thumb_wrap_nonce'),
        thumbWrapTagCT: b('thumb_wrap_tag_ct'),
        thumbSize: (json['thumb_size'] as num).toInt(),
        thumbSha256: b('thumb_sha256'),
      );
    } catch (_) {
      return null;
    }
  }

  static PreviewMedia? tryFromJson(Map<String, dynamic> json) {
    try {
      Uint8List b(String k) =>
          base64.decode(base64.normalize(json[k] as String));
      return PreviewMedia(
        mediaId: json['media_id'] as String,
        epochTag: json['epoch_tag'] as int,
        thumbWrapNonce: b('thumb_wrap_nonce'),
        thumbWrapTagCT: b('thumb_wrap_tag_ct'),
        thumbSize: json['thumb_size'] as int,
        thumbSha256: b('thumb_sha256'),
      );
    } catch (_) {
      return null;
    }
  }
}

class MemberPreview {
  final String memberToken;
  final String? nameCt;
  final AvatarRef? avatar;
  // When they were added, sealed by the owner. Null from an older app
  final String? timeCt;

  const MemberPreview(
      {required this.memberToken, this.nameCt, this.avatar, this.timeCt});

  Map<String, dynamic> toJson() => {
        'member_token': memberToken,
        if (nameCt != null) 'name_ct': nameCt,
        if (avatar != null) 'avatar': avatar!.toJson(),
        if (timeCt != null) 'time_ct': timeCt,
      };

  static MemberPreview? tryFromJson(Map<String, dynamic> json) {
    final token = json['member_token'];
    if (token is! String || token.isEmpty) return null;
    return MemberPreview(
      memberToken: token,
      nameCt: json['name_ct'] as String?,
      avatar: AvatarRef.tryFromJson(json['avatar']),
      timeCt: json['time_ct'] as String?,
    );
  }
}

// A member asking you, the owner, to remove a photo
class RemovalRequest {
  // New for every ask, so asking again after a Keep is a new request
  final String id;
  final String mediaId;
  // The upload asked about, so a later one reusing mediaId is not mistaken
  final String uploadId;
  final String requesterToken;
  final DateTime at;

  const RemovalRequest({
    required this.id,
    required this.mediaId,
    required this.uploadId,
    required this.requesterToken,
    required this.at,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'media_id': mediaId,
        'upload_id': uploadId,
        'requester_token': requesterToken,
        'created_at': at.toIso8601String(),
      };

  static RemovalRequest? tryFromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final media = json['media_id'];
    final upload = json['upload_id'];
    final requester = json['requester_token'];
    final at = DateTime.tryParse(json['created_at'] as String? ?? '');
    if (id is! String ||
        media is! String ||
        upload is! String ||
        requester is! String ||
        at == null) {
      return null;
    }
    return RemovalRequest(
        id: id,
        mediaId: media,
        uploadId: upload,
        requesterToken: requester,
        at: at);
  }
}

// One of your photos the owner removed
class OwnerRemoval {
  final String uploadId;
  final DateTime at;

  const OwnerRemoval({required this.uploadId, required this.at});

  Map<String, dynamic> toJson() =>
      {'upload_id': uploadId, 'created_at': at.toIso8601String()};

  static OwnerRemoval? tryFromJson(Map<String, dynamic> json) {
    final upload = json['upload_id'];
    final at = DateTime.tryParse(json['created_at'] as String? ?? '');
    if (upload is! String || at == null) return null;
    return OwnerRemoval(uploadId: upload, at: at);
  }
}
