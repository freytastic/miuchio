import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:provider/provider.dart';

import 'hearts_panel.dart';
import 'photo_heart.dart';
import 'photo_talk.dart';
import 'talk_copy.dart';
import 'talk_removal.dart';
import 'talk_sheet.dart';

TalkSheet commentsSheet(BuildContext context,
        {required PhotoThread thread, required PhotoTalk talk}) =>
    TalkSheet(context, (_) => _CommentsPanel(thread: thread, talk: talk));

const _move = Duration(milliseconds: 220);

// A comment in the list, kept a moment longer when it was just deleted
class _Row {
  final ThreadItem item;
  bool fresh;
  final bool gone;

  _Row(this.item, {this.fresh = false, this.gone = false});
}

class _CommentsPanel extends StatefulWidget {
  final PhotoThread thread;
  final PhotoTalk talk;

  const _CommentsPanel({required this.thread, required this.talk});

  @override
  State<_CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends State<_CommentsPanel> with HeartTap {
  final TextEditingController _draft = TextEditingController();
  final ScrollController _scroll = _FromEnd();
  late List<_Row> _rows = [for (final c in widget.thread.comments) _Row(c)];
  // Your own note showing its Delete
  String? _picked;
  // The owner's Remove beside everyone else's
  bool _managing = false;
  String? _said;

  @override
  void initState() {
    super.initState();
    widget.thread.addListener(_changed);
    _takeBack();
  }

  @override
  void dispose() {
    widget.thread.removeListener(_changed);
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (widget.thread.closed) return closeTalkSheet(context);
    _takeBack();
    hearRefusal(widget.thread);
    final before = _rows.where((r) => !r.gone).length;
    _follow(widget.thread.comments);
    final now = widget.thread.comments;
    // Your own send comes into view, other people's never move you
    if (before == 0) {
      _toEnd(jump: true);
    } else if (now.length > before && now.last.mine) {
      _toEnd();
    }
    setState(() {});
  }

  void _follow(List<ThreadItem> now) {
    // Nothing lingers when the app hides the list or while it is catching up
    final still = !widget.thread.current ||
        _rows.isEmpty ||
        MediaQuery.disableAnimationsOf(context);
    final held = {for (final r in _rows) r.item.id: r};
    final ids = {for (final c in now) c.id};
    final next = [
      for (final c in now)
        _Row(c, fresh: !still && (held[c.id]?.fresh ?? true)),
    ];
    if (!still && _rows.any((r) => !ids.contains(r.item.id))) {
      var at = 0;
      for (final r in _rows) {
        if (ids.contains(r.item.id)) {
          at = next.indexWhere((n) => n.item.id == r.item.id, at) + 1;
        } else {
          next.insert(at++, _Row(r.item, gone: true));
        }
      }
    }
    _rows = next;
    if (!ids.contains(_picked)) _picked = null;
  }

  // A refused comment becomes the draft again, ahead of anything typed since
  void _takeBack() {
    final back = widget.thread.takeReturned();
    if (back == null) return;
    final typed = _draft.text;
    _draft.text = typed.trim().isEmpty ? back.$1 : '${back.$1}\n$typed';
    _said = TalkCopy.refused(back.$2);
  }

  void _toEnd({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (jump || MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end, duration: Warm.quick, curve: Warm.easeOut);
      }
    });
  }

  @override
  void say(String text) => setState(() => _said = text);

  void _refused(RefusalReason why) {
    if (mounted) say(TalkCopy.refused(why));
  }

  void _heart() {
    setState(() => _said = null);
    unawaited(tapHeart(widget.thread));
  }

  Future<void> _hearts() async {
    FocusScope.of(context).unfocus();
    await showHearts(context, thread: widget.thread, talk: widget.talk);
    if (mounted) hearRefusal(widget.thread);
  }

  void _send() {
    final text = draftText(_draft.text);
    _draft.clear();
    setState(() => _said = null);
    unawaited(widget.thread.send(text));
  }

  void _pick(String id) => setState(() => _picked = _picked == id ? null : id);

  void _delete(ThreadItem? comment, String id) {
    FocusScope.of(context).unfocus();
    setState(() {
      _picked = null;
      _said = null;
    });
    unawaited(comment == null
        ? removeUnavailable(context,
            thread: widget.thread, id: id, onRefused: _refused)
        : removeNote(context,
            thread: widget.thread,
            talk: widget.talk,
            note: comment,
            onRefused: _refused));
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final talk = widget.talk;
    final updating = context.select<AppState?, bool>(
        (s) => s?.rotationFor(thread.record.albumId) != null);
    final owner = talk.isOwner() && !thread.offline;
    final damaged = owner && thread.current ? thread.damaged : const <String>[];
    final canManage =
        owner && (damaged.isNotEmpty || _rows.any((r) => !r.item.mine));
    final managing = canManage && _managing;
    final hidden =
        thread.damaged.isNotEmpty || thread.waiting > 0 || thread.incomplete;
    final bare = _rows.isEmpty && damaged.isEmpty;
    final notices = {
      if (hidden) TalkCopy.unopened,
      if (thread.unverified > 0) TalkCopy.unverified,
      if (thread.offline && !(bare && !hidden))
        TalkCopy.offline
      else if (thread.failed && !(bare && !hidden))
        TalkCopy.stale
      else if (updating)
        TalkCopy.updatingKeys,
    };

    return _Frame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TalkSheetHead(
            title: TalkCopy.notesTitle,
            titleStyle: Warm.talkTitle,
            count: thread.comments.length,
            countStyle: Warm.talkTitleCount,
            closeColor: const Color(0xB3FFFFFF),
            closeLabel: TalkCopy.closeNotes,
            action: !canManage
                ? null
                : TalkManage(
                    key: const Key('notes-manage'),
                    on: managing,
                    onTap: () => setState(() => _managing = !managing),
                  ),
          ),
          _Summary(
            thread: thread,
            talk: talk,
            onHearts: _hearts,
            onHeart: thread.canAct ? _heart : null,
          ),
          Expanded(
            child: bare
                ? hidden || thread.unverified > 0
                    ? const SizedBox.shrink()
                    : _Empty(thread)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(24, 6, 24, 10),
                    itemCount: _rows.length + damaged.length,
                    itemBuilder: (_, i) => i < _rows.length
                        ? _comment(_rows[i], owner, managing)
                        : _unavailable(damaged[i - _rows.length], managing),
                  ),
          ),
          for (final n in notices) TalkNotice(n),
          if (_said case final said? when !notices.contains(said))
            TalkNotice(said, warn: true),
          _Composer(
            draft: _draft,
            face: talk.myFace(28),
            onSend: thread.canAct &&
                    !thread.offline &&
                    !updating &&
                    !thread.commentSending
                ? _send
                : null,
          ),
        ],
      ),
    );
  }

  Widget _comment(_Row row, bool owner, bool managing) {
    final c = row.item;
    final can = !row.gone && !c.sending && !widget.thread.offline;
    final own = can && c.mine;
    final name = widget.talk.nameOf(c);
    return _Coming(
      key: ValueKey(c.id),
      fresh: row.fresh,
      gone: row.gone,
      onEnd: () {
        row.fresh = false;
        if (row.gone && mounted) setState(() => _rows.remove(row));
      },
      child: _Note(
        face: widget.talk.faceOf(c, 30),
        name: name,
        time: c.uncertain
            ? TalkCopy.checking
            : c.sending
                ? TalkCopy.sending
                : TalkCopy.when(context, c.time),
        text: plainText(c.text),
        open: own ? _picked == c.id : can && managing,
        onTap: own ? () => _pick(c.id) : null,
        action: own
            ? TalkCopy.delete
            : can && owner
                ? TalkCopy.remove
                : null,
        actionLabel: own ? null : TalkCopy.removeNoteOf(name),
        onAction: () => _delete(c, c.id),
      ),
    );
  }

  Widget _unavailable(String id, bool managing) => _Note(
        key: ValueKey(id),
        face: const SizedBox.square(
          dimension: 30,
          child: DecoratedBox(
            decoration:
                BoxDecoration(color: Color(0x1AFFFFFF), shape: BoxShape.circle),
          ),
        ),
        name: TalkCopy.unavailableItem,
        open: managing,
        action: TalkCopy.remove,
        onAction: () => _delete(null, id),
      );
}

