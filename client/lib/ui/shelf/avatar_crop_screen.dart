import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:miuchio/e2ee/avatar_image.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';

const double _maxZoom = 5;
const _ease = Cubic(0.21, 0.77, 0.22, 1);
const _light = Color(0xFFFFFAF4);
// Enough for a sharp preview at the largest zoom without holding the full photo
const int _decodeCap = 2048;
// The soft copy outside the circle: small, blurred once, with a margin on
// every side so the blur fades out instead of stopping at the photo's edge
const int _softSide = 360;
const double _softPad = 0.3;
const double _softSigma = 13;

class AvatarCropScreen extends StatefulWidget {
  final Uint8List source;
  final Future<Uint8List> Function(Uint8List source, AvatarCrop crop) render;

  const AvatarCropScreen({
    super.key,
    required this.source,
    this.render = AvatarImage.render,
  });

  // Fades in over the page, and leaves sinking a little as it fades
  static Future<Uint8List?> show(BuildContext context, Uint8List source) =>
      Navigator.of(context).push<Uint8List>(PageRouteBuilder(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, __, ___) => AvatarCropScreen(source: source),
        transitionsBuilder: (_, animation, __, child) {
          final leaving = animation.status == AnimationStatus.reverse;
          final t = CurvedAnimation(
              parent: animation,
              curve: leaving ? const Cubic(0, 0, 0.58, 1) : _ease);
          return FadeTransition(
            opacity: t,
            child: leaving
                ? AnimatedBuilder(
                    animation: t,
                    builder: (_, c) => Transform.translate(
                        offset: Offset(0, 8 * (1 - t.value)), child: c),
                    child: child,
                  )
                : child,
          );
        },
      ));

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

// Where the photo sits. Gestures change only this, so a pinch repaints the
// photo and the small preview and nothing else on the screen
class _Frame extends ChangeNotifier {
  double zoom = 1;
  // Photo top left relative to the circle's square, in logical pixels
  Offset offset = Offset.zero;
  bool holding = false;

  void set({double? zoom, Offset? offset, bool? holding}) {
    this.zoom = zoom ?? this.zoom;
    this.offset = offset ?? this.offset;
    this.holding = holding ?? this.holding;
    notifyListeners();
  }

  void changed() => notifyListeners();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  final _frame = _Frame();
  Size? _natural;
  ui.Image? _image;
  ui.Image? _soft;
  double _viewport = 0;
  bool _busy = false;

  double _startZoom = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void dispose() {
    _image?.dispose();
    _soft?.dispose();
    _frame.dispose();
    super.dispose();
  }

