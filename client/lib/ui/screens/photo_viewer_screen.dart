import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/comments_panel.dart';
import 'package:miuchio/ui/album/delete_photos_panel.dart';
import 'package:miuchio/ui/album/peek_dock.dart' show PhotoAction;
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/album/photo_talk.dart';
import 'package:miuchio/ui/album/photo_times.dart';
import 'package:miuchio/ui/album/talk_copy.dart';
import 'package:miuchio/ui/album/talk_sheet.dart';
import 'package:miuchio/ui/widgets/encrypted_image.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

// The album shows through only while a pull is under way, so the rest of the
// time it is not painted, and a pull that closes fades the viewer out instead
// of sliding it away
class PhotoViewerRoute<T> extends MaterialPageRoute<T> {
  PhotoViewerRoute({required super.builder});

  static const _fadeOut = Duration(milliseconds: 200);

  bool _fade = false;

  void _reveal(bool on) {
    if (overlayEntries.isNotEmpty) overlayEntries.first.opaque = !on;
  }

  void _closeByPull() {
    _fade = true;
    controller?.reverseDuration = _fadeOut;
    navigator?.pop();
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      _fade
          ? FadeTransition(opacity: animation, child: child)
          : super
              .buildTransitions(context, animation, secondaryAnimation, child);
}

class PhotoViewerScreen extends StatefulWidget {
  final List<MediaRecord> records;
  final int initialIndex;
  final MediaCacheManager cache;
  final String? Function(String token) nameOf;
  final Widget Function(String token, double size) faceOf;
  final bool Function(MediaRecord record) isMine;
  final PhotoAction Function(MediaRecord record) actionFor;
  // The page goes at once, false brings it back
  final Future<bool> Function(MediaRecord record) onDelete;
  final Future<void> Function(MediaRecord record)? onAsk;
  final Widget Function(MediaRecord record, int cacheWidth)? imageBuilder;
  final String albumTitle;
  // Opened from the peek's Details: the details come up over the photo
  final bool startDetails;
  // Null where the album has no hearts and comments
  final PhotoTalk? talk;
  final bool startComments;
  final bool Function(MediaRecord record)? hasLeft;
  // The exact time a photo was added, null when only the day is known
  final Future<DateTime?> Function(MediaRecord record)? timeOf;

