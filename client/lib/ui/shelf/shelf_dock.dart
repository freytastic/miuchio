import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:miuchio/e2ee/handle.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/bell_glyph.dart';
import 'package:miuchio/ui/widgets/glides.dart';
import 'package:miuchio/ui/widgets/member_face.dart';
import 'package:miuchio/ui/widgets/miuchio_mark.dart';

enum DockAdd { off, menu, grid }

// The shelf bar, one pill. At rest it holds Albums, + and Activity with your
// photo at the end. Your photo opens into a chip for your profile with My ID
// waiting at the end, and My ID opens across. + trades the tabs for two
// choices, and Add photos folds the pill down to the close
class ShelfDock extends StatefulWidget {
  final bool unread;
  final DockAdd add;
  final String name;
  final Uint8List? photo;
  final String? handle;
  final VoidCallback onMake;
  final VoidCallback onPhotos;
  final VoidCallback onNew;
  final VoidCallback? onActivity;
  final VoidCallback? onProfile;

  const ShelfDock({
    super.key,
    required this.unread,
    required this.add,
    required this.name,
    required this.photo,
    required this.handle,
    required this.onMake,
    required this.onPhotos,
    required this.onNew,
    required this.onActivity,
    required this.onProfile,
  });

  static const double height = 56;

  // 16 in, concentric with the phone's corner, above a button nav bar
  static double bottomOf(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return inset >= 40 ? inset + 8 : 16;
  }

  // Where content stops so it clears the dock's top edge by 24
  static double clearOf(BuildContext context) =>
      bottomOf(context) + height + 24;

  @override
  State<ShelfDock> createState() => _ShelfDockState();
}

const _move = Duration(milliseconds: 355);
const _moveCurve = Cubic(0.26, 0.86, 0.2, 1);
const _idShownFor = Duration(seconds: 20);

class _ShelfDockState extends State<ShelfDock> with TickerProviderStateMixin {
  late final Glides _g = Glides(this);
  late final _shelfL = _g.add(0);
  late final _shelfR = _g.add(0);
  late final _albumsW = _g.add(48);
  late final _albumsBg = _g.add(1);
  late final _albumsY = _g.add(-7);
  late final _youL = _g.add(0);
  late final _youR = _g.add(0);
  late final _idL = _g.add(0);
  late final _idOpacity = _g.add(0);
  late final _idScale = _g.add(0.65);
  late final _markScale = _g.add(1);
  late final _markY = _g.add(-7);
  late final _plusTurn = _g.add(0);
  late final _tabsHidden = _g.add(0);
  late final _tabsScale = _g.add(1);
  late final _youHidden = _g.add(0);
  late final _youScale = _g.add(1);
  late final _pairOpacity = _g.add(0);
  late final _pairOut = _g.add(1);
  // Text that comes and goes with a step
  late final _tools = _Fade(_g, true);
  late final _albumsLabel = _Fade(_g, true);
  late final _youLegend = _Fade(_g, false);
  late final _idLegend = _Fade(_g, false);
  late final _markLabel = _Fade(_g, true);

  int _step = 0;
  double? _width;
  String _said = '';
  Timer? _hideId;
  Timer? _clearSaid;
  late final AppLifecycleListener _life;

