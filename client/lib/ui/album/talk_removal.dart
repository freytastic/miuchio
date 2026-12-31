import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';
import 'package:provider/provider.dart';

import 'photo_sheets.dart';
import 'photo_talk.dart';
import 'talk_copy.dart';

typedef Refused = ValueChanged<RefusalReason>;

// Asked about first, yours or anyone's. It leaves the list right away and
// comes back if the server refuses
Future<void> removeNote(
  BuildContext context, {
  required PhotoThread thread,
  required PhotoTalk talk,
  required ThreadItem note,
  required Refused onRefused,
}) {
  final who = talk.knownName(note);
  return _ask(
    context,
    thread: thread,
    talk: talk,
    item: note,
    onRefused: onRefused,
    popup: _Removal(
      key: const Key('talk-delete'),
      thread: thread,
      talk: talk,
      item: note,
      glyph: const NotesGlyph(size: 11, color: _chipInk),
      title: note.mine
          ? TalkCopy.deleteNoteTitle
          : TalkCopy.removeNoteTitle(who),
      body: TalkCopy.removeNoteBody,
      detail: talk.hasLeft(note) ? _Picked(note, talk) : null,
      keep: TalkCopy.keepNote,
      go: note.mine ? TalkCopy.deleteNote : TalkCopy.removeNote,
    ),
  );
}

// One nobody can open, so there is nobody to name
Future<void> removeUnavailable(
  BuildContext context, {
  required PhotoThread thread,
  required String id,
  required Refused onRefused,
}) async {
  final sure = await confirmSheet(
    context,
    key: 'talk-delete',
    title: TalkCopy.deleteItemTitle,
    body: TalkCopy.deleteItemBody,
    confirm: TalkCopy.deleteItem,
    cancel: TalkCopy.keep,
  );
  if (sure) await _run(() => thread.remove([id], asOwner: true), onRefused);
}

// Someone else's heart, the owner's to remove
Future<void> removeHeart(
  BuildContext context, {
  required PhotoThread thread,
  required PhotoTalk talk,
  required ThreadItem heart,
  required Refused onRefused,
}) {
  final who = talk.knownName(heart);
  return _ask(
    context,
    thread: thread,
    talk: talk,
    item: heart,
    onRefused: onRefused,
    popup: _Removal(
      key: const Key('heart-remove'),
      thread: thread,
      talk: talk,
      item: heart,
      glyph: const HeartGlyph(filled: true, size: 12, color: _chipInk),
      title: TalkCopy.removeHeartTitle(who),
      body: TalkCopy.removeHeartBody(who),
      keep: TalkCopy.keepHeart,
      go: TalkCopy.removeHeart,
    ),
  );
}

Future<void> _ask(
  BuildContext context, {
  required PhotoThread thread,
  required PhotoTalk talk,
  required ThreadItem item,
  required Refused onRefused,
  required _Removal popup,
}) async {
  final picked = await showPanel<Confirmed>(context, (_) => popup);
  if (picked == Confirmed.also && context.mounted) {
    return _removeAll(context, thread, talk, item, onRefused);
  }
  if (picked != Confirmed.yes) return;
  await _run(() => thread.remove(item.ids, asOwner: !item.mine), onRefused);
}

const _chipInk = Color(0xFF965843);

bool _canDeleteAll(PhotoTalk talk, ThreadItem item) =>
    !item.mine && talk.isOwner() && talk.hasLeft(item);

Future<void> _removeAll(BuildContext context, PhotoThread thread,
    PhotoTalk talk, ThreadItem item, Refused onRefused) async {
  final sure = await confirmSheet(
    context,
    key: 'talk-delete-all',
    title: TalkCopy.deleteAllTitle,
    body: TalkCopy.deleteAllBody(talk.albumTitle),
    detail: _Picked(item, talk),
    confirm: TalkCopy.deleteAllMain,
    cancel: TalkCopy.keep,
  );
  if (sure) await _run(() => thread.removeAllBy(item.ids.first), onRefused);
}

Future<void> _run(Future<void> Function() act, Refused onRefused) async {
  try {
    await act();
  } on InteractionRefused catch (e) {
    onRefused(e.reason);
  } catch (_) {
    onRefused(RefusalReason.other);
  }
}

