import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/frozen_backdrop.dart';
import 'package:miuchio/ui/widgets/peek_route.dart';

const _rise = Duration(milliseconds: 280);
const _riseCurve = Cubic(0.2, 0.78, 0.22, 1);

// A floating panel over a blurred dim. Drag it down, tap outside or go back
// to close; back steps inside the panel first when it has somewhere to go
Future<T?> showPanel<T>(BuildContext context, WidgetBuilder builder) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final still = MediaQuery.disableAnimationsOf(context);
  return navigator.push(PeekRoute<T>(
    transitionDuration: still ? Duration.zero : _rise,
    reverseTransitionDuration: still ? Duration.zero : _rise,
    builder: (context, animation, _) => _PanelPage(
      animation: animation,
      child: Builder(builder: builder),
    ),
  ));
}

class _PanelPage extends StatefulWidget {
  final Animation<double> animation;
  final Widget child;

  const _PanelPage({required this.animation, required this.child});

  @override
  State<_PanelPage> createState() => _PanelPageState();
}

class _PanelPageState extends State<_PanelPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drag =
      AnimationController.unbounded(vsync: this, value: 0);
  double _pull = 0;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  // Close, a tap outside and a pull all close the panel, only back steps
  void _close() {
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent) Navigator.of(context).pop();
  }

  // Only downwards, the panel following three quarters of the finger
  void _update(DragUpdateDetails d) {
    _pull += d.delta.dy;
    _drag.value = math.max(0, _pull * 0.75);
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final pulled = _pull;
    _pull = 0;
    if (pulled > 70 || v > 450) return _close();
    _drag.animateTo(0,
        duration: const Duration(milliseconds: 260), curve: _riseCurve);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final narrow = media.size.width <= 369;
    final curve = CurvedAnimation(parent: widget.animation, curve: _riseCurve);
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _close,
          child: FrozenBackdrop(
            sigma: 5,
            saturation: 1,
            color: const Color(0x7D1D150F),
            opacity: widget.animation,
          ),
        ),
        Positioned(
          left: narrow ? 8 : 12,
          right: narrow ? 8 : 12,
          bottom: math.max(14.0, media.viewPadding.bottom - 14) +
              media.viewInsets.bottom,
          child: AnimatedBuilder(
            animation: Listenable.merge([curve, _drag]),
            builder: (context, child) => FractionalTranslation(
              translation: Offset(0, 1.15 * (1 - curve.value)),
              child: Transform.translate(
                  offset: Offset(0, _drag.value), child: child),
            ),
            child: _PanelDrag(
              onUpdate: _update,
              onEnd: _end,
              close: _close,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: media.size.height -
                        48 -
                        media.viewInsets.bottom -
                        media.viewPadding.top),
                child: Material(
                  type: MaterialType.transparency,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Warm.panel,
                      borderRadius: BorderRadius.circular(32),
                      boxShadow: const [
                        BoxShadow(
                            color: Color(0x1A28180D),
                            blurRadius: 12,
                            offset: Offset(0, 4)),
                        BoxShadow(
                            color: Color(0x2228180D),
                            blurRadius: 46,
                            offset: Offset(0, 20)),
                      ],
                    ),
                    child: DefaultTextStyle(
                      style: Warm.axBase,
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PanelDrag extends InheritedWidget {
  final GestureDragUpdateCallback onUpdate;
  final GestureDragEndCallback onEnd;
  final VoidCallback close;

  const _PanelDrag(
      {required this.onUpdate,
      required this.onEnd,
      required this.close,
      required super.child});

  static _PanelDrag? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_PanelDrag>();

  @override
  bool updateShouldNotify(_PanelDrag old) => false;
}

// The panel's inside: padding, the round back and close, and a step that
// arrives with a small lift
class PanelBody extends StatelessWidget {
  final Widget child;
  final VoidCallback? onBack;
  final bool showClose;
  // Changes when the step does, so the new step arrives
  final Object? step;
  final EdgeInsets? padding;
  // The strip along the top that drags the panel down
  final double handle;

  const PanelBody({
    super.key,
    required this.child,
    this.onBack,
    this.showClose = true,
    this.step,
    this.padding,
    this.handle = 26,
  });

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    final back = onBack;
    final drag = context.getInheritedWidgetOfExactType<_PanelDrag>();
    final body = SingleChildScrollView(
      padding: padding ??
          EdgeInsets.fromLTRB(narrow ? 18 : 24, 26, narrow ? 18 : 24, 22),
      child:
          step == null ? child : PanelArrive(key: ValueKey(step), child: child),
    );
    return PopScope(
      canPop: back == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back?.call();
      },
      child: Stack(
        children: [
          body,
          if (drag != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: handle,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: drag.onUpdate,
                onVerticalDragEnd: drag.onEnd,
              ),
            ),
          if (back != null)
            Positioned(
              top: 12,
              left: 12,
              child: PanelRound(
                  icon: Icons.chevron_left_rounded,
                  size: 22,
                  label: 'Back',
                  onTap: back),
            ),
          if (showClose)
            Positioned(
              top: 12,
              right: 12,
              child: PanelRound(
                  icon: Icons.close_rounded,
                  size: 18,
                  label: 'Close',
                  onTap: () => _PanelDrag.of(context)?.close()),
            ),
        ],
      ),
    );
  }
}

