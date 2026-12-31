import 'dart:async';

import 'package:flutter/material.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';

import 'photo_heart.dart';
import 'photo_talk.dart';
import 'talk_copy.dart';
import 'talk_removal.dart';
import 'talk_sheet.dart';

Future<void> showHearts(BuildContext context,
        {required PhotoThread thread, required PhotoTalk talk}) =>
    showTalkSheet(context, (_) => _HeartsPanel(thread: thread, talk: talk));

class _HeartsPanel extends StatefulWidget {
  final PhotoThread thread;
  final PhotoTalk talk;

  const _HeartsPanel({required this.thread, required this.talk});

  @override
  State<_HeartsPanel> createState() => _HeartsPanelState();
}

class _HeartsPanelState extends State<_HeartsPanel> with HeartTap {
  bool _managing = false;
  String? _said;

  @override
  void initState() {
    super.initState();
    widget.thread.addListener(_changed);
  }

  @override
  void dispose() {
    widget.thread.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (widget.thread.closed) return closeTalkSheet(context);
    hearRefusal(widget.thread);
    setState(() {});
  }

  @override
  void say(String text) => setState(() => _said = text);

  void _refused(RefusalReason why) {
    if (mounted) say(TalkCopy.refused(why));
  }

  void _takeBack() {
    setState(() => _said = null);
    unawaited(tapHeart(widget.thread));
  }

  Future<void> _remove(ThreadItem heart) async {
    setState(() => _said = null);
    await removeHeart(context,
        thread: widget.thread,
        talk: widget.talk,
        heart: heart,
        onRefused: _refused);
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final hearts = heartsOf(thread);
    final canManage =
        widget.talk.isOwner() && !thread.offline && hearts.any((h) => !h.mine);
    final managing = canManage && _managing;
    return Padding(
      padding: EdgeInsets.only(
          top: 10, bottom: 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TalkSheetHead(
            title: TalkCopy.heartsTitle,
            titleStyle: Warm.talkHeartsTitle,
            count: hearts.length,
            countStyle: Warm.talkHeartsCount,
            closeColor: Colors.white,
            closeLabel: TalkCopy.closeHearts,
            gap: 18,
            action: !canManage
                ? null
                : TalkManage(
                    key: const Key('hearts-manage'),
                    on: managing,
                    onTap: () => setState(() => _managing = !managing),
                  ),
          ),
          if (hearts.isEmpty && thread.current)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: _Nobody(),
            ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: hearts.length,
              itemBuilder: (_, i) =>
                  _person(hearts[i], managing, thread.canAct),
            ),
          ),
          if (thread.unverified > 0)
            const _Gap(TalkNotice(TalkCopy.unverified)),
          if (_said case final said?) _Gap(TalkNotice(said, warn: true)),
        ],
      ),
    );
  }

  Widget _person(ThreadItem h, bool managing, bool canAct) {
    final name = widget.talk.nameOf(h);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 54),
      child: Row(children: [
        ExcludeSemantics(child: widget.talk.faceOf(h, 36)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Warm.talkPerson),
        ),
        const SizedBox(width: 12),
        if (h.mine)
          TalkTap(
            key: const Key('heart-take-back'),
            onTap: canAct ? _takeBack : null,
            child: TalkWord(TalkCopy.takeBack, Warm.talkAction),
          )
        else if (managing)
          TalkTap(
            key: ValueKey('heart-remove-${h.id}'),
            label: TalkCopy.removeHeartOf(name),
            onTap: () => unawaited(_remove(h)),
            child: TalkWord(TalkCopy.remove,
                Warm.talkAction.copyWith(color: Warm.warnGlassSoft)),
          )
        else
          const SizedBox(
            width: 28,
            child: Center(
                child:
                    HeartGlyph(filled: true, size: 15, color: Warm.heart)),
          ),
      ]),
    );
  }
}

class _Nobody extends StatelessWidget {
  const _Nobody();

  @override
  Widget build(BuildContext context) => Text(TalkCopy.nobody,
      style: Warm.talkBase.copyWith(color: const Color(0xB3FFFFFF)));
}

class _Gap extends StatelessWidget {
  final Widget child;

  const _Gap(this.child);

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 10), child: child);
}
