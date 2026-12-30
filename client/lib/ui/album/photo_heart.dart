import 'package:flutter/material.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:provider/provider.dart';

import 'talk_copy.dart';

// A tap on the heart, and what may come back from it later. Whichever screen
// is on top does the talking
mixin HeartTap<T extends StatefulWidget> on State<T> {
  bool _asking = false;

  void say(String text);

  void hearRefusal(PhotoThread thread) {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final why = thread.takeHeartRefusal();
    if (why != null) say(TalkCopy.refused(why));
  }

  Future<void> tapHeart(PhotoThread thread) async {
    if (!thread.canAct || _asking) return;
    // It may be over by now, so the tap itself finds out
    if (thread.offline) {
      _asking = true;
      await thread.refresh();
      _asking = false;
      if (!mounted || !thread.canAct) return;
      if (thread.offline) return say(TalkCopy.offline);
    }
    // Taking one back needs no key, so it works during an update too
    if (!thread.hearted &&
        context.read<AppState?>()?.rotationFor(thread.record.albumId) != null) {
      return say(TalkCopy.updatingKeys);
    }
    thread.toggleHeart();
  }
}

// Beats once as it fills, and only for a tap made here
class HeartButton extends StatefulWidget {
  final bool on;
  final int count;
  final double size;
  final Color color;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  const HeartButton({
    super.key,
    required this.on,
    required this.count,
    required this.size,
    required this.padding,
    required this.onTap,
    this.color = Warm.talkInk,
  });

  @override
  State<HeartButton> createState() => _HeartButtonState();
}

class _HeartButtonState extends State<HeartButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 560), value: 1);
  bool _tapped = false;

  static Animatable<double> _through(List<(double, double)> stops) =>
      TweenSequence([
        for (var i = 1; i < stops.length; i++)
          TweenSequenceItem(
            tween: Tween(begin: stops[i - 1].$2, end: stops[i].$2)
                .chain(CurveTween(curve: Curves.ease)),
            weight: stops[i].$1 - stops[i - 1].$1,
          ),
      ]);

  static final _scale =
      _through([(0, 0.78), (32, 1.24), (59, 0.96), (80, 1.04), (100, 1)]);
  static final _turn =
      _through([(0, -9), (32, 5), (59, -2), (80, 0), (100, 0)]);

  @override
  void didUpdateWidget(HeartButton old) {
    super.didUpdateWidget(old);
    if (widget.on == old.on) return;
    if (widget.on && _tapped && !MediaQuery.disableAnimationsOf(context)) {
      _beat.forward(from: 0);
    }
    _tapped = false;
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  void _tap() {
    _tapped = !widget.on;
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.on;
    final tap = widget.onTap == null ? null : _tap;
    return Semantics(
      button: true,
      enabled: tap != null,
      toggled: on,
      label: on ? TalkCopy.takeBackHeart : TalkCopy.heartPhoto,
      value: TalkCopy.heartCount(widget.count),
      excludeSemantics: true,
      onTap: tap,
      child: PressableScale(
        onTap: tap,
        child: Padding(
          padding: widget.padding,
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _Bloom(_beat),
                child: AnimatedBuilder(
                  animation: _beat,
                  builder: (_, glyph) => Transform.rotate(
                    angle: _turn.evaluate(_beat) * 0.0174533,
                    child: Transform.scale(
                        scale: _scale.evaluate(_beat), child: glyph),
                  ),
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: on ? Warm.heart : widget.color),
                    duration: on ? Duration.zero : Warm.quick,
                    curve: Warm.easeOut,
                    builder: (_, color, __) => HeartGlyph(
                        filled: on,
                        size: widget.size,
                        color: color ?? widget.color),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// The ring that leaves the heart as it fills
class _Bloom extends CustomPainter {
  final Animation<double> beat;

  _Bloom(this.beat) : super(repaint: beat);

  static double _part(double t, double from, double to) =>
      Curves.easeOut.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    // Twenty milliseconds shorter than the beat
    final t = beat.value * 560 / 540;
    if (t <= 0.14 || t >= 1) return;
    final late = t > 0.3;
    final alpha =
        late ? 0.68 * (1 - _part(t, 0.3, 1)) : 0.68 * _part(t, 0.14, 0.3);
    final glow = late ? 1 - _part(t, 0.3, 1) : _part(t, 0, 0.3);
    final scale = 0.62 + 0.98 * _part(t, 0.14, 1);
    final radius = size.width / 2 + 4;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..drawCircle(
          Offset.zero,
          radius,
          Paint()
            ..color = Warm.heart.withValues(alpha: alpha * glow * 0.28)
            ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 3.5))
      ..drawCircle(
          Offset.zero,
          radius - 0.5,
          Paint()
            ..color = Warm.heart.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1)
      ..restore();
  }

  @override
  bool shouldRepaint(_Bloom old) => old.beat != beat;
}
