import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/album/member_avatars.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/member_face.dart';

import 'activity_copy.dart';

typedef ActivityThumb = Widget Function(MediaRecord record);

// Shrinks the whole page a touch while held
class ActivityPress extends StatefulWidget {
  final VoidCallback? onTap;
  final String? label;
  final Widget child;

  const ActivityPress(
      {super.key, required this.onTap, required this.child, this.label});

  @override
  State<ActivityPress> createState() => _ActivityPressState();
}

class _ActivityPressState extends State<ActivityPress> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: on,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => _set(true) : null,
        onTapUp: on ? (_) => _set(false) : null,
        onTapCancel: on ? () => _set(false) : null,
        onTap: widget.onTap,
        child: Transform.scale(scale: _down ? 0.985 : 1, child: widget.child),
      ),
    );
  }
}

// One event: the face with what happened on it, the line, and where
class ActivityItem extends StatelessWidget {
  final LineCopy line;
  final Widget face;
  final VoidCallback? onTap;
  // A trailing pill in place of the chevron
  final String? pill;
  final String? note;
  final Widget? shots;

  const ActivityItem({
    super.key,
    required this.line,
    required this.face,
    this.onTap,
    this.pill,
    this.note,
    this.shots,
  });

  @override
  Widget build(BuildContext context) {
    return ActivityPress(
      onTap: onTap,
      label: '${line.lead}${line.rest}, ${line.where}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            face,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(TextSpan(children: [
                    TextSpan(text: line.lead, style: Warm.acLead),
                    TextSpan(text: line.rest, style: Warm.acLine),
                  ])),
                  const SizedBox(height: 2),
                  Text(line.where, style: Warm.acMuted),
                  if (line.aside != null) ...[
                    const SizedBox(height: 6),
                    Text(line.aside!,
                        style: line.warn
                            ? Warm.acMuted.copyWith(color: Warm.warn)
                            : Warm.acMuted),
                  ],
                  if (note != null) ...[
                    const SizedBox(height: 6),
                    Text(note!, style: Warm.acMuted),
                  ],
                  if (shots != null) ...[
                    const SizedBox(height: 9),
                    shots!,
                  ],
                ],
              ),
            ),
            if (pill != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 3),
                child: ActivityPill(pill!),
              )
            else if (onTap != null)
              const Padding(
                padding: EdgeInsets.only(left: 12, top: 10),
                child: Icon(Icons.chevron_right_rounded,
                    size: 17, color: Color(0xFFA59D93)),
              ),
          ],
        ),
      ),
    );
  }
}

class ActivityPill extends StatelessWidget {
  final String text;
  // The album row's larger pill
  final bool large;

  const ActivityPill(this.text, {super.key, this.large = false});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 365;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: large ? const Color(0xFFEEE8DE) : const Color(0xFFEAE3DA),
        borderRadius: BorderRadius.circular(large ? 24 : 20),
      ),
      child: Padding(
        padding: large
            ? EdgeInsets.symmetric(
                vertical: narrow ? 8 : 9, horizontal: narrow ? 11 : 14)
            : const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        child: Text(text,
            style: large
                ? Warm.acReview.copyWith(fontSize: narrow ? 12 : 13)
                : Warm.acPill),
      ),
    );
  }
}

// Up to three photos, the fourth blurred under how many more
class ActivityShots extends StatelessWidget {
  final List<MediaRecord> previews;
  final int total;
  final ActivityThumb? thumb;

  const ActivityShots(
      {super.key, required this.previews, required this.total, this.thumb});

  @override
  Widget build(BuildContext context) {
    final shots = previews.take(total.clamp(0, 4)).toList();
    if (shots.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width <= 360;
    final tile = narrow ? 28.0 : (width * 0.0925).clamp(28.0, 40.0);
    final radius = BorderRadius.circular(narrow ? 6 : 7);
    final shown = shots.take(3).toList();
    final more = total - shown.length;
    final t = thumb;

    Widget box(Widget child, Color ground) => ClipRRect(
          borderRadius: radius,
          child: SizedBox.square(
            dimension: tile,
            child: ColoredBox(color: ground, child: child),
          ),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) SizedBox(width: narrow ? 3 : 4),
          box(t == null ? const SizedBox.expand() : t(shown[i]),
              const Color(0xFFEBE5DB)),
        ],
        if (more > 0) ...[
          SizedBox(width: narrow ? 3 : 4),
          box(
            Stack(fit: StackFit.expand, children: [
              if (shots.length > 3 && t != null)
                OverflowBox(
                  maxWidth: tile * 1.24,
                  maxHeight: tile * 1.24,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                    child: SizedBox.square(
                        dimension: tile * 1.24, child: t(shots[3])),
                  ),
                ),
              ColoredBox(
                color: const Color(0x751E1610),
                child: Center(
                  child: Text('+$more',
                      style: Warm.acMore.copyWith(
                          fontSize: (width * 0.0315).clamp(11.0, 13.0))),
                ),
              ),
            ]),
            const Color(0xFF776B61),
          ),
        ],
      ],
    );
  }
}

// Unresolved sealed names appear only as their stable album colour
class ActivityFace extends StatelessWidget {
  final String? albumId;
  final String? name;
  final String? token;
  // Stands in for a face on events about you
  final IconData? glyph;
  final IconData? mark;
  final bool markWarn;

  const ActivityFace({
    super.key,
    this.albumId,
    this.name,
    this.token,
    this.glyph,
    this.mark,
    this.markWarn = false,
  });

  static const double size = 37;

  @override
  Widget build(BuildContext context) {
    final initial = (name == null || name!.isEmpty)
        ? ''
        : name!.characters.first.toUpperCase();
    final t = token;
    final photo = memberPhoto(context, t == null ? null : albumId, t ?? '');
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          FaceCircle(
            size: size,
            color: t == null
                ? const Color(0x0F1C1917)
                : MemberAvatars.hueFor(t).withValues(alpha: 0.95),
            photo: photo,
            child: glyph != null
                ? Icon(glyph, size: 16, color: Warm.inkSoft)
                : Text(initial, style: Warm.acFace),
          ),
          if (mark != null)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: 19,
                height: 19,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: markWarn ? Warm.warn : const Color(0xFFE7E1D7),
                  border: Border.all(color: Warm.ground, width: 2),
                ),
                child: Icon(mark,
                    size: 11,
                    color: markWarn ? const Color(0xFFFDFAF4) : Warm.inkSoft),
              ),
            ),
        ],
      ),
    );
  }
}
