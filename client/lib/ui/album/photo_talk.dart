import 'dart:async';

import 'package:flutter/material.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';

import 'hearts_panel.dart';
import 'photo_heart.dart';
import 'talk_copy.dart';
import 'talk_sheet.dart';

// What the viewer and the peek need from the album to show hearts and comments
class PhotoTalk {
  final Interactions interactions;
  final String albumTitle;
  final bool Function() isOwner;
  final bool Function(ThreadItem item) hasLeft;
  // Null when nobody can be named, someone who left included
  final String? Function(ThreadItem item) knownName;
  final String Function(ThreadItem item) nameOf;
  final Widget Function(ThreadItem item, double size) faceOf;
  final Widget Function(double size) myFace;

  const PhotoTalk({
    required this.interactions,
    required this.albumTitle,
    required this.isOwner,
    required this.hasLeft,
    required this.knownName,
    required this.nameOf,
    required this.faceOf,
    required this.myFace,
  });
}

// Your own first, then as they came
List<ThreadItem> heartsOf(PhotoThread thread) => [
      ...thread.hearts.where((h) => h.mine),
      ...thread.hearts.where((h) => !h.mine),
    ];

// The threads of the photo on screen and the ones beside it, so a page turn
// lands with its counts already there
class TalkThreads {
  final Interactions _interactions;
  final Map<(String, String?), PhotoThread> _open = {};

  TalkThreads(this._interactions);

  static (String, String?) _key(MediaRecord r) => (r.id, r.uploadId);

  PhotoThread of(MediaRecord record) =>
      _open[_key(record)] ??= _interactions.thread(record);

  void keep(Iterable<MediaRecord> near) {
    final keys = {for (final r in near) _key(r)};
    _open.removeWhere((key, thread) {
      if (keys.contains(key)) return false;
      thread.dispose();
      return true;
    });
    near.forEach(of);
  }

  void dispose() => keep(const []);
}

// Dims controls that cannot answer yet, late enough that a photo which is
// ready in a moment never flickers
class TalkWaiting extends StatelessWidget {
  final bool waiting;
  final Widget child;

  const TalkWaiting({super.key, required this.waiting, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: waiting ? 0.45 : 1),
        duration: waiting ? const Duration(milliseconds: 600) : Warm.quick,
        curve: waiting ? const Interval(0.6, 1) : Warm.easeOut,
        builder: (_, v, child) => Opacity(opacity: v, child: child),
        child: child,
      );
}

// The viewer's bottom row: the heart with its count, the notes, and on the
// other side what the viewer brings. It answers once the photo itself shows
class PhotoTalkRow extends StatefulWidget {
  final PhotoThread thread;
  final PhotoTalk talk;
  final bool shown;
  final VoidCallback onNotes;
  // The notes under a finger that starts to lift them, null when they cannot
  // open
  final TalkSheet? Function() onLift;

  const PhotoTalkRow({
    super.key,
    required this.thread,
    required this.talk,
    required this.shown,
    required this.onNotes,
    required this.onLift,
  });

  @override
  State<PhotoTalkRow> createState() => _PhotoTalkRowState();
}

class _PhotoTalkRowState extends State<PhotoTalkRow> with HeartTap {
  TalkSheet? _lifted;

  @override
  void initState() {
    super.initState();
    widget.thread.addListener(_changed);
  }

  @override
  void didUpdateWidget(PhotoTalkRow old) {
    super.didUpdateWidget(old);
    if (old.thread == widget.thread) return;
    old.thread.removeListener(_changed);
    widget.thread.addListener(_changed);
  }

  @override
  void dispose() {
    widget.thread.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    hearRefusal(widget.thread);
    setState(() {});
  }

  @override
  void say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _hearts() async {
    final thread = widget.thread;
    await showHearts(context, thread: thread, talk: widget.talk);
    if (mounted) hearRefusal(thread);
  }

  bool get _ready => widget.shown && widget.thread.canAct;

  void _lift(DragUpdateDetails d) {
    if (_lifted == null && d.delta.dy < 0 && _ready) _lifted = widget.onLift();
    _lifted?.moveBy(d.delta.dy);
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final ready = _ready;
    final hearts = thread.hearts.length;
    final notes = thread.comments.length;
    final open = ready ? widget.onNotes : null;
    return TalkWaiting(
      waiting: !ready,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        KeyedSubtree(
          key: ValueKey(thread.record.id),
          child: HeartButton(
            key: const Key('photo-heart'),
            on: thread.hearted,
            count: hearts,
            size: 24,
            padding: const EdgeInsets.all(10),
            onTap: ready ? () => unawaited(tapHeart(thread)) : null,
          ),
        ),
        if (hearts > 0)
          TalkTap(
            key: const Key('photo-heart-count'),
            label: '${TalkCopy.seeHearts}, ${TalkCopy.heartCount(hearts)}',
            onTap: _hearts,
            child: Container(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: const EdgeInsets.only(left: 1, right: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: Text('$hearts', style: Warm.talkBarCount),
              ),
            ),
          ),
        GestureDetector(
          excludeFromSemantics: true,
          onVerticalDragStart: (_) => _lifted = null,
          onVerticalDragUpdate: _lift,
          onVerticalDragEnd: (d) => _lifted?.release(d.primaryVelocity ?? 0),
          child: TalkTap(
            key: const Key('photo-comments'),
            label: '${TalkCopy.notesTitle}, $notes',
            press: true,
            onTap: open,
            child: Container(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const NotesGlyph(size: 18, color: Warm.talkInk),
                const SizedBox(width: 6),
                Text(
                    notes == 0
                        ? TalkCopy.notesTitle
                        : TalkCopy.noteCount(notes),
                    style: Warm.talkBar),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
