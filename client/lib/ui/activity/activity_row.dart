import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/album/member_avatars.dart';
import 'package:miuchio/ui/album/talk_copy.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/member_face.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';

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

class ActivityLine extends StatelessWidget {
  final Widget face;
  final List<Said> said;
  final String? when;
  final Widget? quote;
  final String? small;
  final Widget? tail;
  final VoidCallback? onTap;

  const ActivityLine({
    super.key,
    required this.face,
    required this.said,
    this.when,
    this.quote,
    this.small,
    this.tail,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => ActivityPress(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 70),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(children: [
              ExcludeSemantics(child: face),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text.rich(TextSpan(children: [
                      for (final s in said)
                        TextSpan(
                            text: s.text,
                            style: s.strong ? Warm.acLead : Warm.acLine),
                      if (when case final time?) ...[
                        TextSpan(
                            text: ' ',
                            style: Warm.acLine.copyWith(letterSpacing: 1.8)),
                        // Never broken over two lines
                        TextSpan(
                            text: time.replaceAll(' ', '\u00A0'),
                            style: Warm.acTime),
                      ],
                    ])),
                    if (quote != null) quote!,
                    if (small case final small?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(small, style: Warm.acMuted),
                      ),
                  ],
                ),
              ),
              if (tail != null) ...[const SizedBox(width: 13), tail!],
            ]),
          ),
        ),
      );
}

const double lineFace = 40;

class ActivityPair extends StatelessWidget {
  final ActivityFace front;
  final ActivityFace behind;

  const ActivityPair({super.key, required this.front, required this.behind});

  static const double size = 28;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: lineFace,
        child: Stack(children: [
          Positioned(left: 0, top: 0, child: behind),
          Positioned(left: 12, top: 12, child: front),
        ]),
      );
}

const _paper = Color(0xFFFAF8F3);
const _ring = BoxShadow(color: _paper, spreadRadius: 2);

// One photo for the row. More than one shows as an edge behind it
class ActivityTile extends StatelessWidget {
  final Widget photo;
  final Widget? under;
  final bool heart;

  const ActivityTile(
      {super.key, required this.photo, this.under, this.heart = false});

  static final _corners = BorderRadius.circular(10);

  static Widget _print(Widget photo, {bool ring = false}) => DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFEBE5DB),
          borderRadius: _corners,
          boxShadow: ring ? const [_ring] : null,
        ),
        child: ClipRRect(borderRadius: _corners, child: photo),
      );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: 48,
          child: Stack(clipBehavior: Clip.none, children: [
            if (under case final under?)
              Positioned(
                left: -1,
                top: -1,
                right: 7,
                bottom: 7,
                child: Transform.rotate(
                    angle: -9 * math.pi / 180, child: _print(under)),
              ),
            Positioned.fill(
              left: under == null ? 0 : 4,
              top: under == null ? 0 : 4,
              child: _print(photo, ring: under != null),
            ),
            if (heart)
              const Positioned(
                left: -7,
                bottom: -5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFF6E4DA),
                    shape: BoxShape.circle,
                    boxShadow: [_ring],
                  ),
                  child: SizedBox.square(
                    dimension: 21,
                    child: Center(
                      child: HeartGlyph(
                          filled: true, size: 12, color: Color(0xFFA85B49)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

// One event: the face with what happened on it, the line, and where
class ActivityItem extends StatelessWidget {
  final LineCopy line;
  final Widget face;
  final VoidCallback? onTap;
  // A trailing pill in place of the chevron
  final String? pill;
  final String? note;

  const ActivityItem({
    super.key,
    required this.line,
    required this.face,
    this.onTap,
    this.pill,
    this.note,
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

// A comment opened for as long as its row is on screen, never stored with it
// and gone while the app is away
class ActivityQuote extends StatefulWidget {
  final Future<String?> Function() load;

  const ActivityQuote({super.key, required this.load});

  @override
  State<ActivityQuote> createState() => _ActivityQuoteState();
}

class _ActivityQuoteState extends State<ActivityQuote> {
  String? _text;
  bool _none = false;
  int _loads = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _hide, onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _hide() {
    _loads++;
    setState(() => _text = null);
  }

  void _load() {
    final load = ++_loads;
    widget.load().then((text) {
      if (!mounted || load != _loads) return;
      setState(() {
        _text = text;
        _none = text == null;
      });
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (_none) return const SizedBox.shrink();
    final text = _text;
    final shown = text == null ? null : plainText(text);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      // Its line is held while it opens, so the rows below stay where they are
      child: Text(
        shown ?? '',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textDirection: shown == null ? null : directionOf(shown),
        style: Warm.acTalkQuote,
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

// Unresolved sealed names appear only as their stable album colour
class ActivityFace extends StatelessWidget {
  final String? albumId;
  final String? name;
  final String? token;
  // Stands in for a face on events about you
  final IconData? glyph;
  final IconData? mark;
  final bool markWarn;
  final double size;
  final TextStyle? style;
  final bool ring;

  const ActivityFace({
    super.key,
    this.albumId,
    this.name,
    this.token,
    this.glyph,
    this.mark,
    this.markWarn = false,
    this.size = 37,
    this.style,
    this.ring = false,
  });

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
            shadow: ring ? const [_ring] : null,
            child: glyph != null
                ? Icon(glyph, size: 16, color: Warm.inkSoft)
                : Text(initial, style: style ?? Warm.acFace),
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