  const PhotoViewerScreen({
    super.key,
    required this.records,
    required this.initialIndex,
    required this.albumTitle,
    this.startDetails = false,
    this.talk,
    this.startComments = false,
    this.hasLeft,
    this.timeOf,
    required this.cache,
    required this.nameOf,
    required this.faceOf,
    required this.isMine,
    required this.actionFor,
    required this.onDelete,
    this.onAsk,
    this.imageBuilder,
  });

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen>
    with SingleTickerProviderStateMixin {
  static const _swipe = 70.0;
  static const _flick = 520.0;
  // Pull down past this, or flick, to put the photo back
  static const _pullClose = 110.0;
  static const _pullFlick = 600.0;
  static const _pullFade = 420.0;
  // How far the photo makes way for its notes, as a share of the screen
  static const _notesLift = 0.22;

  late final List<MediaRecord> _records = [...widget.records];
  late final PageController _pages =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  late bool _openComments = widget.startComments;
  late final TalkThreads? _threads = switch (widget.talk) {
    final talk? => TalkThreads(talk.interactions),
    _ => null,
  };
  late final PhotoTimes _times = PhotoTimes(widget.timeOf);
  TalkSheet? _sheet;
  // How far up the notes are. The photo and the controls move with them, and
  // the page never rebuilds for it
  final ProxyAnimation _rise = ProxyAnimation(kAlwaysDismissedAnimation);
  late final Animation<Offset> _lift = _rise.drive(
      Tween(begin: Offset.zero, end: const Offset(0, -_notesLift)));
  late final Animation<double> _clear = _rise.drive(Tween(begin: 1.0, end: 0.0)
      .chain(CurveTween(curve: const Interval(0, 0.5))));
  // Shown on open, a tap leaves the photo alone on the screen
  bool _chrome = true;
  bool _zoomed = false;
  // A second finger means a pinch, so paging and swipes stand down until the
  // fingers lift and the zoom gets the gesture from the first touch
  int _fingers = 0;
  String? _lastDeleted;
  // Photos that have painted, nobody reacts to one they have not seen
  final Set<String> _painted = {};
  double _dragY = 0;
  // The photo follows a downward drag, so only the pull repaints, not the page
  final ValueNotifier<double> _pull = ValueNotifier(0);
  bool _pulling = false;
  late final AnimationController _settle;
  double _settleFrom = 0;

  MediaRecord get _current => _records[_index];

  @override
  void initState() {
    super.initState();
    _near.forEach(_times.load);
    if (widget.startDetails) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _details();
      });
    }
    _settle = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 320))
      ..addListener(() => _pull.value =
          _settleFrom * (1 - Warm.easeOut.transform(_settle.value)));
  }

  PhotoViewerRoute<dynamic>? get _route {
    final route = ModalRoute.of(context);
    return route is PhotoViewerRoute ? route : null;
  }

  @override
  void dispose() {
    _sheet?.drop();
    _threads?.dispose();
    _times.dispose();
    _settle.dispose();
    _pull.dispose();
    _pages.dispose();
    super.dispose();
  }

  String? _nameOf(MediaRecord r) => widget.isMine(r)
      ? AlbumCopy.you
      : widget.hasLeft?.call(r) ?? false
          ? TalkCopy.formerMember
          : widget.nameOf(r.uploaderToken);

  void _paint(MediaRecord r) {
    if (!mounted || !_painted.add(r.id)) return;
    setState(() {});
    if (r.id != _current.id) return;
    _keepNear();
    if (_openComments) _notes()?.show();
  }

  bool _shows(MediaRecord r) =>
      widget.imageBuilder != null || _painted.contains(r.id);

  List<MediaRecord> get _near => [
        for (var i = _index - 1; i <= _index + 1; i++)
          if (i >= 0 && i < _records.length) _records[i],
      ];

  void _keepNear() {
    _threads?.keep(_near);
    _near.forEach(_times.load);
  }

  // Null while they are up already or the photo has not shown yet
  TalkSheet? _notes() {
    final talk = widget.talk;
    final threads = _threads;
    if (talk == null ||
        threads == null ||
        _sheet != null ||
        !_shows(_current)) {
      return null;
    }
    _openComments = false;
    final thread = threads.of(_current);
    unawaited(thread.refresh());
    final sheet = _sheet = commentsSheet(context, thread: thread, talk: talk);
    _rise.parent = sheet.at;
    unawaited(sheet.closed.then((_) {
      if (!mounted) return;
      _sheet = null;
      _rise.parent = kAlwaysDismissedAnimation;
    }));
    return sheet;
  }

  void _onHold() {
    if (!_held && !_pulling) _notes()?.show();
  }

  Future<void> _details() {
    final record = _current;
    final ask = widget.onAsk;
    final mine = widget.isMine(record);
    return showPhotoDetails(
      context,
      record: record,
      face: widget.faceOf(record.uploaderToken, 40),
      name: _nameOf(record),
      mine: mine,
      album: widget.albumTitle,
      position: AlbumCopy.position(_index + 1, _records.length),
      times: _times,
      onAsk: ask == null || widget.actionFor(record) != PhotoAction.ask
          ? null
          : () => ask(record),
    );
  }

  bool get _held => _zoomed || _fingers > 1;

  void _touch(int by) {
    final was = _fingers > 1;
    _fingers = (_fingers + by).clamp(0, 10);
    if (was == _fingers > 1) return;
    // A pinch takes the gesture from a pull, which would otherwise stay put
    if (_fingers > 1 && _pulling) {
      _dragY = 0;
      _putBack();
    }
    setState(() {});
  }

  // A drag during a settle carries on from where the photo is
  void _onVerticalStart(DragStartDetails _) {
    _settle.stop();
    _dragY = _pull.value;
  }

  void _onVerticalUpdate(DragUpdateDetails d) {
    _dragY += d.delta.dy;
    if (!_pulling && _dragY > 0) {
      _settle.stop();
      _route?._reveal(true);
      setState(() => _pulling = true);
    }
    if (_pulling) _pull.value = _dragY.clamp(0.0, double.infinity);
  }

  void _onVerticalEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final dy = _dragY;
    _dragY = 0;
    if (_pulling && (dy > _pullClose || v > _pullFlick)) {
      final route = _route;
      route == null ? Navigator.of(context).maybePop() : route._closeByPull();
      return;
    }
    if (_pulling) _putBack();
    if (dy < -_swipe || v < -_flick) _details();
  }

  void _putBack() {
    _settleFrom = _pull.value;
    _settle.forward(from: 0).whenComplete(() {
      if (!mounted || _pull.value > 0) return;
      _route?._reveal(false);
      setState(() => _pulling = false);
    });
  }

  Future<void> _delete() async {
    // Chosen before the sheet opens, a restore underneath can move _current
    final record = _current;
    if (!await askDeletePhotos(context,
            album: widget.albumTitle,
            photos: [record],
            others: widget.isMine(record) ? 0 : 1) ||
        !mounted) {
      return;
    }
    _lastDeleted = record.id;
    final gone = widget.onDelete(record);
    setState(() {
      _records.removeWhere((r) => r.id == record.id);
      if (_index > _records.length - 1) _index = _records.length - 1;
    });
    if (_records.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    _keepNear();
    if (_pages.hasClients) _pages.jumpToPage(_index);
    // A closing viewer leaves the restore to the grid
    if (await gone || !mounted || _records.isEmpty) return;
    _restore(record);
  }

  // Back in album order, which survives other deletes in between. The latest
  // delete shows again if the user is still on the page that replaced it
  void _restore(MediaRecord record) {
    final order = {
      for (var i = 0; i < widget.records.length; i++) widget.records[i].id: i
    };
    final rank = order[record.id] ?? widget.records.length;
    var at = _records.indexWhere((r) => (order[r.id] ?? 0) > rank);
    if (at < 0) at = _records.length;
    final show = at == _index && _lastDeleted == record.id;
    setState(() {
      _records.insert(at, record);
      if (at < _index || (at == _index && !show)) _index++;
    });
    _keepNear();
    if (_pages.hasClients) _pages.jumpToPage(_index);
  }

  @override
  Widget build(BuildContext context) {
    // Bound decoded image memory by the display resolution
    final cap = (MediaQuery.sizeOf(context).longestSide *
            MediaQuery.devicePixelRatioOf(context))
        .round();
    if (_records.isEmpty) {
      return const Scaffold(backgroundColor: Colors.black);
    }
    final record = _current;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      // The photo stays put under the keyboard of its notes
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        // The default theme uses dark status bar icons
        systemOverlayStyle: Warm.overlayOnPeek,
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _pull,
            builder: (_, pull, __) => ColoredBox(
              color: Colors.black
                  .withValues(alpha: (1 - pull / _pullFade).clamp(0.15, 1.0)),
            ),
          ),
          Listener(
            onPointerDown: (_) => _touch(1),
            onPointerUp: (_) => _touch(-1),
            onPointerCancel: (_) => _touch(-1),
            child: GestureDetector(
              onVerticalDragStart: _held ? null : _onVerticalStart,
              onVerticalDragUpdate: _held ? null : _onVerticalUpdate,
              onVerticalDragEnd: _held ? null : _onVerticalEnd,
              child: ValueListenableBuilder<double>(
                valueListenable: _pull,
                builder: (_, pull, child) => Transform.translate(
                  offset: Offset(0, pull),
                  child: Transform.scale(
                    scale: 1 - pull.clamp(0.0, _pullFade) / 1400,
                    child: child,
                  ),
                ),
                child: SlideTransition(
                  position: _lift,
                  child: PageView.builder(
                    key: const Key('photo-viewer-pages'),
                    controller: _pages,
                    // Let zoomed and pinched photos pan without changing pages
                    physics: _held
                        ? const NeverScrollableScrollPhysics()
                        : const PageScrollPhysics(),
                    itemCount: _records.length,
                    onPageChanged: (i) => setState(() {
                      _index = i;
                      _zoomed = false;
                      _openComments = false;
                      _keepNear();
                    }),
                    itemBuilder: (context, i) => _ZoomPage(
                      key: ValueKey(_records[i].id),
                      onTap: () => setState(() => _chrome = !_chrome),
                      onHold: _onHold,
                      onZoom: (zoomed) {
                        if (zoomed == _zoomed) return;
                        setState(() {
                          _zoomed = zoomed;
                          if (zoomed) _chrome = false;
                        });
                      },
                      child: widget.imageBuilder?.call(_records[i], cap) ??
                          _FullPhoto(
                            record: _records[i],
                            cache: widget.cache,
                            cacheWidth: cap,
                            onPaint: _paint,
                          ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          FadeTransition(
            opacity: _clear,
            child: _Chrome(
              visible: _chrome && !_pulling,
              top: _TopBar(
                face: widget.faceOf(record.uploaderToken, 32),
                name: _nameOf(record) ?? AlbumCopy.unknownMember,
                record: record,
                times: _times,
                position: '${_index + 1} / ${_records.length}',
              ),
              bottom: _BottomBar(
                strip: _records.length < 2
                    ? null
                    : _Strip(
                        records: _records,
                        index: _index,
                        cache: widget.cache,
                        onPick: (i) => _pages.jumpToPage(i),
                      ),
                talk: switch (widget.talk) {
                  final talk? => PhotoTalkRow(
                      thread: _threads!.of(record),
                      talk: talk,
                      shown: _shows(record),
                      onNotes: () => _notes()?.show(),
                      onLift: () => _notes()?..lift(),
                    ),
                  _ => null,
                },
                canDelete: widget.actionFor(record) == PhotoAction.delete,
                onDetails: _details,
                onDelete: _delete,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullPhoto extends StatefulWidget {
  final MediaRecord record;
  final MediaCacheManager cache;
  final int cacheWidth;
  final ValueChanged<MediaRecord> onPaint;

  const _FullPhoto({
    required this.record,
    required this.cache,
    required this.cacheWidth,
    required this.onPaint,
  });

  @override
  State<_FullPhoto> createState() => _FullPhotoState();
}

class _FullPhotoState extends State<_FullPhoto> {
  bool _ready = false;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.record.hasThumb)
          EncryptedThumbnail(
            record: widget.record,
            cache: widget.cache,
            fit: BoxFit.contain,
            onFirstFrame: () => widget.onPaint(widget.record),
          ),
        AnimatedOpacity(
          opacity: _ready || !widget.record.hasThumb ? 1 : 0,
          duration: const Duration(milliseconds: 140),
          curve: Warm.easeOut,
          child: EncryptedImage(
            record: widget.record,
            cache: widget.cache,
            fit: BoxFit.contain,
            cacheWidth: widget.cacheWidth,
            onFirstFrame: () {
              if (mounted) setState(() => _ready = true);
              widget.onPaint(widget.record);
            },
          ),
        ),
      ],
    );
  }
}

class _ZoomPage extends StatefulWidget {
  final VoidCallback onTap;
  final VoidCallback onHold;
  final ValueChanged<bool> onZoom;
  final Widget child;

  const _ZoomPage({
    super.key,
    required this.onTap,
    required this.onHold,
    required this.onZoom,
    required this.child,
  });

  @override
  State<_ZoomPage> createState() => _ZoomPageState();
}

class _ZoomPageState extends State<_ZoomPage>
    with SingleTickerProviderStateMixin {
  static const _doubleTapScale = 2.5;

  final TransformationController _zoom = TransformationController();
  late final AnimationController _anim;
  late final CurvedAnimation _curve;
  Matrix4Tween? _tween;
  Offset _tapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        final tween = _tween;
        if (tween != null) _zoom.value = tween.evaluate(_curve);
      });
    _curve = CurvedAnimation(parent: _anim, curve: Warm.easeOut);
  }

  bool get _isZoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;

  @override
  void dispose() {
    _curve.dispose();
    _anim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _animateTo(Matrix4 target) {
    _tween = Matrix4Tween(begin: _zoom.value, end: target);
    _anim.forward(from: 0).whenComplete(() => widget.onZoom(_isZoomed));
  }

  void _onDoubleTap() {
    if (_isZoomed) {
      _animateTo(Matrix4.identity());
      return;
    }
    // Anchor the zoom at the tapped point
    const s = _doubleTapScale;
    _animateTo(Matrix4.identity()
      ..translateByDouble(-_tapAt.dx * (s - 1), -_tapAt.dy * (s - 1), 0, 1)
      ..scaleByDouble(s, s, 1, 1));
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 450)),
          (r) => r.onLongPress = widget.onHold,
        ),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTapDown: (d) => _tapAt = d.localPosition,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _zoom,
          minScale: 1,
          maxScale: 4,
          onInteractionEnd: (_) => widget.onZoom(_isZoomed),
          child: SizedBox.expand(child: widget.child),
        ),
      ),
    );
  }
}