// Opens on the newest comment, found while the list is first laid out
class _FromEnd extends ScrollController {
  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics,
          ScrollContext context, ScrollPosition? oldPosition) =>
      _EndPosition(
          physics: physics, context: context, oldPosition: oldPosition);
}

class _EndPosition extends ScrollPositionWithSingleContext {
  // The end is a guess until what comes before it was measured
  int _tries;

  _EndPosition(
      {required super.physics, required super.context, super.oldPosition})
      : _tries = oldPosition == null ? 6 : 0;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (_tries > 0 && (pixels - maxScrollExtent).abs() > 0.5) {
      _tries--;
      correctPixels(maxScrollExtent);
      return false;
    }
    _tries = 0;
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

// Most of the screen, or what the keyboard leaves of it. The keyboard moves
// only this and never rebuilds what is inside
class _Frame extends StatelessWidget {
  final Widget child;

  const _Frame({required this.child});

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final keys = MediaQuery.viewInsetsOf(context).bottom;
    final top = MediaQuery.viewPaddingOf(context).top;
    return SizedBox(
      height: math.min(height * 0.62, height - top - keys) + keys,
      child: Padding(padding: EdgeInsets.only(bottom: keys), child: child),
    );
  }
}

// Who hearted the photo, and your own heart beside them
class _Summary extends StatelessWidget {
  final PhotoThread thread;
  final PhotoTalk talk;
  final VoidCallback onHearts;
  final VoidCallback? onHeart;