// People who left share one label, so the item itself says which one it is
class _Picked extends StatelessWidget {
  final ThreadItem item;
  final PhotoTalk talk;

  const _Picked(this.item, this.talk);

  @override
  Widget build(BuildContext context) {
    final text = plainText(item.text);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Warm.axWash,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        crossAxisAlignment:
            text.isEmpty ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: talk.faceOf(item, 34)),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(TextSpan(children: [
                  TextSpan(
                      text: talk.nameOf(item),
                      style: Warm.axRowTitle.copyWith(fontSize: 14)),
                  TextSpan(
                      text: '  ${TalkCopy.when(context, item.time)}',
                      style: Warm.axRowNote.copyWith(fontSize: 12.5)),
                ])),
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(text,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          textDirection: directionOf(text),
                          style: Warm.axBase.copyWith(height: 1.42)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Asked before a heart or a note goes for everyone
class _Removal extends StatelessWidget {
  final PhotoThread thread;
  final PhotoTalk talk;
  final ThreadItem item;
  final Widget glyph;
  final String title;
  final String body;
  final Widget? detail;
  final String keep;
  final String go;

  const _Removal({
    required Key super.key,
    required this.thread,
    required this.talk,
    required this.item,
    required this.glyph,
    required this.title,
    required this.body,
    this.detail,
    required this.keep,
    required this.go,
  });

  Key _part(String name) => Key('${(key! as ValueKey<String>).value}-$name');

  @override
  Widget build(BuildContext context) => PanelBody(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
                child: _Print(
                    thread: thread, talk: talk, item: item, glyph: glyph)),
            Text(title, textAlign: TextAlign.center, style: Warm.axTitle),
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(body,
                  textAlign: TextAlign.center, style: Warm.axBody),
            ),
            if (detail != null) detail!,
            PanelActions(
              quiet: keep,
              onQuiet: () => Navigator.of(context).pop(),
              main: go,
              mainKey: _part('confirm'),
              onMain: () => Navigator.of(context).pop(Confirmed.yes),
            ),
            if (_canDeleteAll(talk, item))
              PanelTap(
                key: _part('also'),
                onTap: () => Navigator.of(context).pop(Confirmed.also),
                child: SizedBox(
                  height: 48,
                  child: Center(
                    child: Text(TalkCopy.deleteAll,
                        style: Warm.axLink.copyWith(color: Warm.axDanger)),
                  ),
                ),
              ),
          ],
        ),
      );
}

// The photo as a small tilted print, with whose heart or note it is on its
// corner
class _Print extends StatelessWidget {
  final PhotoThread thread;
  final PhotoTalk talk;
  final ThreadItem item;
  final Widget glyph;

  const _Print(
      {required this.thread,
      required this.talk,
      required this.item,
      required this.glyph});

  static const _ring = BoxDecoration(
    shape: BoxShape.circle,
    boxShadow: [BoxShadow(color: Warm.panel, spreadRadius: 2)],
  );

  @override
  Widget build(BuildContext context) {
    MediaCacheManager? cache;
    try {
      cache = context.read<MediaCacheManager>();
    } catch (_) {}
    return ExcludeSemantics(
      child: Container(
        margin: const EdgeInsets.only(top: 9, bottom: 21),
        transform: Matrix4.rotationZ(-6 * math.pi / 180),
        transformAlignment: Alignment.center,
        width: 82,
        height: 83,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 13),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFDF9),
              borderRadius: BorderRadius.circular(5),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x2628180D),
                    blurRadius: 12,
                    offset: Offset(0, 3)),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox.expand(
                child: ColoredBox(
                  color: Warm.wellEmpty,
                  child: cache == null
                      ? null
                      : EncryptedThumbnail(record: thread.record, cache: cache),
                ),
              ),
            ),
          ),
          Positioned(
            right: -17,
            bottom: 0,
            child: Transform.rotate(
              angle: 6 * math.pi / 180,
              child: DecoratedBox(
                  decoration: _ring, child: talk.faceOf(item, 38)),
            ),
          ),
          Positioned(
            right: -20,
            bottom: -2,
            child: Container(
              width: 17,
              height: 17,
              decoration: _ring.copyWith(color: const Color(0xFFF6E4DA)),
              child: Center(child: glyph),
            ),
          ),
        ]),
      ),
    );
  }
}
