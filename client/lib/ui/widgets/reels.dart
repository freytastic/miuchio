import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

// Every glyph is laid out once and shared by all the reels that spin it
class ReelGlyphs {
  final TextStyle style;
  final Map<String, TextPainter> _laid = {};

  ReelGlyphs(this.style);

  TextPainter of(String ch) => _laid.putIfAbsent(
      ch,
      () => TextPainter(
            text: TextSpan(text: ch, style: style),
            textDirection: TextDirection.ltr,
          )..layout());

  void dispose() {
    for (final p in _laid.values) {
      p.dispose();
    }
    _laid.clear();
  }
}

// Seconds for a roll: a shared spin, then one reel locking after another
class ReelTiming {
  final double base;
  final double step;
  final double settle;

  const ReelTiming(
      {required this.base, required this.step, this.settle = 0.35});

  double total(int count) => base + count * step + settle;

  // Fraction of the whole roll at which reel [index] lands
  double stop(int index, int count) =>
      ((base + index * step + settle) / total(count)).clamp(0.05, 1.0);
}

// A row of reels painted in one pass, so a long code costs a few glyph draws
// per frame instead of a column of widgets per character
class Reels extends StatelessWidget {
  final String text;
  final Animation<double> spin;
  final ReelGlyphs glyphs;
  final Size cell;
  final String alphabet;
  // Position of the first character within the whole roll
  final int offset;
  final int count;
  final ReelTiming timing;
  // Shown before the spin starts, the landing glyph when null
  final String? start;

  const Reels({
    super.key,
    required this.text,
    required this.spin,
    required this.glyphs,
    required this.cell,
    required this.alphabet,
    required this.offset,
    required this.count,
    required this.timing,
    this.start,
  });

  static const double _rate = 35.2;

  @override
  Widget build(BuildContext context) {
    final strips = <List<String>>[];
    final stops = <double>[];
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      final index = offset + i;
      final stop = timing.stop(index, count);
      final rnd = math.Random(index * 7919 + ch.codeUnitAt(0));
      final spins = math.max(6, (stop * _rate).round());
      strips.add([
        start ?? ch,
        for (var s = 0; s < spins; s++) alphabet[rnd.nextInt(alphabet.length)],
        ch,
      ]);
      stops.add(stop);
    }
    return CustomPaint(
      size: Size(cell.width * text.length, cell.height),
      painter: _ReelPainter(
        spin: spin,
        strips: strips,
        stops: stops,
        glyphs: glyphs,
        cell: cell,
      ),
    );
  }
}

class _ReelPainter extends CustomPainter {
  final Animation<double> spin;
  final List<List<String>> strips;
  final List<double> stops;
  final ReelGlyphs glyphs;
  final Size cell;

  _ReelPainter({
    required this.spin,
    required this.strips,
    required this.stops,
    required this.glyphs,
    required this.cell,
  }) : super(repaint: spin);

  @override
  void paint(Canvas canvas, Size size) {
    final v = spin.value;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = 0; i < strips.length; i++) {
      final strip = strips[i];
      final x = i * cell.width;
      final t = (v / stops[i]).clamp(0.0, 1.0);
      if (t >= 1) {
        _glyph(canvas, strip.last, x, 0);
        continue;
      }
      final pos = (strip.length - 1) * Curves.easeOutCubic.transform(t);
      final k = pos.floor();
      final dy = (pos - k) * cell.height;
      _glyph(canvas, strip[k], x, -dy);
      if (k + 1 < strip.length) {
        _glyph(canvas, strip[k + 1], x, cell.height - dy);
      }
    }
    canvas.restore();
  }

  void _glyph(Canvas canvas, String ch, double x, double y) {
    final p = glyphs.of(ch);
    p.paint(
        canvas,
        Offset(
            x + (cell.width - p.width) / 2, y + (cell.height - p.height) / 2));
  }

  @override
  bool shouldRepaint(_ReelPainter old) =>
      old.spin != spin ||
      old.glyphs != glyphs ||
      old.cell != cell ||
      !listEquals(old.stops, stops) ||
      !_sameStrips(old.strips, strips);

  static bool _sameStrips(List<List<String>> a, List<List<String>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!listEquals(a[i], b[i])) return false;
    }
    return true;
  }
}