  bool get _adding => widget.add != DockAdd.off;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onHide: () => _go(0));
  }

  @override
  void didUpdateWidget(covariant ShelfDock old) {
    super.didUpdateWidget(old);
    if (old.add != widget.add) _retarget(animate: true);
  }

  @override
  void dispose() {
    _life.dispose();
    _hideId?.cancel();
    _clearSaid?.cancel();
    _g.dispose();
    super.dispose();
  }

  void _go(int step) {
    if (step == _step || !mounted) return;
    setState(() {
      _step = step;
      if (step == 0) _said = '';
    });
    _hideId?.cancel();
    if (step == 2) _hideId = Timer(_idShownFor, () => _go(1));
    _retarget(animate: true);
  }

  Future<void> _copy() async {
    final h = widget.handle;
    if (h == null) return;
    var said = DockCopy.copied;
    try {
      await Clipboard.setData(ClipboardData(text: formatHandle(h)));
    } catch (_) {
      said = DockCopy.copyFailed;
    }
    if (!mounted) return;
    setState(() => _said = said);
    _clearSaid?.cancel();
    _clearSaid = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _said = '');
    });
  }

  void _retarget({required bool animate}) {
    final w = _width;
    if (w == null) return;
    final still = !animate || MediaQuery.disableAnimationsOf(context);
    Duration d(int ms) => still ? Duration.zero : Duration(milliseconds: ms);
    final move = still ? Duration.zero : _move;
    void glide(Glide g, double v) => g.to(v, move, curve: _moveCurve);
    final step = _step;
    final grid = widget.add == DockAdd.grid;

    glide(_shelfL, grid ? w / 2 - 28 : 0);
    glide(_shelfR, grid ? w / 2 - 28 : (step == 0 ? 0 : w - 56));
    glide(_albumsW, step == 0 ? w / 2 - 32 : 48);
    _albumsBg.to(step == 0 ? 1 : 0, d(200));
    glide(_albumsY, step == 0 ? -7 : 0);
    glide(_youL, step == 0 ? w - 56 : 64);
    glide(_youR, step == 0 ? 0 : (step == 2 ? w - 120 : 64));
    glide(_idL, step == 2 ? 128 : w - 56);
    _idOpacity.to(step == 0 ? 0 : 1, d(step == 0 ? 100 : 155));
    glide(_idScale, step == 0 ? 0.65 : 1);
    glide(_markScale, step == 2 ? 1.1 : 1);
    glide(_markY, step == 2 ? 0 : -7);

    glide(_plusTurn, _adding ? 0.125 : 0);
    // Tabs leave quickly and come straight back
    _tabsHidden.to(_adding ? 1 : 0, _adding ? d(90) : Duration.zero);
    _tabsScale.to(_adding ? 0.86 : 1, _adding ? d(150) : Duration.zero);
    _youHidden.to(_adding ? 1 : 0, d(_adding ? 90 : 155));
    _youScale.to(_adding ? 0.86 : 1, _adding ? d(150) : move,
        curve: _adding ? Curves.ease : _moveCurve);

    final menu = widget.add == DockAdd.menu;
    _pairOpacity.to(menu ? 1 : 0, d(menu ? 180 : 100),
        delay: menu ? d(85) : Duration.zero);
    _pairOut.to(menu ? 0 : 1, menu ? move : d(180),
        curve: menu ? _moveCurve : Curves.ease);

    _tools.set(step == 0, still);
    _albumsLabel.set(step == 0, still);
    _youLegend.set(step == 1, still);
    _idLegend.set(step == 2, still);
    _markLabel.set(step != 2, still);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = ShelfDock.bottomOf(context);
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        // A pop held by the shelf's add menu reaches here too
        if (!popped && _step > 0) _go(_step - 1);
      },
      child: Stack(
        children: [
          if (_step != 0)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _go(0),
              ),
            ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottom,
            height: ShelfDock.height,
            child: LayoutBuilder(builder: (context, box) {
              if (_width != box.maxWidth) {
                _width = box.maxWidth;
                _retarget(animate: false);
              }
              return RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _g,
                  builder: (context, _) => _nav(box.maxWidth),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _nav(double w) {
    final narrow = w <= 325;
    final step = _step;
    final markW = narrow && step == 2 ? 38.0 : 56.0;
    return Semantics(
      container: true,
      label: DockCopy.shelf,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _stone(
            left: _shelfL.value,
            right: _shelfR.value,
            child: Stack(children: [
              Positioned(
                top: 4,
                left: 4,
                width: _albumsW.value,
                height: 48,
                child: _hideForAdd(
                  child: _Tap(
                    radius: 24,
                    label: step == 0 ? DockCopy.albums : DockCopy.backToAlbums,
                    onTap: _adding ? null : () => _go(0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Warm.shadow(0.055 * _albumsBg.value),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: _Labelled(
                        glyphY: _albumsY.value,
                        glyph: const _Glyph(_albumsSvg, size: 22),
                        label: DockCopy.albums,
                        labelBottom: 5,
                        labelStyle: Warm.dockLabel,
                        fade: _albumsLabel,
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          Positioned(
            top: 4,
            left: w / 2 - 24,
            width: 48 + 4 + (w / 2 - 84),
            height: 48,
            child: _tools.wrap(
              ignore: step != 0,
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PlusButton(
                      turn: _plusTurn.value,
                      label: _adding ? DockCopy.cancel : DockCopy.add,
                      onTap: widget.onMake,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _hideForAdd(
                        child: _Tap(
                          label: DockCopy.activity,
                          onTap: _adding ? null : widget.onActivity,
                          child: _Labelled(
                            glyphY: -7,
                            glyph: _Bell(unread: widget.unread),
                            label: DockCopy.activity,
                            labelBottom: 5,
                            labelStyle: Warm.dockLabel
                                .copyWith(color: Warm.dockActivity),
                          ),
                        ),
                      ),
                    ),
                  ]),
            ),
          ),
          _stone(
            left: _youL.value,
            right: _youR.value,
            bare: step == 0,
            opacity: 1 - _youHidden.value,
            scale: _youScale.value,
            child: _Tap(
              radius: 28,
              label: step == 0
                  ? DockCopy.you
                  : step == 2
                      ? DockCopy.hideId
                      : DockCopy.profile,
              onTap: _adding
                  ? null
                  : () {
                      if (_step != 1) return _go(1);
                      _go(0);
                      widget.onProfile?.call();
                    },
              child: Stack(children: [
                Positioned(
                  left: 4,
                  top: 4,
                  bottom: 4,
                  width: w - 132,
                  child: Row(children: [
                    _You(name: widget.name, photo: widget.photo),
                    SizedBox(width: narrow ? 5 : 10),
                    Expanded(
                      child: _youLegend.wrap(
                        child: _Legend(
                          top: Text(widget.name.trim().isEmpty
                              ? DockCopy.you
                              : widget.name.trim()),
                          bottom: const Text(DockCopy.profileShort),
                          narrow: narrow,
                        ),
                      ),
                    ),
                  ]),
                ),
                if (w > 305)
                  Positioned(
                    right: narrow ? 6 : 12,
                    top: 0,
                    bottom: 0,
                    child: _youLegend.wrap(
                      child: const Icon(Icons.chevron_right_rounded,
                          size: 20, color: Warm.dockChevron),
                    ),
                  ),
              ]),
            ),
          ),
          _stone(
            left: _idL.value,
            right: 0,
            opacity: _idOpacity.value,
            scale: _idScale.value,
            ignore: step == 0,
            child: Stack(children: [
              Positioned(
                left: 0,
                top: 0,
                width: markW,
                height: 56,
                child: _Tap(
                  label: step == 2
                      ? DockCopy.hideMiuchioId
                      : DockCopy.showMiuchioId,
                  onTap: () => _go(step == 2 ? 1 : 2),
                  child: _Labelled(
                    glyphY: _markY.value,
                    glyphScale: _markScale.value,
                    glyph: const MiuchioMark(size: 21, ground: Warm.stoneTop),
                    label: DockCopy.myId,
                    labelBottom: 9,
                    labelStyle: Warm.dockMarkLabel,
                    fade: _markLabel,
                  ),
                ),
              ),
              Positioned(
                left: markW,
                top: 0,
                bottom: 0,
                width: w - 128 - markW - 54,
                child: _idLegend.wrap(
                  ignore: step != 2,
                  child: _Legend(
                    top: Text(_said.isEmpty ? DockCopy.miuchioId : _said),
                    bottom: Text(
                      step == 2 && widget.handle != null
                          ? formatHandle(widget.handle!)
                          : '',
                      style: narrow
                          ? Warm.dockId.copyWith(letterSpacing: 0)
                          : Warm.dockId,
                    ),
                    narrow: narrow,
                    smallFirst: true,
                  ),
                ),
              ),
              Positioned(
                right: 4,
                top: 5,
                child: _idLegend.wrap(
                  ignore: step != 2,
                  child: _Tap(
                    radius: 23,
                    label: DockCopy.copyId,
                    onTap: _copy,
                    child: SizedBox.square(
                      dimension: 46,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                            color: Warm.dockCopy, shape: BoxShape.circle),
                        child: Icon(
                          _said == DockCopy.copied
                              ? Icons.check_rounded
                              : Icons.copy_outlined,
                          size: 19,
                          color: Warm.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          Positioned(
            left: 4,
            right: 4,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: widget.add != DockAdd.menu,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _choice(w, 1, Icons.add_photo_alternate_outlined,
                      DockCopy.addPhotos, widget.onPhotos),
                  _choice(w, -1, null, DockCopy.newAlbum, widget.onNew),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hideForAdd({required Widget child}) => Opacity(
        opacity: 1 - _tabsHidden.value,
        child: Transform.scale(scale: _tabsScale.value, child: child),
      );

  Widget _choice(
      double w, double side, IconData? icon, String label, VoidCallback onTap) {
    final out = _pairOut.value;
    final tight = w <= 326;
    return Opacity(
      opacity: _pairOpacity.value,
      child: Transform.translate(
        offset: Offset(16 * side * out, 0),
        child: Transform.scale(
          scale: 1 - 0.06 * out,
          child: _Tap(
            radius: 24,
            pressColor: const Color(0x0D3B281E),
            label: label,
            onTap: onTap,
            child: SizedBox(
              width: (w - 8) / 2 - 28,
              height: 48,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  icon == null
                      ? const _Glyph(_albumsSvg, size: 20)
                      : Icon(icon, size: 19, color: Warm.ink),
                  SizedBox(width: tight ? 5 : 8),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        softWrap: false,
                        style: tight
                            ? Warm.dockChoice.copyWith(fontSize: 12.5)
                            : Warm.dockChoice),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stone({
    required double left,
    required double right,
    required Widget child,
    bool bare = false,
    double opacity = 1,
    double scale = 1,
    bool ignore = false,
  }) {
    return Positioned(
      left: left,
      right: right,
      top: 0,
      height: ShelfDock.height,
      child: IgnorePointer(
        ignoring: ignore,
        child: Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: scale,
            child: DecoratedBox(
              decoration: bare ? const BoxDecoration() : _stoneDecoration,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final _stoneDecoration = BoxDecoration(
  gradient: const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Warm.stoneTop, Warm.dockStoneBottom],
  ),
  borderRadius: BorderRadius.circular(28),
  border: Border.all(
      color: Warm.shadow(0.07),
      width: 0.6,
      strokeAlign: BorderSide.strokeAlignInside),
  boxShadow: [
    BoxShadow(
        color: Warm.shadow(0.045), blurRadius: 2, offset: const Offset(0, 1)),
    BoxShadow(
        color: Warm.shadow(0.055), blurRadius: 16, offset: const Offset(0, 5)),
    BoxShadow(
        color: Warm.shadow(0.065), blurRadius: 35, offset: const Offset(0, 15)),
  ],
);

// Opacity and a 4 point slide for text that a step shows or hides
class _Fade {
  final Glide _opacity;
  final Glide _dx;

  _Fade(Glides g, bool shown)
      : _opacity = g.add(shown ? 1 : 0),
        _dx = g.add(shown ? 0 : 4);

  void set(bool shown, bool still) {
    Duration d(int ms) => still ? Duration.zero : Duration(milliseconds: ms);
    _opacity.to(shown ? 1 : 0, d(shown ? 160 : 80),
        delay: shown ? d(75) : Duration.zero);
    _dx.to(shown ? 0 : 4, d(shown ? 245 : 150),
        delay: shown ? d(65) : Duration.zero);
  }

  Widget wrap({required Widget child, bool ignore = false}) => IgnorePointer(
        ignoring: ignore || _opacity.value == 0,
        child: Opacity(
          opacity: _opacity.value,
          child:
              Transform.translate(offset: Offset(_dx.value, 0), child: child),
        ),
      );
}

// A glyph lifted 7 above centre with its label along the bottom
class _Labelled extends StatelessWidget {
  final double glyphY;
  final double glyphScale;
  final Widget glyph;
  final String label;
  final double labelBottom;
  final TextStyle labelStyle;
  final _Fade? fade;

  const _Labelled({
    required this.glyphY,
    required this.glyph,
    required this.label,
    required this.labelBottom,
    required this.labelStyle,
    this.glyphScale = 1,
    this.fade,
  });

  @override
  Widget build(BuildContext context) {
    final text = Text(label, maxLines: 1, softWrap: false, style: labelStyle);
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Transform.translate(
          offset: Offset(0, glyphY),
          child: Transform.scale(scale: glyphScale, child: glyph),
        ),
        Positioned(
          bottom: labelBottom,
          child: fade?.wrap(child: text) ?? text,
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final Text top;
  final Text bottom;
  final bool narrow;
  // The ID reads its label first, small over the number
  final bool smallFirst;

  const _Legend({
    required this.top,
    required this.bottom,
    required this.narrow,
    this.smallFirst = false,
  });

  @override
  Widget build(BuildContext context) {
    final strong =
        narrow ? Warm.dockName.copyWith(fontSize: 13) : Warm.dockName;
    final small =
        narrow ? Warm.dockSmall.copyWith(fontSize: 11) : Warm.dockSmall;
    Widget line(Text t, TextStyle s) => DefaultTextStyle(
          style: s,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          child: t,
        );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: smallFirst
          ? [line(top, small), const SizedBox(height: 2), line(bottom, strong)]
          : [line(top, strong), const SizedBox(height: 2), line(bottom, small)],
    );
  }
}

class _You extends StatelessWidget {
  final String name;
  final Uint8List? photo;

  const _You({required this.name, required this.photo});

  @override
  Widget build(BuildContext context) {
    final n = name.trim();
    return FaceCircle(
      size: 48,
      color: photo == null ? Warm.orbPeach : Colors.transparent,
      photo: photo,
      child: Text(n.isEmpty ? '' : n[0].toUpperCase(),
          style: Warm.avatarInitial.copyWith(fontSize: 18)),
    );
  }
}

class _PlusButton extends StatefulWidget {
  final double turn;
  final String label;
  final VoidCallback onTap;

  const _PlusButton(
      {required this.turn, required this.label, required this.onTap});

  @override
  State<_PlusButton> createState() => _PlusButtonState();
}

class _PlusButtonState extends State<_PlusButton> {
  bool _pressed = false;

  void _set(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapCancel: () => _set(false),
        onTapUp: (_) => _set(false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? Warm.pressScale : 1,
          duration: Warm.quick,
          curve: Warm.easeOut,
          child: SizedBox.square(
            dimension: 48,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _pressed ? Warm.ctaPressed : Warm.cta,
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x243B281E),
                      blurRadius: 4,
                      offset: Offset(0, 2)),
                ],
              ),
              child: Transform.rotate(
                angle: widget.turn * 2 * 3.141592653589793,
                child:
                    const Icon(Icons.add_rounded, size: 20, color: Warm.ctaInk),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// A button that dims a touch while held
class _Tap extends StatefulWidget {
  final Widget child;
  final String label;
  final VoidCallback? onTap;
  final double radius;
  final Color pressColor;

  const _Tap({
    required this.child,
    required this.label,
    required this.onTap,
    this.radius = 0,
    this.pressColor = const Color(0x0A000000),
  });

  @override
  State<_Tap> createState() => _TapState();
}

class _TapState extends State<_Tap> {
  bool _pressed = false;

  void _set(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => _set(true) : null,
        onTapCancel: on ? () => _set(false) : null,
        onTapUp: on ? (_) => _set(false) : null,
        onTap: widget.onTap,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (_pressed)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.pressColor,
                      borderRadius: BorderRadius.circular(widget.radius),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Bell extends StatelessWidget {
  final bool unread;

  const _Bell({required this.unread});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 20,
      child: Stack(clipBehavior: Clip.none, children: [
        const BellGlyph(size: 20, color: Warm.dockActivity),
        if (unread)
          Positioned(
            top: 1,
            right: 1,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: Warm.warn,
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(color: Warm.stoneTop, spreadRadius: 1.5),
                ],
              ),
            ),
          ),
      ]),
    );
  }
}

class _Glyph extends StatelessWidget {
  final String svg;
  final double size;

  const _Glyph(this.svg, {required this.size});

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        svg,
        width: size,
        height: size,
        colorFilter: const ColorFilter.mode(Warm.ink, BlendMode.srcIn),
      );
}

// A print in front of another, the shelf's own shape
const _albumsSvg = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" '
    'stroke-width="1.7" stroke-linejoin="round">'
    '<path d="M8.5 6.2V4.6c0-.9.7-1.6 1.6-1.6h8.3c.9 0 1.6.7 1.6 1.6v10.6'
    'c0 .9-.7 1.6-1.6 1.6h-1.9"/>'
    '<rect x="4" y="6.6" width="12.4" height="14.4" rx="1.6"/>'
    '<rect x="6.3" y="8.9" width="7.8" height="7.6" rx="0.6"/></svg>';

abstract class DockCopy {
  static const shelf = 'Album shelf';
  static const albums = 'Albums';
  static const backToAlbums = 'Back to albums';
  static const cancel = 'Cancel';
  static const add = 'Add photos or create an album';
  static const activity = 'Activity';
  static const you = 'You';
  static const hideId = 'Hide ID';
  static const profile = 'Profile and settings';
  static const profileShort = 'Profile & settings';
  static const hideMiuchioId = 'Hide Miuchio ID';
  static const showMiuchioId = 'Show Miuchio ID';
  static const myId = 'My ID';
  static const miuchioId = 'Miuchio ID';
  static const copyId = 'Copy Miuchio ID';
  static const copied = 'Copied';
  static const copyFailed = 'Copy failed';
  static const addPhotos = 'Add photos';
  static const newAlbum = 'New album';
}