class _Chrome extends StatelessWidget {
  final bool visible;
  final Widget top;
  final Widget bottom;

  const _Chrome({
    required this.visible,
    required this.top,
    required this.bottom,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        key: const Key('photo-viewer-chrome'),
        opacity: visible ? 1 : 0,
        duration: Warm.quick,
        curve: Warm.easeOut,
        child: Column(
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x99000000), Color(0x00000000)],
                ),
              ),
              child: SafeArea(bottom: false, child: top),
            ),
            const Spacer(),
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0x99000000), Color(0x00000000)],
                ),
              ),
              child: SafeArea(top: false, child: bottom),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final Widget face;
  final String name;
  final MediaRecord record;
  final PhotoTimes times;
  final String position;

  const _TopBar({
    required this.face,
    required this.name,
    required this.record,
    required this.times,
    required this.position,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 18, 22),
      child: Row(
        children: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          ),
          face,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                ListenableBuilder(
                  listenable: times,
                  builder: (context, _) => Text(
                    times.line(context, record),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, color: Color(0xB3FFFFFF)),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Warm.glassFill,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Warm.glassHairline),
            ),
            child: Text(
              position,
              key: const Key('photo-viewer-position'),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xD9FFFFFF),
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final Widget? strip;
  final Widget? talk;
  final bool canDelete;
  final VoidCallback onDetails;
  final VoidCallback onDelete;

  const _BottomBar({
    required this.strip,
    required this.talk,
    required this.canDelete,
    required this.onDetails,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 28, 0, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (strip != null) ...[strip!, const SizedBox(height: 18)],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: talk == null
                      ? null
                      : FittedBox(fit: BoxFit.scaleDown, child: talk),
                ),
              ),
              _BarIcon(
                key: const Key('photo-viewer-details'),
                label: AlbumCopy.details,
                icon: Icons.info_outline_rounded,
                color: Warm.talkInk,
                onTap: onDetails,
              ),
              if (canDelete)
                _BarIcon(
                  key: const Key('photo-peek-delete'),
                  label: AlbumCopy.delete,
                  icon: Icons.delete_outline_rounded,
                  color: const Color(0x9EFFFFFF),
                  ground: const Color(0x14FFFFFF),
                  onTap: onDelete,
                ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _BarIcon extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final Color ground;
  final VoidCallback onTap;

  const _BarIcon({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    this.ground = Colors.transparent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: PressableScale(
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: ground, shape: BoxShape.circle),
            child: Icon(icon, size: 21, color: color),
          ),
        ),
      );
}

