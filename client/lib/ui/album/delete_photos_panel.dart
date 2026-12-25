import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:miuchio/ui/widgets/panel.dart';

import 'album_copy.dart';
import 'photo_sheets.dart';

// Only photos you can delete reach here; kept counts the others left in a
// selection, others the ones the owner deletes for someone else
Future<bool> askDeletePhotos(
  BuildContext context, {
  required String album,
  required List<MediaRecord> photos,
  int kept = 0,
  int others = 0,
  String key = 'photo-delete',
}) async {
  if (photos.isEmpty) return false;
  MediaCacheManager? cache;
  try {
    cache = context.read<MediaCacheManager>();
  } catch (_) {}
  return await showPanel<bool>(
        context,
        (_) => _DeletePhotos(
          album: album,
          photos: photos,
          kept: kept,
          others: others,
          cache: cache,
          keyPrefix: key,
        ),
      ) ??
      false;
}

class _DeletePhotos extends StatelessWidget {
  final String album;
  final List<MediaRecord> photos;
  final int kept;
  final int others;
  final MediaCacheManager? cache;
  final String keyPrefix;

  const _DeletePhotos({
    required this.album,
    required this.photos,
    required this.kept,
    required this.others,
    required this.cache,
    required this.keyPrefix,
  });

  @override
  Widget build(BuildContext context) {
    final n = photos.length;
    return PanelBody(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          child: _Prints(photos: photos.take(3).toList(), cache: cache),
        ),
        Text(AlbumCopy.deletePhotosTitle(n),
            textAlign: TextAlign.center, style: Warm.axTitle),
        Padding(
          padding: const EdgeInsets.only(top: 7),
          child: Text(AlbumCopy.deletePhotosBody(n, album),
              textAlign: TextAlign.center,
              textWidthBasis: TextWidthBasis.longestLine,
              style: Warm.axBody),
        ),
        if (kept > 0)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(AlbumCopy.deletePhotosKept(kept),
                textAlign: TextAlign.center, style: Warm.axBody),
          ),
        if (others > 0)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(AlbumCopy.deletePhotosOthers,
                textAlign: TextAlign.center, style: Warm.axBody),
          ),
        PanelActions(
          quiet: AlbumCopy.deleteCancel,
          quietKey: Key('$keyPrefix-keep'),
          onQuiet: () => Navigator.of(context).pop(false),
          main: AlbumCopy.deleteForEveryone,
          mainKey: Key('$keyPrefix-confirm'),
          onMain: () => Navigator.of(context).pop(true),
        ),
      ]),
    );
  }
}

// Up to three of the photos as prints, the first one on top
class _Prints extends StatelessWidget {
  final List<MediaRecord> photos;
  final MediaCacheManager? cache;

  const _Prints({required this.photos, required this.cache});

  static const double _w = 112;
  static const double _h = _w * 372 / 300;
  // Offset, turn in degrees and scale for each print, top one first
  static const _poses = [
    (dx: 0.0, dy: 0.0, turn: -4.0, scale: 1.0),
    (dx: 34.0, dy: 2.0, turn: 12.0, scale: 0.9),
    (dx: -34.0, dy: 2.0, turn: -15.0, scale: 0.9),
  ];

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: SizedBox(
          width: _w,
          height: _h,
          child: Stack(clipBehavior: Clip.none, children: [
            for (var i = photos.length - 1; i >= 0; i--)
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..translateByDouble(_poses[i].dx, _poses[i].dy, 0, 1)
                  ..rotateZ(_poses[i].turn * math.pi / 180)
                  ..scaleByDouble(_poses[i].scale, _poses[i].scale, 1, 1),
                child: _print(photos[i]),
              ),
          ]),
        ),
      );

  Widget _print(MediaRecord r) {
    const pad = _w / 15;
    final c = cache;
    return Container(
      width: _w,
      height: _h,
      padding: const EdgeInsets.fromLTRB(pad, pad, pad, 0),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF8),
        borderRadius: BorderRadius.circular(5),
        boxShadow: const [
          BoxShadow(
              color: Color(0x1C25170D), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(
              color: Color(0x2425170D), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Column(children: [
        AspectRatio(
          aspectRatio: 260 / 278,
          child: ColoredBox(
            color: const Color(0xFFECE6DC),
            child: c == null
                ? null
                : ClipRect(child: EncryptedThumbnail(record: r, cache: c)),
          ),
        ),
        Expanded(
          child: Center(
            child: Text(formatPhotoDay(r.createdAt),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Warm.axBase.copyWith(
                    fontSize: 10,
                    fontVariations: const [FontVariation('wght', 550)],
                    letterSpacing: -0.1,
                    color: Warm.ink)),
          ),
        ),
      ]),
    );
  }
}
