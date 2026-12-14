import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/shelf/album_print.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:provider/provider.dart';

import 'album_copy.dart';

// One of the album's photos, or a prepared picture from the phone
class CoverChoice {
  final String? mediaId;
  final Uint8List? image;

  const CoverChoice.photo(String this.mediaId) : image = null;
  const CoverChoice.image(Uint8List this.image) : mediaId = null;
}

// Six from the album or all of them, or one from the phone, checked on the
// print first. fromPhone returns the cleaned JPEG, or null when nothing came
Future<CoverChoice?> changeCover(
  BuildContext context, {
  required AlbumModel album,
  required List<MediaRecord> photos,
  required String? current,
  required Future<Uint8List?> Function() fromPhone,
}) =>
    showPanel<CoverChoice>(
      context,
      (_) => _ChangeCover(
        album: album,
        // The server only takes a photo whose thumbnail it holds
        photos: photos.where((r) => r.hasThumb).toList(),
        current: current,
        fromPhone: fromPhone,
      ),
    );

class _ChangeCover extends StatefulWidget {
  final AlbumModel album;
  final List<MediaRecord> photos;
  final String? current;
  final Future<Uint8List?> Function() fromPhone;

  const _ChangeCover({
    required this.album,
    required this.photos,
    required this.current,
    required this.fromPhone,
  });

  @override
  State<_ChangeCover> createState() => _ChangeCoverState();
}

class _ChangeCoverState extends State<_ChangeCover> {
  bool _all = false;
  bool _opening = false;
  bool _failed = false;
  CoverChoice? _preview;

  void _back() => setState(() {
        if (_preview != null) {
          _preview = null;
        } else {
          _all = false;
        }
      });