  const _Summary({
    required this.thread,
    required this.talk,
    required this.onHearts,
    required this.onHeart,
  });

  @override
  Widget build(BuildContext context) {
    final hearts = heartsOf(thread);
    return Padding(
        padding: const EdgeInsets.only(left: 24, right: 14, bottom: 6),
        child: Row(children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: hearts.isEmpty
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Text(TalkCopy.noHearts, style: Warm.talkWhoRest),
                    )
                  : _who(hearts),
            ),
          ),
          HeartButton(
            key: const Key('notes-heart'),
            on: thread.hearted,
            count: hearts.length,
            size: 23,
            color: Colors.white,
            padding: const EdgeInsets.all(10.5),
            onTap: onHeart,
          ),
        ]));
  }

  Widget _who(List<ThreadItem> hearts) => TalkTap(
        key: const Key('notes-hearts'),
        label: '${TalkCopy.seeHearts}, ${TalkCopy.heartCount(hearts.length)}',
        onTap: onHearts,
        child: Row(children: [
          _Stack([for (final h in hearts.take(3)) talk.faceOf(h, 24)]),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: TalkCopy.together(
                        [for (final h in hearts) talk.nameOf(h)]),
                    style: Warm.talkWho),
                TextSpan(
                    text: ' ${TalkCopy.heartedThis}', style: Warm.talkWhoRest),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
      );
}

// Up to three faces, each a little over the last
class _Stack extends StatelessWidget {
  final List<Widget> faces;

  const _Stack(this.faces);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 24 + 17.0 * (faces.length - 1),
        height: 24,
        child: Stack(clipBehavior: Clip.none, children: [
          for (var i = 0; i < faces.length; i++)
            Positioned(
              left: 17.0 * i,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: Color(0xFF443E39), spreadRadius: 2)
                  ],
                ),
                child: faces[i],
              ),
            ),
        ]),
      );
}

class _Empty extends StatelessWidget {
  final PhotoThread thread;

  const _Empty(this.thread);

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
        child: Text(
          thread.current
              ? TalkCopy.empty
              : thread.offline
                  ? TalkCopy.offline
                  : thread.failed
                      ? TalkCopy.unavailable
                      : TalkCopy.loading,
          textAlign: TextAlign.center,
          style: Warm.talkEmpty,
        ),
      );
}

// Rises in as it arrives and folds away as it goes
class _Coming extends StatelessWidget {
  final bool fresh;
  final bool gone;
  final VoidCallback onEnd;
  final Widget child;

