import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:miuchio/ui/create/glass_sheet.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/peek_route.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

import 'talk_copy.dart';

const _barrier = Color(0x8A000000);
const _corners = BorderRadius.vertical(top: Radius.circular(22));
const _enter = Cubic(0.2, 0, 0, 1);
const _exit = Cubic(0.3, 0, 1, 1);

Future<void> showTalkSheet(BuildContext context, WidgetBuilder builder) =>
    TalkSheet(context, builder).show();

// Takes the sheet down together with anything asked on top of it
void closeTalkSheet(BuildContext context) =>
    context.getInheritedWidgetOfExactType<_Scope>()?.sheet.close();

// A glass sheet over the photo that a finger can raise and lower. Pushing a
// route takes the pointer from the finger, so a sheet being raised lives in an
// overlay entry and becomes a route once it rests. Only its head drags it down
// from there, so what is under the head can scroll
class TalkSheet {
  // Speeds in pixels a second, heights as a share of the sheet
  static const _flick = 400.0;
  static const _least = 0.07;
  static const _give = 0.35;
  static const _stiffness = 420.0;

  final NavigatorState _navigator;
  final WidgetBuilder _builder;
  final bool _still;
  final GlobalKey _key = GlobalKey();
  final GlobalKey _panel = GlobalKey();
  final Completer<void> _closed = Completer();

  _TalkRoute? _route;
  OverlayEntry? _entry;
  LocalHistoryEntry? _back;
  bool _held = false;
  bool _leaving = false;
  double _from = 0;
  // Moved by the finger before there was a height to measure it against
  double _owed = 0;
  double? _speed;

  TalkSheet(BuildContext context, this._builder)
      : _navigator = Navigator.of(context, rootNavigator: true),
        _still = MediaQuery.disableAnimationsOf(context);

  late final AnimationController _at = AnimationController(
    vsync: _navigator,
    duration: _still ? Duration.zero : const Duration(milliseconds: 250),
    reverseDuration: _still ? Duration.zero : const Duration(milliseconds: 200),
  );

  // How far up it is, 0 out of sight and 1 at rest
  Animation<double> get at => _at.view;

  // Done once it is out of sight
  Future<void> get closed => _closed.future;

  Future<void> show() => _navigator.push(_route = _TalkRoute(this));

  // Comes up under a finger that then moves and releases it
  void lift() {
    _held = true;
    _at.addStatusListener(_onRaised);
    _navigator.overlay!.insert(_entry = OverlayEntry(
        builder: (_) => _TalkSheet(key: _key, sheet: this, resting: false)));
    _back = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (_back == null) return;
        _back = null;
        close();
      },
    );
    // Asked by context, the route would rebuild whoever asked as it changes
    _navigator.popUntil((route) {
      if (route is ModalRoute) route.addLocalHistoryEntry(_back!);
      return true;
    });
  }

  // A touch catches it wherever it is
  void hold() {
    if (_leaving) return;
    _held = true;
    _from = _at.value;
    if (_at.isAnimating) _at.stop();
  }

  void moveBy(double dy) {
    if (_leaving) return;
    final tall = _tall;
    if (tall == null) {
      _owed += dy;
      return;
    }
    _at.value -= (dy + _owed) / tall;
    _owed = 0;
  }

  void release(double speed) {
    if (_leaving || !_held) return;
    _held = false;
    if (_owed != 0) moveBy(0);
    final stays = speed.abs() > _flick
        ? speed < 0
        : _at.value >= _from - _give && _at.value > _least;
    final tall = _tall;
    final up = tall == null ? 0.0 : -speed / tall;
    if (!stays) return close(up);
    if (_at.isCompleted) {
      if (_entry != null) _rest();
      return;
    }
    _still ? _at.value = 1 : _at.animateWith(_ride(1, up));
  }

  void close([double? speed]) {
    if (_leaving) return;
    _speed = speed;
    final route = _route;
    if (route == null) return _leave();
    if (!route.isActive) return;
    _navigator
      ..popUntil((r) => r == route)
      ..pop();
  }

  // For when the photo under a sheet that never came to rest is gone
  void drop() {
    if (_entry != null) _finish();
  }

  double? get _tall {
    final box = _panel.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size.height : null;
  }

  // Keeps the speed of the finger, up to where it would hit the edge instead of
  // easing into it. It heads a hair past the edge so it ends without a tail
  Simulation _ride(double to, double speed) {
    const past = 0.01;
    final end = to == 0 ? -past : to + past;
    final most = math.sqrt(_stiffness) * (end - _at.value).abs();
    return SpringSimulation(
      SpringDescription.withDampingRatio(mass: 1, stiffness: _stiffness),
      _at.value,
      end,
      speed.clamp(-most, most),
      tolerance: const Tolerance(distance: past, velocity: double.infinity),
    );
  }

  void _leave() {
    _leaving = true;
    if (_entry != null && _at.isDismissed) return _finish();
    final speed = _speed;
    speed == null || _still
        ? _at.animateBack(0, curve: _exit)
        : _at.animateBackWith(_ride(0, speed));
  }

  void _onRaised(AnimationStatus status) {
    if (status.isCompleted && !_held) _rest();
    if (status.isDismissed && _leaving) _finish();
  }

  // Nothing moves here, so the rebuild under the route goes unseen
  void _rest() {
    _at.removeStatusListener(_onRaised);
    final entry = _letGo();
    unawaited(show());
    entry
      ..remove()
      ..dispose();
  }

  OverlayEntry _letGo() {
    final back = _back;
    _back = null;
    back?.remove();
    final entry = _entry!;
    _entry = null;
    return entry;
  }

  void _finish() {
    _leaving = true;
    _letGo()
      ..remove()
      ..dispose();
    _at.dispose();
    _closed.complete();
  }
}