// Every photo of the album as a small frame, the current one lifted and
// centred, from the same on-device thumbnails as the grid
class _Strip extends StatefulWidget {
  final List<MediaRecord> records;
  final int index;
  final MediaCacheManager cache;
  final ValueChanged<int> onPick;

  const _Strip({
    required this.records,
    required this.index,
    required this.cache,
    required this.onPick,
  });

  static const double _w = 34;
  static const double _h = 46;
  static const double _step = _w + 3;

  @override
  State<_Strip> createState() => _StripState();
}

class _StripState extends State<_Strip> {
  late final ScrollController _scroll =
      ScrollController(initialScrollOffset: widget.index * _Strip._step);

  @override
  void didUpdateWidget(_Strip old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && _scroll.hasClients) {
      _scroll.animateTo(widget.index * _Strip._step,
          duration: Warm.quick, curve: Warm.easeOut);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('photo-viewer-strip'),
      height: _Strip._h + 6,
      child: LayoutBuilder(
        // Side room lets the first and last frames reach the centre
        builder: (context, box) => ListView.builder(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding:
              EdgeInsets.symmetric(horizontal: (box.maxWidth - _Strip._w) / 2),
          itemExtent: _Strip._step,
          itemCount: widget.records.length,
          itemBuilder: (context, i) {
            final on = i == widget.index;
            final r = widget.records[i];
            return Center(
              child: GestureDetector(
                onTap: () => widget.onPick(i),
                child: AnimatedContainer(
                  duration: Warm.quick,
                  curve: Warm.easeOut,
                  width: _Strip._w,
                  height: on ? _Strip._h + 6 : _Strip._h,
                  decoration: BoxDecoration(
                    color: const Color(0x26FFFFFF),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: on ? Colors.white : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: AnimatedOpacity(
                      opacity: on ? 1 : 0.55,
                      duration: Warm.quick,
                      child: r.hasThumb
                          ? EncryptedThumbnail(record: r, cache: widget.cache)
                          : const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
