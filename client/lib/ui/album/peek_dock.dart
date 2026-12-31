import 'package:flutter/material.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/photo_glyphs.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

import 'album_copy.dart';
import 'photo_heart.dart';
import 'photo_talk.dart';
import 'safety_copy.dart';
import 'talk_copy.dart';
import 'talk_sheet.dart';

// What you can do with a photo: your own or any as the owner you can delete,
// otherwise you can ask the owner, their own photos included
enum PhotoAction { delete, ask, none }

// The peek's glass tray: one flat card, no clip, blur or shadow, so it costs
// what the old dock did on the fill-bound phones

class PeekDock extends StatelessWidget {
  final PhotoAction action;
  // Null where the album has no hearts and comments
  final PhotoThread? thread;
  final VoidCallback onHeart;
  final VoidCallback onHearts;
  final VoidCallback onNotes;
  final VoidCallback onDetails;
  final VoidCallback onDelete;
  final VoidCallback onAsk;

  const PeekDock({
    super.key,
    required this.action,
    this.thread,
    required this.onHeart,
    required this.onHearts,
    required this.onNotes,
    required this.onDetails,
    required this.onDelete,
    required this.onAsk,
  });

  @override
  Widget build(BuildContext context) {
    final thread = this.thread;
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
        color: Warm.glassFill,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Warm.glassHairline),
      ),
      child: Row(
        children: [
          if (thread != null) ...[
            Expanded(
              child: ListenableBuilder(
                listenable: thread,
                builder: (_, __) => _hearts(thread),
              ),
            ),
            const _TrayDivider(),
            Expanded(
              child: ListenableBuilder(
                listenable: thread,
                builder: (_, __) => _notes(thread.comments.length),
              ),
            ),
            const _TrayDivider(),
          ],
          Expanded(
            child: _TrayAction(
              key: const Key('photo-peek-details'),
              label: AlbumCopy.details,
              glyph: const Icon(Icons.info_outline_rounded,
                  size: 21, color: _trayInk),
              onTap: onDetails,
            ),
          ),
          if (action == PhotoAction.delete) ...[
            const _TrayDivider(),
            Expanded(
              child: _TrayAction(
                key: const Key('photo-peek-delete'),
                label: AlbumCopy.delete,
                glyph: const Icon(Icons.delete_outline_rounded,
                    size: 21, color: Warm.warnGlassSoft),
                color: Warm.warnGlassSoft,
                onTap: onDelete,
              ),
            ),
          ],
          if (action == PhotoAction.ask) ...[
            const _TrayDivider(),
            Expanded(
              child: _TrayAction(
                key: const Key('photo-peek-ask'),
                label: SafetyCopy.askOwner,
                glyph:
                    const Icon(Icons.flag_outlined, size: 21, color: _trayInk),
                onTap: onAsk,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // The heart takes taps for itself, the count under it opens who they are
  Widget _hearts(PhotoThread thread) {
    final count = TalkCopy.heartCount(thread.hearts.length);
    return TalkWaiting(
      waiting: !thread.canAct,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HeartButton(
            key: const Key('photo-peek-heart'),
            on: thread.hearted,
            count: thread.hearts.length,
            size: 21,
            color: _trayInk,
            padding: const EdgeInsets.only(top: 13, bottom: 2),
            onTap: thread.canAct ? onHeart : null,
          ),
          TalkTap(
            key: const Key('photo-peek-hearts'),
            label: '${TalkCopy.seeHearts}, $count',
            onTap: onHearts,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 3, 4, 11),
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(count, style: Warm.trayLabel)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notes(int count) => _TrayAction(
        key: const Key('photo-peek-notes'),
        label: count == 0 ? TalkCopy.notes : TalkCopy.noteCount(count),
        said: '${TalkCopy.notesTitle}, $count',
        glyph: const NotesGlyph(size: 21, color: _trayInk),
        onTap: onNotes,
      );
}

const _trayInk = Color(0xE0FFFFFF);
const _trayLine = Color(0x1FFFFFFF);

class _TrayAction extends StatelessWidget {
  final String label;
  // Read out in place of the label
  final String? said;
  final Widget glyph;
  final Color color;
  final VoidCallback onTap;

  const _TrayAction({
    super.key,
    required this.label,
    this.said,
    required this.glyph,
    required this.onTap,
    this.color = _trayInk,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: said ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: PressableScale(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 13, 4, 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              glyph,
              const SizedBox(height: 5),
              FittedBox(
                fit: BoxFit.scaleDown,
                child:
                    Text(label, style: Warm.trayLabel.copyWith(color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrayDivider extends StatelessWidget {
  const _TrayDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 1,
      height: 41,
      child: ColoredBox(color: _trayLine),
    );
  }
}