  // The size is known first so the crop works while the pixels still decode
  Future<void> _measure() async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(widget.source);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    if (mounted) setState(() => _natural = Size(w.toDouble(), h.toDouble()));
    final fit = math.min(1.0, _decodeCap / math.max(w, h));
    try {
      final codec = await descriptor.instantiateCodec(
          targetWidth: (w * fit).round(), targetHeight: (h * fit).round());
      final frame = await codec.getNextFrame();
      codec.dispose();
      final soft = await _soften(frame.image);
      if (mounted) {
        setState(() {
          _image = frame.image;
          _soft = soft;
        });
      } else {
        frame.image.dispose();
        soft.dispose();
      }
    } catch (_) {
      // Without the pixels the circle stays empty, and Use photo still
      // renders from the original bytes
    } finally {
      descriptor.dispose();
      buffer.dispose();
    }
  }

  static Future<ui.Image> _soften(ui.Image image) {
    final fit = _softSide / math.max(image.width, image.height);
    final w = image.width * fit, h = image.height * fit;
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(w * _softPad, h * _softPad, w, h),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..imageFilter = ui.ImageFilter.blur(
            sigmaX: _softSigma, sigmaY: _softSigma, tileMode: TileMode.decal),
    );
    final picture = rec.endRecording();
    return picture
        .toImage(
            (w * (1 + 2 * _softPad)).round(), (h * (1 + 2 * _softPad)).round())
        .whenComplete(picture.dispose);
  }

  double _scaleFor(double zoom) {
    final n = _natural!;
    return math.max(_viewport / n.width, _viewport / n.height) * zoom;
  }

  // The photo must always cover the circle's square
  Offset _clamp(Offset o, double zoom) {
    final s = _scaleFor(zoom);
    final n = _natural!;
    return Offset(
      o.dx.clamp(_viewport - n.width * s, 0.0),
      o.dy.clamp(_viewport - n.height * s, 0.0),
    );
  }

  Offset _centred(double zoom) {
    final n = _natural!;
    final s = _scaleFor(zoom);
    return Offset(
        (_viewport - n.width * s) / 2, (_viewport - n.height * s) / 2);
  }

  // Runs during layout, so it never notifies there
  void _layout(double viewport) {
    if (viewport == _viewport) return;
    final first = _viewport == 0;
    _viewport = viewport;
    if (first) {
      _frame.offset = _centred(_frame.zoom);
      // The slider and preview are built before the circle is measured
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    _frame.offset = _clamp(_frame.offset, _frame.zoom);
  }

  void _onStart(ScaleStartDetails d, Offset origin) {
    _startZoom = _frame.zoom;
    _startOffset = _frame.offset;
    _startFocal = d.localFocalPoint - origin;
    _frame.set(holding: true);
  }

  // Keeps the photo point under the fingers fixed while zooming
  void _onUpdate(ScaleUpdateDetails d, Offset origin) {
    final zoom = (_startZoom * d.scale).clamp(1.0, _maxZoom);
    final picked = (_startFocal - _startOffset) / _scaleFor(_startZoom);
    final next = d.localFocalPoint - origin - picked * _scaleFor(zoom);
    _frame.set(zoom: zoom, offset: _clamp(next, zoom));
  }

  // The slider zooms around the middle of the circle
  void _zoomTo(double zoom) {
    final centre = Offset(_viewport / 2, _viewport / 2);
    final picked = (centre - _frame.offset) / _scaleFor(_frame.zoom);
    final next = centre - picked * _scaleFor(zoom);
    _frame.set(zoom: zoom, offset: _clamp(next, zoom));
  }

  // The whole photo fitted and centred
  void _reset() {
    if (_natural == null || _viewport == 0) return;
    _frame.set(zoom: 1, offset: _centred(1));
  }

  void _toggleZoom() => _frame.zoom > 1.05 ? _reset() : _zoomTo(2);

  AvatarCrop _crop() {
    final s = _scaleFor(_frame.zoom);
    return AvatarCrop(
      x: (-_frame.offset.dx / s).round(),
      y: (-_frame.offset.dy / s).round(),
      side: (_viewport / s).round(),
    );
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    try {
      final jpeg = await widget.render(widget.source, _crop());
      if (mounted) Navigator.of(context).pop(jpeg);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(AvatarCopy.unusable),
          behavior: SnackBarBehavior.floating));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final short = size.height <= 680;
    final tiny = size.height <= 510;
    final ready = _natural != null && _viewport > 0;
    return Scaffold(
      backgroundColor: const Color(0xFF201A18),
      body: Stack(children: [
        Positioned.fill(
            child: RepaintBoundary(child: _Backdrop(widget.source))),
        Padding(
          padding: EdgeInsets.only(top: tiny ? 6 : (short ? 12 : pad.top)),
          child: Column(children: [
            SizedBox(
              height: short ? 44 : 50,
              child: Padding(
                padding: const EdgeInsets.only(left: 19, right: 30),
                child: Row(children: [
                  const _Back(),
                  const Spacer(),
                  _NavButton(
                      label: AvatarCopy.reset, onTap: ready ? _reset : null),
                ]),
              ),
            ),
            Expanded(
              child: _natural == null
                  ? const Center(
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: _light))
                  : LayoutBuilder(builder: (context, box) {
                      final canvas = box.biggest;
                      _layout(
                          math.min(size.width * 0.81, canvas.height * 0.78));
                      return _stage(canvas);
                    }),
            ),
            FractionallySizedBox(
              widthFactor: 0.78,
              child: Padding(
                padding: EdgeInsets.only(bottom: size.height * 0.05),
                child: Column(children: [
                  Padding(
                    padding:
                        EdgeInsets.only(top: size.height * 0.02, bottom: 12),
                    child: Opacity(
                      opacity: 0.92,
                      child: Text(AvatarCopy.instruction,
                          style: Warm.avInstruction),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: _frame,
                    builder: (_, __) => _ZoomSlider(
                      zoom: _frame.zoom,
                      height: tiny ? 36 : 44,
                      onChanged: ready ? _zoomTo : null,
                    ),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(30, 0, 30,
                  tiny ? 14 : (short ? 18 : math.max(20, pad.bottom))),
              child: Column(children: [
                _UseButton(
                  key: const ValueKey('avatar-use'),
                  height: tiny ? 43 : (size.height * 0.068).clamp(48, 57),
                  face: _preview(32),
                  onTap: _natural == null || _busy ? null : _use,
                ),
                SizedBox(height: tiny ? 6 : (short ? 9 : 13)),
                Text(AvatarCopy.note,
                    textAlign: TextAlign.center,
                    style: Warm.avNote.copyWith(fontSize: tiny ? 11 : null)),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  // The whole middle takes the fingers, the circle sits in its centre
  Widget _stage(Size canvas) {
    final origin =
        Offset((canvas.width - _viewport) / 2, (canvas.height - _viewport) / 2);
    return GestureDetector(
      key: const ValueKey('avatar-stage'),
      behavior: HitTestBehavior.opaque,
      onScaleStart: (d) => _onStart(d, origin),
      onScaleUpdate: (d) => _onUpdate(d, origin),
      onScaleEnd: (_) => _frame.set(holding: false),
      onDoubleTap: _toggleZoom,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.96, end: 1),
        duration: const Duration(milliseconds: 300),
        curve: _ease,
        builder: (_, s, c) => Transform.scale(scale: s, child: c),
        child: AnimatedOpacity(
          opacity: _image == null ? 0 : 1,
          duration: const Duration(milliseconds: 270),
          child: RepaintBoundary(
            child: CustomPaint(
              size: canvas,
              painter: _Stage(
                image: _image,
                soft: _soft,
                frame: _frame,
                scale: _scaleFor,
                natural: _natural!,
                viewport: _viewport,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // How it reads at the size people see you at
  Widget _preview(double size) => Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: const BoxDecoration(
          color: Color(0xFFEAE4DB),
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x1238271B), spreadRadius: 1)],
        ),
        child: _natural == null || _viewport == 0
            ? null
            : RepaintBoundary(
                child: CustomPaint(
                  painter: _Stage(
                    image: _image,
                    frame: _frame,
                    scale: _scaleFor,
                    natural: _natural!,
                    viewport: _viewport,
                    onlyCircle: true,
                  ),
                ),
              ),
      );
}

// The photo sharp inside the circle, and outside it a blurred copy with
// faded edges, everything around the circle dimmed
class _Stage extends CustomPainter {
  final ui.Image? image;
  final ui.Image? soft;
  final _Frame frame;
  final double Function(double zoom) scale;
  final Size natural;
  final double viewport;
  // The small preview draws only what people will see
  final bool onlyCircle;

  _Stage({
    required this.image,
    this.soft,
    required this.frame,
    required this.scale,
    required this.natural,
    required this.viewport,
    this.onlyCircle = false,
  }) : super(repaint: frame);

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null || viewport == 0) return;
    final src =
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
    final s = scale(frame.zoom);
    if (onlyCircle) {
      canvas.scale(size.width / viewport);
      canvas.drawImageRect(img, src, frame.offset & natural * s,
          Paint()..filterQuality = FilterQuality.medium);
      return;
    }
    final origin =
        Offset((size.width - viewport) / 2, (size.height - viewport) / 2);
    final dst = (origin + frame.offset) & natural * s;
    final centre = size.center(Offset.zero);
    final r = viewport / 2;
    final whole = Offset.zero & size;
    final circle = Path()..addOval(Rect.fromCircle(center: centre, radius: r));

    canvas.saveLayer(whole, Paint());

    // The soft copy fades out over a fifth of the photo on every side, so
    // its edges never show as lines
    final blur = soft;
    if (blur != null) {
      // The layer's bounds are only a hint, so the clip keeps the copy's
      // margin from showing as a bright line past the fade
      canvas.saveLayer(dst, Paint());
      canvas.clipRect(dst);
      canvas.drawImageRect(
        blur,
        Rect.fromLTWH(0, 0, blur.width.toDouble(), blur.height.toDouble()),
        Rect.fromLTRB(
          dst.left - dst.width * _softPad,
          dst.top - dst.height * _softPad,
          dst.right + dst.width * _softPad,
          dst.bottom + dst.height * _softPad,
        ),
        Paint()..filterQuality = FilterQuality.low,
      );
      for (final across in [false, true]) {
        canvas.drawRect(
          dst,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = ui.Gradient.linear(
              across ? dst.centerLeft : dst.topCenter,
              across ? dst.centerRight : dst.bottomCenter,
              _edgeFade,
              _edgeStops,
            ),
        );
      }
      canvas.restore();
    }

    canvas.save();
    canvas.clipPath(circle);
    canvas.drawImageRect(
        img, src, dst, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();

    // Everything around the circle is dimmed, the backdrop too
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(whole)
        ..addPath(circle, Offset.zero),
      Paint()
        ..color =
            frame.holding ? const Color(0x60241711) : const Color(0x8C241711),
    );
    canvas.drawCircle(
      centre,
      r - 0.75,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color =
            frame.holding ? const Color(0xFFFFFDF2) : const Color(0xDEFFFDF2),
    );

    // The middle area fades into the screen at its top and bottom
    canvas.drawRect(
      whole,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          whole.topCenter,
          whole.bottomCenter,
          _edgeFade,
          const [0, 0.11, 0.89, 1],
        ),
    );
    canvas.restore();
  }

  static const _edgeFade = [
    Color(0x00000000),
    Color(0xFF000000),
    Color(0xFF000000),
    Color(0x00000000),
  ];
  static const _edgeStops = [0.0, 0.21, 0.79, 1.0];

  @override
  bool shouldRepaint(_Stage old) =>
      old.image != image ||
      old.soft != soft ||
      old.viewport != viewport ||
      old.natural != natural ||
      old.onlyCircle != onlyCircle;
}

// The photo itself, blurred large behind everything and darkened toward the
// edges so the light controls read
class _Backdrop extends StatelessWidget {
  final Uint8List source;

  const _Backdrop(this.source);

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      Positioned(
        left: -50,
        right: -50,
        top: -50,
        bottom: -50,
        child: Opacity(
          opacity: 0.72,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 32, sigmaY: 32),
            child: Image(
              // A blur this wide needs only a small decode
              image: ResizeImage(MemoryImage(source),
                  width: 160, height: 160, policy: ResizeImagePolicy.fit),
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x91180F0A), Color(0x33241813), Color(0xC9160F09)],
            stops: [0.02, 0.48, 0.93],
          ),
        ),
      ),
    ]);
  }
}

class _NavButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _NavButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => _Fade(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
          child: Center(child: Text(label, style: Warm.avNav)),
        ),
      );
}

class _Fade extends StatefulWidget {
  final VoidCallback? onTap;
  final Widget child;
  final String? label;

  const _Fade(
      {super.key, required this.onTap, required this.child, this.label});

  @override
  State<_Fade> createState() => _FadeState();
}

class _FadeState extends State<_Fade> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapUp: on ? (_) => setState(() => _down = false) : null,
        onTapCancel: on ? () => setState(() => _down = false) : null,
        onTap: widget.onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: _down ? 0.62 : (on ? 1 : 0.38),
          child: widget.child,
        ),
      ),
    );
  }
}