  Future<void> _phone() async {
    if (_opening) return;
    setState(() {
      _failed = false;
      _opening = true;
    });
    Uint8List? jpeg;
    try {
      jpeg = await widget.fromPhone();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      if (jpeg != null) _preview = CoverChoice.image(jpeg);
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final photos = widget.photos;
    final shown = _all ? photos : photos.take(6).toList();
    final cache = context.read<MediaCacheManager>();
    return PanelBody(
      onBack: preview != null || _all ? _back : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Transform.translate(
            offset: const Offset(0, -4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Text(
                preview != null
                    ? AlbumCopy.previewCover
                    : _all
                        ? AlbumCopy.albumPhotos
                        : AlbumCopy.changeCover,
                textAlign: TextAlign.center,
                style: Warm.axTitle.copyWith(fontSize: 19, letterSpacing: -0.5),
              ),
            ),
          ),
          if (preview != null)
            _Rise(
              key: const ValueKey('preview'),
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.only(top: 28, bottom: 10),
                  child: _PreviewPrint(
                    album: widget.album,
                    cover: preview.image != null
                        ? Image.memory(preview.image!,
                            fit: BoxFit.cover, gaplessPlayback: true)
                        : EncryptedThumbnail(
                            record: photos
                                .firstWhere((r) => r.id == preview.mediaId),
                            cache: cache),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: SizedBox(
                    width: double.infinity,
                    child: PanelButton(AlbumCopy.useAsCover,
                        buttonKey: const Key('cover-use'),
                        onTap: () => Navigator.of(context).pop(preview)),
                  ),
                ),
              ]),
            )
          else ...[
            if (!_all)
              Padding(
                padding: const EdgeInsets.only(top: 9, bottom: 3),
                child: SizedBox(
                  height: 44,
                  child: Row(children: [
                    Expanded(
                      child: Text(AlbumCopy.thisAlbum,
                          style: Warm.axBase.copyWith(fontVariations: const [
                            FontVariation('wght', 570)
                          ])),
                    ),
                    if (photos.length > 6)
                      PanelTap(
                        onTap: () => setState(() => _all = true),
                        child: SizedBox(
                          height: 44,
                          child: Row(children: [
                            Text(AlbumCopy.seeAll(photos.length),
                                style:
                                    Warm.axSmall.copyWith(color: Warm.axMuted)),
                            const SizedBox(width: 2),
                            const Icon(Icons.chevron_right_rounded,
                                size: 16, color: Warm.axMuted),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            if (photos.isEmpty)
              Text(AlbumCopy.noCoverPhotos, style: Warm.axBody),
            _Rise(
              key: ValueKey(_all),
              child: Padding(
                padding: EdgeInsets.only(top: _all ? 22 : 0),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: _all
                          ? (MediaQuery.sizeOf(context).height * 0.48)
                              .clamp(0, 405)
                          : double.infinity),
                  child: GridView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: _all ? null : const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6),
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final r = shown[i];
                      return PanelTap(
                        key: ValueKey('cover-${r.id}'),
                        label: AlbumCopy.photoNumber(i + 1),
                        onTap: _opening
                            ? null
                            : () => setState(() {
                                  _failed = false;
                                  _preview = CoverChoice.photo(r.id);
                                }),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: Stack(fit: StackFit.expand, children: [
                            ColoredBox(
                              color: const Color(0xFFECE6DC),
                              child:
                                  EncryptedThumbnail(record: r, cache: cache),
                            ),
                            if (r.id == widget.current)
                              Positioned(
                                right: 6,
                                bottom: 6,
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: const BoxDecoration(
                                      color: Warm.panel,
                                      shape: BoxShape.circle),
                                  child: const Icon(Icons.check_rounded,
                                      size: 14, color: Warm.ink),
                                ),
                              ),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (_failed)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(AlbumCopy.coverUnusable,
                    style: Warm.axBody.copyWith(color: Warm.axDanger)),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 22),
              child: _PhoneButton(opening: _opening, onTap: _phone),
            ),
          ],
        ],
      ),
    );
  }
}

class _PhoneButton extends StatelessWidget {
  final bool opening;
  final VoidCallback onTap;

  const _PhoneButton({required this.opening, required this.onTap});

  @override
  Widget build(BuildContext context) => PanelTap(
        key: const Key('cover-phone'),
        onTap: opening ? null : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          constraints: const BoxConstraints(minHeight: 51),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: opening ? const Color(0xFFECE6DD) : Warm.cta,
            borderRadius: BorderRadius.circular(32),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.photo_library_outlined,
                  size: 19,
                  color: opening ? const Color(0xFF91877E) : Warm.ctaInk),
              const SizedBox(width: 9),
              Text(opening ? AlbumCopy.openingPhoto : AlbumCopy.fromPhone,
                  style: Warm.axButton.copyWith(
                      color: opening ? const Color(0xFF91877E) : Warm.ctaInk)),
            ],
          ),
        ),
      );
}

// The cover as the shelf will show it, tilted like a print on the table
class _PreviewPrint extends StatelessWidget {
  final AlbumModel album;
  final Widget cover;

  const _PreviewPrint({required this.album, required this.cover});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    Widget? behind(int slot) {
      final bytes = printPhoto(context, album, slot);
      return bytes == null
          ? null
          : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
    }

    return LayoutBuilder(
      builder: (context, box) => Center(
        child: SizedBox(
          width: (box.maxWidth * 0.46).clamp(0, 210),
          child: Transform.rotate(
            angle: -3 * 3.141592653589793 / 180,
            child: IgnorePointer(
              child: AlbumPrint(
                albumId: album.id,
                title: state.albumDisplayName(album.id),
                mediaCount: album.mediaCount,
                unseen: 0,
                lastActivity: album.latestActivityAt,
                members: album.memberPreviews,
                totalMembers: album.activeMemberCount,
                nameOf: (m) => state.memberDisplayName(album.id, m.memberToken),
                size: PrintSize.small,
                develop: kAlwaysCompleteAnimation,
                cover: cover,
                behind: [behind(1), behind(2)].nonNulls.toList(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Rises from a third of its opacity and 6 lower
class _Rise extends StatelessWidget {
  final Widget child;

  const _Rise({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: const Cubic(0, 0, 0.58, 1),
      builder: (_, t, c) => Opacity(
        opacity: 0.3 + 0.7 * t,
        child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: c),
      ),
      child: child,
    );
  }
}
