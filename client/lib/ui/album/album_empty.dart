import 'package:flutter/material.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

import 'album_copy.dart';

// An album with nothing in it yet asks for the first photo, and the owner can
// bring someone in from here too
class FirstPhoto extends StatelessWidget {
  final VoidCallback? onAdd;
  final VoidCallback? onInvite;
  // The most photos one pick can add
  final int batch;

  const FirstPhoto(
      {super.key, required this.onAdd, this.onInvite, required this.batch});

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final invite = onInvite;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, (height * 0.1).clamp(55, 100), 18, 35),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(AlbumCopy.firstPhoto,
              textAlign: TextAlign.center, style: Warm.firstPhotoTitle),
          const SizedBox(height: 5),
          Text(AlbumCopy.anyoneAdds,
              textAlign: TextAlign.center, style: Warm.firstPhotoNote),
          const SizedBox(height: 30),
          Opacity(
            opacity: onAdd == null ? 0.42 : 1,
            child: PressableScale(
              key: const Key('album-first-add'),
              onTap: onAdd,
              scale: 0.965,
              child: Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 30),
                decoration: BoxDecoration(
                  color: Warm.cta,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                        color: Warm.cta.withValues(alpha: 0.18),
                        blurRadius: 2,
                        offset: const Offset(0, 1)),
                    BoxShadow(
                        color: Warm.cta.withValues(alpha: 0.14),
                        blurRadius: 12,
                        offset: const Offset(0, 4)),
                  ],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.add_rounded, size: 20, color: Warm.ctaInk),
                  const SizedBox(width: 6),
                  Text(AlbumCopy.addPhotos, style: Warm.firstPhotoButton),
                ]),
              ),
            ),
          ),
          if (invite != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: PressableScale(
                onTap: invite,
                child: SizedBox(
                  height: 46,
                  child: Center(
                    child: Text(AlbumCopy.inviteSomeone,
                        style: Warm.firstPhotoInvite),
                  ),
                ),
              ),
            ),
          SizedBox(height: invite == null ? 18 : 10),
          Text(AlbumCopy.batchLimit(batch),
              textAlign: TextAlign.center, style: Warm.firstPhotoLimit),
        ],
      ),
    );
  }
}

// A person filter with nothing from them
class FilterEmpty extends StatelessWidget {
  final String? name;
  final VoidCallback onClear;

  const FilterEmpty({super.key, required this.name, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 140),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(AlbumCopy.nothingFrom(name),
              textAlign: TextAlign.center, style: Warm.filterEmpty),
          PressableScale(
            onTap: onClear,
            child: SizedBox(
              height: 44,
              child: Center(
                child: Text(AlbumCopy.clearFilter,
                    style: Warm.firstPhotoInvite.copyWith(color: Warm.ink)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