  const _Coming({
    super.key,
    required this.fresh,
    required this.gone,
    required this.onEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: fresh ? 0 : 1, end: gone ? 0 : 1),
        duration: _move,
        curve: Warm.easeOut,
        onEnd: onEnd,
        builder: (_, v, child) => ClipRect(
          clipBehavior: gone ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: gone ? v : 1,
            child: Opacity(
              opacity: v,
              child: Transform.translate(
                  offset: Offset(0, gone ? 0 : 8 * (1 - v)), child: child),
            ),
          ),
        ),
        child: child,
      );
}

class _Note extends StatelessWidget {
  final Widget face;
  final String name;
  final String? time;
  final String? text;
  final bool open;
  final VoidCallback? onTap;
  // What can be done about it, out of reach until it is open
  final String? action;
  final String? actionLabel;
  final VoidCallback onAction;

  const _Note({
    super.key,
    required this.face,
    required this.name,
    this.time,
    this.text,
    required this.open,
    this.onTap,
    required this.action,
    this.actionLabel,
    required this.onAction,
  });

  // Delete comes up beside the name, which may be scrolled away
  void _tap(BuildContext context) {
    onTap!();
    if (open) return;
    unawaited(Scrollable.ensureVisible(context,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Warm.quick,
        curve: Warm.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart));
  }

  @override
  Widget build(BuildContext context) {
    final text = this.text;
    final time = this.time;
    final action = this.action;
    // Room for the word, so nothing shifts as it comes
    final room = action == null
        ? 0.0
        : MediaQuery.textScalerOf(context).scale(onTap == null ? 48 : 40) + 14;
    return Stack(children: [
      MergeSemantics(
        child: Semantics(
          expanded: onTap == null ? null : open,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null ? null : () => _tap(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: face),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _who(time, room),
                        if (text != null && text.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(text,
                                textDirection: directionOf(text),
                                style: Warm.talkText),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (action != null)
        Positioned(
            top: 0,
            right: 0,
            child: _Action(action, open, onAction, label: actionLabel)),
    ]);
  }

  Widget _who(String? time, double room) => Container(
        constraints: const BoxConstraints(minHeight: 18),
        padding: EdgeInsets.only(right: room),
        alignment: Alignment.topLeft,
        child: LayoutBuilder(
          builder: (_, box) => Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: box.maxWidth * (time == null ? 1 : 0.55)),
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Warm.talkName),
              ),
              if (time != null) ...[
                const SizedBox(width: 7),
                Flexible(
                  child: Text(time,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Warm.talkTime),
                ),
              ],
            ],
          ),
        ),
      );
}

class _Action extends StatelessWidget {
  final String text;
  final bool open;
  final VoidCallback onTap;
  final String? label;

  const _Action(this.text, this.open, this.onTap, {this.label});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        excluding: !open,
        child: IgnorePointer(
          ignoring: !open,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: open ? 1 : 0),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            builder: (_, v, child) => Opacity(
              opacity: v,
              child: Transform.translate(
                  offset: Offset(open ? 6 * (1 - v) : 0, 0), child: child),
            ),
            child: TalkTap(
              label: label,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 0, 16),
                child: Text(text, style: Warm.talkDelete),
              ),
            ),
          ),
        ),
      );
}

// Turns away what does not fit instead of cutting a character in half
class _Fits extends TextInputFormatter {
  final VoidCallback onFull;

  _Fits(this.onFull);

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final size = draftBytes(newValue.text);
    if (size <= kCommentMaxBytes || size < draftBytes(oldValue.text)) {
      return newValue;
    }
    onFull();
    return oldValue;
  }
}

class _Composer extends StatefulWidget {
  final TextEditingController draft;
  final Widget face;
  final VoidCallback? onSend;

  const _Composer(
      {required this.draft, required this.face, required this.onSend});

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  // The count only shows near the limit
  static const _countFrom = 120;

  final FocusNode _focus = FocusNode();
  late final _fits = _Fits(_onFull);
  Timer? _full;

  @override
  void initState() {
    super.initState();
    widget.draft.addListener(_typed);
  }

