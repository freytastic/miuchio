import 'package:flutter/material.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/print_card.dart';

// Album keys are gone on this phone, so these stand in for the albums: shelf
// prints that stay undeveloped until a restore brings the keys back
const _photos = [
  'lib/assets/onboarding/picnic_2.jpg',
  'lib/assets/onboarding/picnic_3.jpg',
  'lib/assets/onboarding/picnic_1.jpg',
];

// Back left, back right, then the front one
const _fan = [(-0.14, -78.0, 14.0), (0.105, 78.0, 18.0), (-0.026, 0.0, 0.0)];

class RestorePrints extends StatefulWidget {
  // Zero is undeveloped. Each print develops in its own slice, front last
  final Animation<double> develop;
  final Widget? badge;
  // Starts fanned and sinks away, for an account being deleted
  final bool leaving;

  const RestorePrints({
    super.key,
    required this.develop,
    this.badge,
    this.leaving = false,
  });

  @override
  State<RestorePrints> createState() => _RestorePrintsState();
}

class _RestorePrintsState extends State<RestorePrints> {
  static const double _width = 146;

  late final List<CurvedAnimation> _develops = [
    for (var i = 0; i < _photos.length; i++)
      CurvedAnimation(
        parent: widget.develop,
        curve: Interval(i * 0.2, 0.6 + i * 0.2, curve: Warm.easeSoft),
      ),
  ];
  // Built once, so the entry only moves them
  List<Widget>? _prints;
  int? _cache;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cache = (_width * MediaQuery.devicePixelRatioOf(context)).round();
    if (cache == _cache) return;
    _cache = cache;
    _prints = [
      for (var i = 0; i < _photos.length; i++)
        SizedBox(
          width: _width,
          child: PrintCard(
            frame: true,
            shadow: Warm.printShadowSmall,
            develop: _develops[i],
            well: Image.asset(_photos[i],
                fit: BoxFit.cover, cacheWidth: cache, gaplessPlayback: true),
          ),
        ),
    ];
  }

  @override
  void dispose() {
    for (final a in _develops) {
      a.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prints = _prints!;
    final leaving = widget.leaving;
    return SizedBox(
      height: 250,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: leaving ? _sink : Warm.springSoft,
        curve: leaving ? Curves.linear : Warm.easeSoft,
        builder: (context, t, badge) => Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < prints.length; i++)
              Positioned(
                top: 20,
                child:
                    leaving ? _sunk(i, t, prints[i]) : _risen(i, t, prints[i]),
              ),
            if (badge != null) Positioned(top: 84, child: badge),
          ],
        ),
        child: widget.badge,
      ),
    );
  }

  static const Duration _sink = Duration(milliseconds: 1400);

  static Widget _risen(int i, double t, Widget print) => Opacity(
        opacity: (t * 1.6 - i * 0.2).clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(_fan[i].$2 * t, _fan[i].$3 + 30 * (1 - t)),
          child: Transform.rotate(angle: _fan[i].$1 * t, child: print),
        ),
      );

  // Front first, each gathering in toward the middle as it fades
  static Widget _sunk(int i, double t, Widget print) {
    final s = Curves.easeInOut
        .transform(((t - 0.1 - (2 - i) * 0.09) / 0.72).clamp(0.0, 1.0));
    return Opacity(
      opacity: 1 - s,
      child: Transform.translate(
        offset: Offset(_fan[i].$2 * (1 - 0.65 * s), _fan[i].$3 + 70 * s),
        child: Transform.rotate(
          angle: _fan[i].$1 * (1 - 0.6 * s),
          child: Transform.scale(scale: 1 - 0.08 * s, child: print),
        ),
      ),
    );
  }
}

class PrintBadge extends StatelessWidget {
  final IconData icon;

  const PrintBadge({super.key, this.icon = Icons.lock_outline_rounded});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: Warm.cta,
        borderRadius: BorderRadius.circular(17),
        boxShadow: Warm.ctaShadow,
      ),
      child: Icon(icon, size: 22, color: Warm.ctaInk),
    );
  }
}