// Arrives from half opacity and 5 lower
class PanelArrive extends StatelessWidget {
  final Widget child;

  const PanelArrive({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: const Cubic(0, 0, 0.58, 1),
      builder: (_, t, c) => Opacity(
        opacity: 0.5 + 0.5 * t,
        child: Transform.translate(offset: Offset(0, 5 * (1 - t)), child: c),
      ),
      child: child,
    );
  }
}

class PanelRound extends StatelessWidget {
  final IconData icon;
  final double size;
  final String label;
  final VoidCallback onTap;

  const PanelRound({
    super.key,
    required this.icon,
    required this.size,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return PanelTap(
      label: label,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
                color: Color(0xFFEFEAE2), shape: BoxShape.circle),
            child: Icon(icon, size: size, color: const Color(0xFF554D46)),
          ),
        ),
      ),
    );
  }
}

// A panel button: scales to 0.97 while held, nothing when disabled
class PanelTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final String? label;

  const PanelTap({super.key, required this.child, this.onTap, this.label});

  @override
  State<PanelTap> createState() => _PanelTapState();
}

class _PanelTapState extends State<PanelTap> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => _set(true) : null,
        onTapUp: on ? (_) => _set(false) : null,
        onTapCancel: on ? () => _set(false) : null,
        onTap: on
            ? () {
                HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: const Duration(milliseconds: 150),
          curve: Curves.ease,
          child: widget.child,
        ),
      ),
    );
  }
}

// Soil for the way forward, the light stone for staying
class PanelButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool quiet;
  final Key? buttonKey;
  final double? fontSize;

  const PanelButton(this.label,
      {super.key,
      required this.onTap,
      this.quiet = false,
      this.buttonKey,
      this.fontSize});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    final off = onTap == null;
    final style = Warm.axButton.copyWith(
      fontSize: fontSize ?? (narrow ? 14 : 15),
      color: quiet
          ? const Color(0xFF493B34)
          : off
              ? const Color(0xFF91877E)
              : Warm.ctaInk,
    );
    return PanelTap(
      key: buttonKey,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minHeight: 51),
        padding: const EdgeInsets.all(10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: quiet
              ? const Color(0xFFEEE9E1)
              : off
                  ? const Color(0xFFECE6DD)
                  : Warm.cta,
          borderRadius: BorderRadius.circular(32),
          boxShadow: quiet || off
              ? null
              : const [
                  BoxShadow(
                      color: Color(0x14432E18),
                      blurRadius: 6,
                      offset: Offset(0, 3)),
                ],
        ),
        child: Text(label, textAlign: TextAlign.center, style: style),
      ),
    );
  }
}

// Cancel and the action, the action wider
class PanelActions extends StatelessWidget {
  final String quiet;
  final VoidCallback onQuiet;
  final String main;
  final VoidCallback? onMain;
  final Key? mainKey;
  final Key? quietKey;
  final double top;
  final double? mainSize;

  const PanelActions({
    super.key,
    required this.quiet,
    required this.onQuiet,
    required this.main,
    required this.onMain,
    this.mainKey,
    this.quietKey,
    this.top = 23,
    this.mainSize,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Row(
        children: [
          Expanded(
              flex: 10,
              child: PanelButton(quiet,
                  quiet: true, onTap: onQuiet, buttonKey: quietKey)),
          const SizedBox(width: 10),
          Expanded(
              flex: 17,
              child: PanelButton(main,
                  onTap: onMain, buttonKey: mainKey, fontSize: mainSize)),
        ],
      ),
    );
  }
}