  @override
  void dispose() {
    widget.draft.removeListener(_typed);
    _full?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _typed() => setState(() {});

  void _onFull() {
    _full?.cancel();
    setState(() => _full = Timer(
        const Duration(milliseconds: 600), () => setState(() => _full = null)));
  }

  @override
  Widget build(BuildContext context) {
    final typed = widget.draft.text;
    final left = kCommentMaxBytes - draftBytes(typed);
    final some = draftText(typed).isNotEmpty;
    // A fifth of the screen at most, so large text leaves room for the list
    final lines = MediaQuery.sizeOf(context).height *
        0.2 ~/
        MediaQuery.textScalerOf(context).scale(20);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 10, 16, MediaQuery.paddingOf(context).bottom + 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            excludeFromSemantics: true,
            onTap: _focus.requestFocus,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
              decoration: BoxDecoration(
                color: const Color(0x1AFFFFFF),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: ExcludeSemantics(child: widget.face),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 5, bottom: 5),
                      child: TextField(
                        key: const Key('comment-field'),
                        controller: widget.draft,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: lines.clamp(1, 6),
                        inputFormatters: [_fits],
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        textCapitalization: TextCapitalization.sentences,
                        textDirection: directionOf(typed),
                        keyboardAppearance: Brightness.dark,
                        style: Warm.talkField,
                        cursorColor: Colors.white,
                        decoration: InputDecoration.collapsed(
                          hintText: TalkCopy.hint,
                          hintMaxLines: 1,
                          hintStyle: Warm.talkField
                              .copyWith(color: const Color(0xA8FFFFFF)),
                        ),
                      ),
                    ),
                  ),
                  _Send(
                    shown: some,
                    onTap: left < 0 ? null : widget.onSend,
                  ),
                ],
              ),
            ),
          ),
          if (left < _countFrom || _full != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 18),
              child: AnimatedDefaultTextStyle(
                duration: Warm.quick,
                style: _full != null || left <= 0
                    ? Warm.talkTime.copyWith(
                        color: Warm.warnGlassSoft, fontFeatures: _digits)
                    : Warm.talkTime.copyWith(fontFeatures: _digits),
                child: Text(TalkCopy.left(left)),
              ),
            ),
        ],
      ),
    );
  }

  static const _digits = [FontFeature.tabularFigures()];
}

// Springs in once there is something to send
class _Send extends StatefulWidget {
  final bool shown;
  final VoidCallback? onTap;

  const _Send({required this.shown, required this.onTap});

  @override
  State<_Send> createState() => _SendState();
}

class _SendState extends State<_Send> with SingleTickerProviderStateMixin {
  static const _spring =
      SpringDescription(mass: 1, stiffness: 480, damping: 28);

  late final AnimationController _at =
      AnimationController.unbounded(vsync: this, value: widget.shown ? 1 : 0)
        ..addStatusListener((s) {
          if (s.isCompleted && !widget.shown) setState(() {});
        });

  @override
  void didUpdateWidget(_Send old) {
    super.didUpdateWidget(old);
    if (old.shown == widget.shown) return;
    final to = widget.shown ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _at.value = to;
    } else {
      _at.animateWith(SpringSimulation(_spring, _at.value, to, _at.velocity,
          snapToEnd: true));
    }
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.shown && !_at.isAnimating) return const SizedBox.shrink();
    final ready = widget.shown && widget.onTap != null;
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: AnimatedBuilder(
        animation: _at,
        builder: (_, child) => Opacity(
          opacity: _at.value.clamp(0.0, 1.0),
          child: Transform.scale(
              scale: math.max(0, 0.4 + 0.6 * _at.value), child: child),
        ),
        child: TalkTap(
          key: const Key('comment-send'),
          label: TalkCopy.send,
          onTap: ready ? widget.onTap : null,
          child: AnimatedOpacity(
            opacity: widget.onTap == null ? 0.4 : 1,
            duration: Warm.quick,
            child: Container(
              width: 30,
              height: 30,
              decoration: const BoxDecoration(
                  color: Colors.white, shape: BoxShape.circle),
              child: const Icon(Icons.arrow_upward_rounded,
                  size: 19, color: Warm.ink),
            ),
          ),
        ),
      ),
    );
  }
}