class _TalkRoute extends PeekRoute<void> {
  final TalkSheet sheet;

  _TalkRoute(this.sheet)
      : super(
          transitionDuration: sheet._at.duration!,
          reverseTransitionDuration: sheet._at.reverseDuration!,
          builder: (_, __, ___) =>
              _TalkSheet(key: sheet._key, sheet: sheet, resting: true),
        );

  @override
  AnimationController createAnimationController() => sheet._at;

  @override
  TickerFuture didPush() {
    final done = super.didPush();
    return sheet._at.isCompleted
        ? done
        : sheet._at.animateTo(1, curve: _enter);
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    sheet._at.isDismissed ? sheet._leaving = true : sheet._leave();
    return popped;
  }

  @override
  void dispose() {
    super.dispose();
    sheet._closed.complete();
  }
}

class _Scope extends InheritedWidget {
  final TalkSheet sheet;

  const _Scope({required this.sheet, required super.child});

  @override
  bool updateShouldNotify(_Scope old) => false;
}

class _TalkSheet extends StatelessWidget {
  final TalkSheet sheet;
  final bool resting;

  const _TalkSheet({super.key, required this.sheet, required this.resting});

  static final _slide = Tween(begin: const Offset(0, 1), end: Offset.zero);

  @override
  Widget build(BuildContext context) {
    final room = MediaQuery.sizeOf(context).height -
        MediaQuery.viewPaddingOf(context).top;
    return _Scope(
      sheet: sheet,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            button: true,
            label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: sheet.close,
              child: FadeTransition(
                  opacity: sheet.at, child: const ColoredBox(color: _barrier)),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SlideTransition(
              position: sheet.at.drive(_slide),
              child: Stack(fit: StackFit.passthrough, children: [
                ConstrainedBox(
                  key: sheet._panel,
                  constraints: BoxConstraints(maxHeight: room),
                  child: StillGlass(
                    radius: _corners,
                    barrier: _barrier,
                    // Recorded once, the slide only moves it
                    child: RepaintBoundary(
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          border: Border(
                              top: BorderSide(color: Warm.glassHairline)),
                          borderRadius: _corners,
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: DefaultTextStyle(
                              style: Warm.talkBase,
                              child: Builder(builder: sheet._builder)),
                        ),
                      ),
                    ),
                  ),
                ),
                // A route pushed from here would land under the entry
                if (!resting) Positioned.fill(child: _Grip(sheet)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _Grip extends StatelessWidget {
  final TalkSheet? sheet;
  final Widget? child;

  const _Grip(this.sheet, {this.child});

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onVerticalDragDown: (_) => sheet?.hold(),
        onVerticalDragUpdate: (d) => sheet?.moveBy(d.delta.dy),
        onVerticalDragEnd: (d) => sheet?.release(d.primaryVelocity ?? 0),
        onVerticalDragCancel: () => sheet?.release(0),
        child: child,
      );
}

// Lets the owner's Remove show beside other people's notes or hearts
class TalkManage extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;

  const TalkManage({super.key, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: TalkTap(
          onTap: onTap,
          child: TalkWord(on ? TalkCopy.done : TalkCopy.manage, Warm.talkBase,
              side: Alignment.centerLeft),
        ),
      );
}

// A word large enough to tap
class TalkWord extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Alignment side;

  const TalkWord(this.text, this.style,
      {super.key, this.side = Alignment.centerRight});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Align(
          alignment: side,
          widthFactor: 1,
          heightFactor: 1,
          child: Text(text, style: style),
        ),
      );
}

// The grab bar and the title row
class TalkSheetHead extends StatelessWidget {
  final String title;
  final TextStyle titleStyle;
  final int count;
  final TextStyle countStyle;
  final Color closeColor;
  final String closeLabel;
  // From the grab bar to the title row
  final double gap;
  final Widget? action;

  const TalkSheetHead({
    super.key,
    required this.title,
    required this.titleStyle,
    required this.count,
    required this.countStyle,
    required this.closeColor,
    required this.closeLabel,
    this.gap = 0,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return _Grip(
      context.getInheritedWidgetOfExactType<_Scope>()?.sheet,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 23,
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Warm.glassHairlineStrong,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(24, gap, 12, 0),
          child: Row(children: [
            Expanded(
              child: Semantics(
                header: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: title, style: titleStyle),
                    if (count > 0) ...[
                      const WidgetSpan(child: SizedBox(width: 8)),
                      TextSpan(text: '$count', style: countStyle),
                    ],
                  ])),
                ),
              ),
            ),
            if (action != null) action!,
            TalkTap(
              label: closeLabel,
              onTap: () => closeTalkSheet(context),
              child: SizedBox.square(
                dimension: 44,
                child: Icon(Icons.close_rounded, size: 18, color: closeColor),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class TalkTap extends StatelessWidget {
  final String? label;
  final VoidCallback? onTap;
  // Shrinks while it is held
  final bool press;
  final Widget child;

  const TalkTap({
    super.key,
    this.label,
    required this.onTap,
    required this.child,
    this.press = false,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: label != null,
        onTap: label == null ? null : onTap,
        child: press
            ? PressableScale(onTap: onTap, child: child)
            : GestureDetector(
                behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

// Why something is missing or paused, or why it did not go through
class TalkNotice extends StatelessWidget {
  final String text;
  final bool warn;

  const TalkNotice(this.text, {super.key, this.warn = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
        child: Semantics(
          liveRegion: true,
          child: Text(text,
              style: warn
                  ? Warm.talkNotice.copyWith(color: Warm.warnGlassSoft)
                  : Warm.talkNotice),
        ),
      );
}
