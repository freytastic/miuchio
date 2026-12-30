import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/blur_scrim.dart';
import 'package:miuchio/ui/widgets/peek_route.dart';

import 'album_copy.dart';
import 'delete_photos_panel.dart';
import 'hearts_panel.dart';
import 'peek_dock.dart';
import 'photo_heart.dart';
import 'photo_sheets.dart';
import 'photo_talk.dart';
import 'talk_copy.dart';

typedef PeekFullImageBuilder = Widget Function(
  BuildContext context,
  int cacheWidth,
  int cacheHeight,
  VoidCallback onReady,
);

// What the full screen viewer comes up with
enum PeekOpen { photo, details, notes }

class PhotoPeek extends StatefulWidget {
  final MediaRecord record;
  final Animation<double> entry;
  final String? uploaderName;
  final Widget? uploaderFace;
  final PhotoAction action;
  // False when the owner deletes someone else's photo
  final bool mine;
  final Future<void> Function() onDelete;
  final String albumTitle;
  // Null where the album has no hearts and comments
  final PhotoTalk? talk;
  final ValueChanged<PeekOpen> onOpen;
  // True once the owner was asked, which closes the peek
  final Future<bool> Function() onAsk;
  final double aspectRatio;
  final WidgetBuilder previewBuilder;
  final PeekFullImageBuilder fullImageBuilder;
  final DateTime Function()? now;

  const PhotoPeek({
    super.key,
    required this.record,
    required this.uploaderName,
    required this.action,
    this.mine = true,
    required this.onDelete,
    required this.albumTitle,
    this.talk,
    required this.onOpen,
    required this.onAsk,
    required this.aspectRatio,
    required this.previewBuilder,
    required this.fullImageBuilder,
    this.uploaderFace,
    this.entry = kAlwaysCompleteAnimation,
    this.now,
  });

  static Future<void> show(
    BuildContext context, {
    required MediaRecord record,
    required String? uploaderName,
    Widget? uploaderFace,
    required PhotoAction action,
    bool mine = true,
    required Future<void> Function() onDelete,
    required String albumTitle,
    PhotoTalk? talk,
    required ValueChanged<PeekOpen> onOpen,
    required Future<bool> Function() onAsk,
    required double aspectRatio,
    required WidgetBuilder previewBuilder,
    required PeekFullImageBuilder fullImageBuilder,
  }) =>
      Navigator.of(context, rootNavigator: true).push(PeekRoute<void>(
        transitionDuration: Warm.quick,
        reverseTransitionDuration: Warm.quick,
        builder: (_, a, __) => PhotoPeek(
          record: record,
          uploaderName: uploaderName,
          uploaderFace: uploaderFace,
          action: action,
          mine: mine,
          onDelete: onDelete,
          albumTitle: albumTitle,
          talk: talk,
          onOpen: onOpen,
          onAsk: onAsk,
          aspectRatio: aspectRatio,
          previewBuilder: previewBuilder,
          fullImageBuilder: fullImageBuilder,
          entry: a,
        ),
      ));

  @override
  State<PhotoPeek> createState() => _PhotoPeekState();
}

