import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:miuchio/domain/alerts/alerts.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/miuchio_mark.dart';

import 'settings_copy.dart';

// The real alerts as a small stack. Turning a type on slides its alert on
// top, turning it off slides it away
class AlertExample extends StatelessWidget {
  final List<AlertType> types;
  final bool on;

  const AlertExample({super.key, required this.types, required this.on});

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    Duration ms(int n) => still ? Duration.zero : Duration(milliseconds: n);
    // How many alerts lie over this one, below zero once it is away
    int depth(AlertType t) => types.length - 1 - types.indexOf(t);
    final cards = [
      for (final t in AlertType.values)
        (type: t, depth: types.contains(t) ? depth(t) : -1),
    ]..sort((a, b) => b.depth - a.depth);

    return ExcludeSemantics(
      child: MediaQuery.withNoTextScaling(
        child: AnimatedOpacity(
          duration: ms(300),
          curve: Warm.easeOut,
          opacity: on ? 1 : 0.55,
          child: Container(
            height: 96,
            margin: const EdgeInsets.only(top: 30, bottom: 34),
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final (:type, :depth) in cards)
                    Positioned(
                      key: ValueKey(type),
                      top: 0,
                      left: 0,
                      right: 0,
                      child: AnimatedOpacity(
                        duration: ms(240),
                        curve: Curves.ease,
                        opacity: depth >= 0 && depth < 3 ? 1 : 0,
                        child: AnimatedContainer(
                          duration: ms(460),
                          curve: const Cubic(0.23, 0.82, 0.24, 1),
                          transformAlignment: Alignment.bottomCenter,
                          transform: _place(depth, box.maxWidth),
                          child: _Alert(SettingsCopy.alert(type).example),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Matrix4 _place(int depth, double width) {
    if (depth < 0) return Matrix4.translationValues(width * 0.38, 0, 0);
    final at = math.min(depth, 2);
    final scale = 1 - at * 0.055;
    return Matrix4.translationValues(0, at * 11, 0)
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1));
  }
}

// Android draws the real one, so this keeps to its font and sizes
class _Alert extends StatelessWidget {
  final String text;

  const _Alert(this.text);

  static const _ink = Color(0xFF1B1A1C);
  static const _line = TextStyle(
    fontFamily: 'Roboto',
    fontSize: 14,
    height: 1.32,
    letterSpacing: -0.07,
    color: _ink,
  );

  static BoxShadow _shadow(double opacity, double y, double blur) => BoxShadow(
        color: Color.fromRGBO(41, 23, 8, opacity),
        offset: Offset(0, y),
        blurRadius: blur,
      );

  @override
  Widget build(BuildContext context) => Container(
        height: 70,
        padding: const EdgeInsets.only(left: 15, right: 16),
        decoration: BoxDecoration(
          color: Warm.stoneTop,
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            const BoxShadow(color: Color(0x0D291708), spreadRadius: 0.5),
            _shadow(0.07, 1, 2),
            _shadow(0.06, 5, 12),
            _shadow(0.06, 14, 26),
          ],
        ),
        child: Row(children: [
          const _AppIcon(),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(TextSpan(
                  text: 'Miuchio',
                  style: _line.copyWith(fontWeight: FontWeight.w600),
                  children: const [
                    WidgetSpan(child: SizedBox(width: 7)),
                    TextSpan(
                      text: 'now',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: Color(0x941B1A1C),
                      ),
                    ),
                  ],
                )),
                const SizedBox(height: 1),
                Text(text,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _line),
              ],
            ),
          ),
        ]),
      );
}

// brand/icon.svg at 38, where the mark fills 67 of 100 from 18
class _AppIcon extends StatelessWidget {
  const _AppIcon();

  static const _size = 38.0;

  @override
  Widget build(BuildContext context) => Container(
        width: _size,
        height: _size,
        padding: const EdgeInsets.only(left: _size * 0.18, top: _size * 0.18),
        alignment: Alignment.topLeft,
        decoration: BoxDecoration(
          color: Warm.paper,
          borderRadius: BorderRadius.circular(_size * 0.28),
          boxShadow: const [
            BoxShadow(color: Color(0x1A201810), spreadRadius: 0.5),
          ],
        ),
        child: const MiuchioMark(size: _size * 0.67, ground: Warm.paper),
      );
}