class _UseButton extends StatefulWidget {
  final double height;
  final Widget face;
  final VoidCallback? onTap;

  const _UseButton(
      {super.key, required this.height, required this.face, this.onTap});

  @override
  State<_UseButton> createState() => _UseButtonState();
}

class _UseButtonState extends State<_UseButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      child: GestureDetector(
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapUp: on ? (_) => setState(() => _down = false) : null,
        onTapCancel: on ? () => setState(() => _down = false) : null,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.965 : 1,
          duration: Warm.quick,
          curve: const Cubic(0, 0, 0.58, 1),
          child: AnimatedOpacity(
            duration: Warm.quick,
            opacity: on ? 1 : 0.42,
            child: Container(
              height: widget.height,
              decoration: BoxDecoration(
                color:
                    _down ? const Color(0xFFEEE6D7) : const Color(0xFFFAF6EF),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  widget.face,
                  const SizedBox(width: 10),
                  Text(AvatarCopy.use, style: Warm.avUse),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Minus, a light track filled up to the zoom on a log scale, and plus
class _ZoomSlider extends StatelessWidget {
  final double zoom;
  final double height;
  final ValueChanged<double>? onChanged;

  const _ZoomSlider(
      {required this.zoom, required this.height, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final pct = math.log(zoom) / math.log(_maxZoom);
    void set(double z) => change?.call(z.clamp(1.0, _maxZoom));
    void at(double dx, double width) =>
        set(math.pow(_maxZoom, (dx / width).clamp(0.0, 1.0)).toDouble());
    return SizedBox(
      height: height,
      child: Row(children: [
        _Fade(
          label: AvatarCopy.zoomOut,
          onTap: change == null ? null : () => set(zoom - 0.2),
          child: const SizedBox.square(
            dimension: 42,
            child: Center(
              child: SizedBox(
                width: 12,
                height: 1.65,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _light,
                    borderRadius: BorderRadius.all(Radius.circular(1)),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Semantics(
            slider: true,
            label: AvatarCopy.zoom,
            value: AvatarCopy.times(zoom),
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => at(d.localPosition.dx, box.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    at(d.localPosition.dx, box.maxWidth),
                child: CustomPaint(
                  size: Size(box.maxWidth, height),
                  painter: _Track(pct),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _Fade(
          label: AvatarCopy.zoomIn,
          onTap: change == null ? null : () => set(zoom + 0.2),
          child: const SizedBox.square(
            dimension: 42,
            child: Icon(Icons.add_rounded, size: 21, color: _light),
          ),
        ),
      ]),
    );
  }
}

class _Track extends CustomPainter {
  final double pct;

  const _Track(this.pct);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final x = size.width * pct.clamp(0.0, 1.0);
    final bar = RRect.fromLTRBR(
        0, y - 1.5, size.width, y + 1.5, const Radius.circular(2));
    canvas.drawRRect(bar, Paint()..color = const Color(0x45FFFFFF));
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, x, size.height));
    canvas.drawRRect(bar, Paint()..color = const Color(0xFFFFFCF7));
    canvas.restore();
    // The thumb stays inside the track at both ends
    final c = Offset(10 + (size.width - 20) * pct.clamp(0.0, 1.0), y);
    final thumb = Path()..addOval(Rect.fromCircle(center: c, radius: 10));
    canvas.drawShadow(thumb, const Color(0x4D342214), 2, false);
    canvas.drawCircle(c, 10, Paint()..color = const Color(0xFFFFFDF8));
    canvas.drawCircle(
        c,
        9.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFFEFE9E0));
  }

  @override
  bool shouldRepaint(_Track old) => old.pct != pct;
}

class _Back extends StatelessWidget {
  const _Back();

  @override
  Widget build(BuildContext context) => _Fade(
        key: const ValueKey('avatar-back'),
        label: AvatarCopy.photos,
        onTap: () => Navigator.of(context).maybePop(),
        child: SizedBox(
          height: 42,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.chevron_left_rounded, size: 26, color: _light),
            Text(AvatarCopy.photos, style: Warm.avNav),
          ]),
        ),
      );
}

abstract class AvatarCopy {
  static const photos = 'Photos';
  static const reset = 'Reset';
  static const instruction = 'Drag to move · Pinch to zoom';
  static const use = 'Use photo';
  static const note = 'Only people in your albums can see it.';
  static const zoom = 'Zoom';
  static const zoomIn = 'Zoom in';
  static const zoomOut = 'Zoom out';
  static String times(double z) => '${z.toStringAsFixed(1)} times';
  static const unusable = "This photo couldn't be used. Try another one.";
}
