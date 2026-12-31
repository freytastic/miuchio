import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:miuchio/diagnostics/fx.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/frozen_backdrop.dart';

// Warm blurred overlay that keeps the shelf visible
class GlassSheet extends StatelessWidget {
  final Widget child;

  const GlassSheet({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const FrozenBackdrop(
          sigma: Warm.glassBlur,
          saturation: Warm.glassSaturation,
          color: Warm.glassScrim,
        ),
        child,
      ],
    );
  }

  static final ui.ImageFilter filter = filterOf(Warm.glassBlur);

  static ui.ImageFilter filterOf(double sigma, {Rect? bounds}) =>
      ui.ImageFilter.compose(
        outer:
            ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, bounds: bounds),
        inner: ui.ColorFilter.matrix(Warm.saturation(Warm.glassSaturation)),
      );
}

// The same glass on a panel. The blur is clipped to the panel, so it costs
// only the area it covers
class GlassPanel extends StatelessWidget {
  final Widget child;
  final BorderRadius radius;

  const GlassPanel({super.key, required this.child, required this.radius});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: GlassSheet.filter,
        child: ColoredBox(color: Warm.glassScrim, child: child),
      ),
    );
  }
}

// The glass of a sheet that stays up. It blurs live while the sheet rises and
// is one still picture after, so scrolling and typing on it cost no blur
class StillGlass extends StatefulWidget {
  final Widget child;
  final BorderRadius radius;
  // Lies between the glass and the page behind
  final Color barrier;

  const StillGlass({
    super.key,
    required this.child,
    required this.radius,
    required this.barrier,
  });

  @override
  State<StillGlass> createState() => _StillGlassState();
}

class _StillGlassState extends State<StillGlass> {
  // Eight pixels of blur in the picture, more is lost once it is scaled up
  static const double _scale = 8 / Warm.glassBlur;

  Animation<double>? _route;
  ui.Image? _still;
  Size _screen = Size.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeStatusListener(_onRoute);
    _route = route?..addStatusListener(_onRoute);
    if (route != null) _onRoute(route.status);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_onRoute);
    _still?.dispose();
    super.dispose();
  }

  void _onRoute(AnimationStatus status) {
    if (!status.isCompleted || _still != null || Fx.noBlur) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
  }

  void _settle() {
    if (!mounted || _still != null) return;
    final box = routeBehind(context);
    final still = box == null ? null : _picture(box);
    if (still == null) return;
    setState(() {
      _still = still;
      _screen = box!.size;
    });
  }

  ui.Image? _picture(RenderRepaintBoundary box) {
    ui.Image? small;
    ui.Picture? picture;
    try {
      small = box.toImageSync(pixelRatio: _scale);
      final area =
          Offset.zero & Size(small.width.toDouble(), small.height.toDouble());
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawImage(
            small,
            Offset.zero,
            Paint()
              ..imageFilter =
                  GlassSheet.filterOf(Warm.glassBlur * _scale, bounds: area))
        ..drawColor(widget.barrier, BlendMode.srcOver)
        ..drawColor(Warm.glassScrim, BlendMode.srcOver);
      picture = recorder.endRecording();
      return picture.toImageSync(small.width, small.height);
    } catch (_) {
      return null;
    } finally {
      small?.dispose();
      picture?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final still = _still;
    return ClipRRect(
      borderRadius: widget.radius,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // The sheet ends where the screen does, so the picture lines up
          if (still != null && MediaQuery.sizeOf(context) == _screen)
            Positioned(
              left: 0,
              bottom: 0,
              width: _screen.width,
              height: _screen.height,
              child: RepaintBoundary(
                child: RawImage(
                    image: still,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.low),
              ),
            )
          else
            Positioned.fill(
              child: Fx.noBlur
                  ? const ColoredBox(color: Warm.glassScrim)
                  : BackdropFilter(
                      filter: GlassSheet.filter,
                      child: const ColoredBox(color: Warm.glassScrim),
                    ),
            ),
          widget.child,
        ],
      ),
    );
  }
}