class _PhotoPeekState extends State<PhotoPeek>
    with TickerProviderStateMixin, HeartTap {
  static const _photoSpring = SpringDescription(
    mass: 1.1,
    stiffness: 90,
    damping: 20,
  );
  static const _controlSpring = SpringDescription(
    mass: 1,
    stiffness: 320,
    damping: 26,
  );

  late final Animation<double> _entry = CurvedAnimation(
    parent: widget.entry,
    curve: Warm.easeOut,
    reverseCurve: Warm.easeOut,
  );
  late final AnimationController _photo = AnimationController.unbounded(
    vsync: this,
  )..animateWith(SpringSimulation(_photoSpring, 0, 1, 0));
  late final AnimationController _sharpen = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..forward();
  late final Animation<double> _sharp = CurvedAnimation(
    parent: _sharpen,
    curve: Curves.easeOut,
  );
  late final AnimationController _caption = AnimationController(
    vsync: this,
    duration: Warm.quick,
  );
  late final AnimationController _controls = AnimationController.unbounded(
    vsync: this,
  );
  late final Timer _captionDelay;
  late final Timer _controlsDelay;
  late final PhotoThread? _thread =
      widget.talk?.interactions.thread(widget.record);
  // Why a heart did not go through
  String? _said;
  Timer? _saidFor;

  @override
  void initState() {
    super.initState();
    _thread?.addListener(_hear);
    _captionDelay = Timer(
      const Duration(milliseconds: 60),
      () => _caption.forward(),
    );
    _controlsDelay = Timer(
      const Duration(milliseconds: 40),
      () => _controls.animateWith(SpringSimulation(_controlSpring, 0, 1, 0)),
    );
  }

  @override
  void dispose() {
    _thread?.removeListener(_hear);
    _thread?.dispose();
    _saidFor?.cancel();
    _captionDelay.cancel();
    _controlsDelay.cancel();
    (_entry as CurvedAnimation).dispose();
    (_sharp as CurvedAnimation).dispose();
    _photo.dispose();
    _sharpen.dispose();
    _caption.dispose();
    _controls.dispose();
    super.dispose();
  }

  Future<void> _confirmDelete() async {
    if (await askDeletePhotos(context,
        album: widget.albumTitle,
        photos: [widget.record],
        others: widget.mine ? 0 : 1)) {
      await widget.onDelete();
    }
  }

  // The peek makes way for the full screen viewer
  void _open(PeekOpen what) {
    Navigator.of(context).pop();
    widget.onOpen(what);
  }

  void _hear() => hearRefusal(_thread!);

  @override
  void say(String text) {
    _saidFor?.cancel();
    setState(() => _said = text);
    _saidFor =
        Timer(const Duration(seconds: 4), () => setState(() => _said = null));
  }

  Future<void> _hearts() async {
    await showHearts(context, thread: _thread!, talk: widget.talk!);
    if (mounted) _hear();
  }

  Future<void> _ask() async {
    if (await widget.onAsk() && mounted) Navigator.of(context).pop();
  }

  void _keepOpen() {}

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnPeek,
      child: Stack(
        fit: StackFit.expand,
        children: [
          BlurScrim(
            progress: _entry,
            color: Warm.peekScrim,
            onTap: () => Navigator.of(context).maybePop(),
          ),
          Material(
            type: MaterialType.transparency,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => Navigator.of(context).maybePop(),
              child: FadeTransition(
                opacity: _entry,
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final ratio =
                          widget.aspectRatio > 0 ? widget.aspectRatio : 1.0;
                      final maxWidth = math.max(0.0, bounds.maxWidth - 44);
                      final photoWidth = math.min(
                        maxWidth,
                        MediaQuery.sizeOf(context).height * 0.44 * ratio,
                      );
                      final photoHeight = photoWidth / ratio;
                      final dpr = MediaQuery.devicePixelRatioOf(context);
                      final cacheWidth = math.max(1, (photoWidth * dpr).ceil());
                      final cacheHeight =
                          math.max(1, (photoHeight * dpr).ceil());

                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 26, 22, 26),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: math.max(0, bounds.maxHeight - 52),
                          ),
                          child: GestureDetector(
                            onTap: _keepOpen,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  key: const Key('photo-peek-frame'),
                                  width: photoWidth,
                                  height: photoHeight,
                                  child: Semantics(
                                    button: true,
                                    label: TalkCopy.openPhoto,
                                    child: GestureDetector(
                                      onTap: () => _open(PeekOpen.photo),
                                      child: _Photo(
                                        sharpen: _sharp,
                                        settle: _photo,
                                        child: _PeekImage(
                                          previewBuilder: widget.previewBuilder,
                                          fullImageBuilder:
                                              widget.fullImageBuilder,
                                          cacheWidth: cacheWidth,
                                          cacheHeight: cacheHeight,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _Rise(
                                  at: _caption,
                                  from: 6,
                                  child: _Caption(
                                    face: widget.uploaderFace,
                                    uploader: widget.uploaderName,
                                    createdAt: widget.record.createdAt,
                                    now: widget.now,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _Rise(
                                  at: _controls,
                                  from: 10,
                                  scaleFrom: 0.96,
                                  child: PeekDock(
                                    action: widget.action,
                                    thread: _thread,
                                    onHeart: () =>
                                        unawaited(tapHeart(_thread!)),
                                    onHearts: () => unawaited(_hearts()),
                                    onNotes: () => _open(PeekOpen.notes),
                                    onDetails: () => _open(PeekOpen.details),
                                    onDelete: _confirmDelete,
                                    onAsk: _ask,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 16,
            left: 22,
            right: 22,
            child: IgnorePointer(
              child: AnimatedSwitcher(
                duration: Warm.quick,
                child: _said == null
                    ? const SizedBox.shrink()
                    : _Said(_said!, key: ValueKey(_said)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Said extends StatelessWidget {
  final String text;

  const _Said(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Material(
          color: const Color(0xE62A2622),
          borderRadius: BorderRadius.circular(18),
          child: Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(text,
                  textAlign: TextAlign.center,
                  style: Warm.trayLabel
                      .copyWith(fontSize: 12.5, color: Colors.white)),
            ),
          ),
        ),
      );
}

// Says that a tap on the photo opens it
class _OpenMark extends StatelessWidget {
  const _OpenMark();

  @override
  Widget build(BuildContext context) => const Positioned(
        top: 8,
        right: 8,
        child: ExcludeSemantics(
          child: SizedBox.square(
            dimension: 26,
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: Color(0x801C1917), shape: BoxShape.circle),
              child: Icon(Icons.arrow_outward_rounded,
                  size: 17, color: Colors.white),
            ),
          ),
        ),
      );
}

class _Rise extends StatelessWidget {
  final Animation<double> at;
  final double from;
  final double scaleFrom;
  final Widget child;

  const _Rise({
    required this.at,
    required this.from,
    required this.child,
    this.scaleFrom = 1,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: at,
      builder: (context, inner) {
        final t = at.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, from * (1 - t)),
            child: scaleFrom == 1
                ? inner
                : Transform.scale(
                    scale: scaleFrom + (1 - scaleFrom) * t, child: inner),
          ),
        );
      },
      child: child,
    );
  }
}

class _Photo extends StatelessWidget {
  final Animation<double> sharpen;
  final Animation<double> settle;
  final Widget child;

  const _Photo({
    required this.sharpen,
    required this.settle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([sharpen, settle]),
      builder: (context, inner) {
        final t = settle.value;
        final blur = 14 * (1 - sharpen.value);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: 0.9 + 0.1 * t,
            child: blur < 0.05
                ? inner
                : ImageFiltered(
                    imageFilter:
                        ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                    child: inner,
                  ),
          ),
        );
      },
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Warm.wellEmpty,
            borderRadius: BorderRadius.circular(9),
            boxShadow: const [
              BoxShadow(
                color: Color(0x38000000),
                offset: Offset(0, 2),
                blurRadius: 6,
              ),
              BoxShadow(
                color: Color(0x57000000),
                offset: Offset(0, 18),
                blurRadius: 50,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _PeekImage extends StatefulWidget {
  final WidgetBuilder previewBuilder;
  final PeekFullImageBuilder fullImageBuilder;
  final int cacheWidth;
  final int cacheHeight;

  const _PeekImage({
    required this.previewBuilder,
    required this.fullImageBuilder,
    required this.cacheWidth,
    required this.cacheHeight,
  });

  @override
  State<_PeekImage> createState() => _PeekImageState();
}

class _PeekImageState extends State<_PeekImage> {
  bool _fullReady = false;

  void _showFull() {
    if (!_fullReady && mounted) setState(() => _fullReady = true);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.previewBuilder(context),
        AnimatedOpacity(
          key: const Key('photo-peek-full'),
          opacity: _fullReady ? 1 : 0,
          duration: const Duration(milliseconds: 140),
          curve: Warm.easeOut,
          child: widget.fullImageBuilder(
            context,
            widget.cacheWidth,
            widget.cacheHeight,
            _showFull,
          ),
        ),
        const _OpenMark(),
      ],
    );
  }
}

class _Caption extends StatelessWidget {
  final Widget? face;
  final String? uploader;
  final DateTime createdAt;
  final DateTime Function()? now;

  const _Caption({
    this.face,
    required this.uploader,
    required this.createdAt,
    this.now,
  });

  @override
  Widget build(BuildContext context) {
    final when = formatWhen(createdAt, now: now?.call());
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (face != null) ...[
          SizedBox(key: const Key('photo-peek-face'), child: face),
          const SizedBox(width: 7),
        ],
        Text(
          uploader ?? AlbumCopy.unknownMember,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: Color(0xF0FFFFFF),
          ),
        ),
        const _CaptionDot(),
        Text(
          when,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: Color(0xA8FFFFFF),
          ),
        ),
      ],
    );
  }

  static String formatWhen(DateTime at, {DateTime? now}) =>
      formatPhotoDay(at, now: now);
}

class _CaptionDot extends StatelessWidget {
  const _CaptionDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 2.5,
      height: 2.5,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: Color(0x57FFFFFF),
        shape: BoxShape.circle,
      ),
    );
  }
}
