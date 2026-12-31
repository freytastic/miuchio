import 'dart:convert';

import 'package:miuchio/e2ee/media_record.dart';

// epoch_tag is part of the key so a row reencrypted under a new epoch never
// reads back old plaintext

enum CacheAsset { file, thumb }

class MediaCacheKey {
  final String albumId;
  final String mediaId;
  final int epochTag;
  final CacheAsset asset;
  // Hash of the encrypted asset, so a reused media id never reads back the
  // upload before it. Empty for files sealed before it was bound
  final String digest;
  // Not part of the identity, previews do not know it
  final String? uploadId;

  const MediaCacheKey({
    required this.albumId,
    required this.mediaId,
    required this.epochTag,
    required this.asset,
    this.digest = '',
    this.uploadId,
  });

  factory MediaCacheKey.of(MediaRecord r, CacheAsset asset) {
    final sha = asset == CacheAsset.thumb ? r.thumbSha256 : r.blobSha256;
    return MediaCacheKey(
      albumId: r.albumId,
      mediaId: r.id,
      epochTag: r.epochTag,
      asset: asset,
      digest: sha == null ? '' : base64.encode(sha),
      uploadId: r.uploadId,
    );
  }

  // No epoch_tag, disk blobs are one per media_id and the epoch lives on the row
  String get diskFilename =>
      asset == CacheAsset.thumb ? '$mediaId.thumb.kec' : '$mediaId.kec';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaCacheKey &&
          albumId == other.albumId &&
          mediaId == other.mediaId &&
          epochTag == other.epochTag &&
          asset == other.asset &&
          digest == other.digest;

  @override
  int get hashCode => Object.hash(albumId, mediaId, epochTag, asset, digest);
}
