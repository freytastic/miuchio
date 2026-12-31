import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/panel.dart';

const double _degrees = 3.141592653589793 / 180;

// A sealed letter with a ginkgo leaf, for an album you haven't opened
class GinkgoLetter extends StatelessWidget {
  final double width;

  const GinkgoLetter({super.key, this.width = 121});

  static const _svg = '<svg viewBox="0 0 130 100" fill="none">'
      '<defs>'
      '<linearGradient id="l" x1="0" y1="0" x2="0.4" y2="1">'
      '<stop stop-color="#e9b88b"/><stop offset="1" stop-color="#ad6744"/>'
      '</linearGradient>'
      '<linearGradient id="p" x1="0" y1="0" x2="0.3" y2="1">'
      '<stop stop-color="#ffe3bc"/><stop offset="1" stop-color="#e2a579"/>'
      '</linearGradient>'
      '</defs>'
      '<g transform="rotate(-7 65 54)">'
      '<path d="M16 39 59 9Q65 5 71 9L114 39V88H16Z" fill="url(#l)"/>'
      '<g transform="rotate(12 65 52)">'
      '<rect x="29" y="19" width="77" height="62" rx="4" fill="#fffdf7" stroke="#ece0ce"/>'
      '<path d="M65 46Q58 38 49 38C48 32 55 28 59 28C61 30 62 35 65 36C64 32 63 29 64 27C70 25 77 28 79 34Q69 39 65 46" fill="#b2b690"/>'
      '<path d="m65 45 2 5" stroke="#969979" stroke-width="1.4" stroke-linecap="round"/>'
      '</g>'
      '<path d="M16 38 66 66 114 38V86Q114 91 109 91H21Q16 91 16 86Z" fill="url(#p)"/>'
      '<path d="m16 39 49 27 49-27" stroke="#ffebce" stroke-width="1.3"/>'
      '<path d="m17 88 41-30q7-5 14 0l41 30q-1 3-5 3H22q-4 0-5-3" fill="url(#p)" stroke="#fae0be"/>'
      '<circle cx="65" cy="63" r="10" fill="#a8543c"/>'
      '<circle cx="65" cy="63" r="7.6" stroke="#cc8566"/>'
      '<path d="M65 67c-2-2-5-4-4-6 1-2 3-1 4 0 1-1 3-2 4 0 1 2-2 4-4 6" fill="#faddbf"/>'
      '</g></svg>';

  @override
  Widget build(BuildContext context) {
    final w = width;
    final h = w * 100 / 130;
    final art = SvgPicture.string(_svg, width: w, height: h);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        width: w,
        height: h,
        child: Stack(clipBehavior: Clip.none, children: [
          // A soft warm shadow that follows the letter's outline
          Transform.translate(
            offset: const Offset(0, 5),
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
              child: ColorFiltered(
                colorFilter:
                    const ColorFilter.mode(Color(0x26824619), BlendMode.srcIn),
                child: art,
              ),
            ),
          ),
          art,
        ]),
      ),
    );
  }
}

// The album as a small fan of prints, the cover in front
class AlbumPrints extends StatelessWidget {
  final AlbumModel album;
  // Beside the rename field: one print behind the cover, smaller
  final bool edit;

  const AlbumPrints({super.key, required this.album, this.edit = false});

  @override
  Widget build(BuildContext context) {
    final cover = printPhoto(context, album, 0);
    final behind = [
      printPhoto(context, album, 1),
      printPhoto(context, album, 2)
    ];
    Widget print(Uint8List? photo, double w, double h, double bottom) =>
        Container(
          width: w,
          height: h,
          padding: EdgeInsets.fromLTRB(5, 5, 5, bottom),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFDF8),
            borderRadius: BorderRadius.circular(4),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x1C25170D),
                  blurRadius: 2,
                  offset: Offset(0, 1)),
              BoxShadow(
                  color: Color(0x2225170D),
                  blurRadius: 15,
                  offset: Offset(0, 5)),
            ],
          ),
          child: photo == null
              ? null
              : Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true),
        );
    Widget pose(Widget child, double dx, double dy, double turn, double scale,
            double left) =>
        Positioned(
          left: left,
          top: 0,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(dx, dy, 0, 1)
              ..rotateZ(turn * _degrees)
              ..scaleByDouble(scale, scale, 1, 1),
            child: child,
          ),
        );

    return IgnorePointer(
      child: edit
          ? SizedBox(
              width: 72,
              height: 87,
              child: Stack(clipBehavior: Clip.none, children: [
                pose(print(behind[1], 66, 82, 14), 6, 2, 6, 1, 0),
                pose(print(cover, 66, 82, 14), 0, 0, -4, 1, 0),
              ]),
            )
          : Padding(
              padding: const EdgeInsets.only(top: 9, bottom: 17),
              child: SizedBox(
                width: 132,
                height: 97,
                child: Stack(clipBehavior: Clip.none, children: [
                  pose(print(behind[0], 72, 89, 16), -27, 6, -17, 0.88, 30),
                  pose(print(behind[1], 72, 89, 16), 26, 5, 14, 0.9, 30),
                  pose(print(cover, 72, 89, 16), 0, 0, -4, 1, 30),
                ]),
              ),
            ),
    );
  }
}

class _Title extends StatelessWidget {
  final String text;
  final double? size;

  const _Title(this.text, {this.size});

  @override
  Widget build(BuildContext context) => Text(text,
      textAlign: TextAlign.center,
      style:
          size == null ? Warm.axTitle : Warm.axTitle.copyWith(fontSize: size));
}

class _Body extends StatelessWidget {
  final String text;
  final double top;

  const _Body(this.text, {this.top = 7});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top),
        child: Text(text, textAlign: TextAlign.center, style: Warm.axBody),
      );
}

enum AlbumGateChoice { open, leave, block }

// passAlbumGate: open it, leave, or block whoever added you and leave
Future<AlbumGateChoice?> askInvite(BuildContext context,
        {required String? title,
        required String? addedBy,
        required bool canBlock}) =>
    showPanel<AlbumGateChoice>(
        context, (_) => _Invite(title: title, by: addedBy, canBlock: canBlock));

class _Invite extends StatefulWidget {
  final String? title;
  final String? by;
  // Blocking needs only the inviter's token, their name may still be sealed
  final bool canBlock;

  const _Invite(
      {required this.title, required this.by, required this.canBlock});

  @override
  State<_Invite> createState() => _InviteState();
}

class _InviteState extends State<_Invite> {
  AlbumGateChoice? _ask;

  @override
  Widget build(BuildContext context) {
    final title =
        (widget.title ?? '').isEmpty ? SafetyCopy.untitled : widget.title!;
    final by = widget.by;
    final ask = _ask;
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    void pick(AlbumGateChoice c) => Navigator.of(context).pop(c);

    return PanelBody(
      onBack: ask == null ? null : () => setState(() => _ask = null),
      step: ask,
      child: Column(children: [
        const GinkgoLetter(),
        if (ask != null) ...[
          _Title(ask == AlbumGateChoice.block
              ? SafetyCopy.gateBlockTitle(by)
              : SafetyCopy.gateLeaveTitle(title)),
          _Body(ask == AlbumGateChoice.block
              ? SafetyCopy.gateBlockBody(by, title)
              : SafetyCopy.gateLeaveBody),
          PanelActions(
            quiet: SafetyCopy.gateCancel,
            onQuiet: () => setState(() => _ask = null),
            main: ask == AlbumGateChoice.block
                ? SafetyCopy.gateBlockAndLeave
                : AlbumCopy.leaveAlbum,
            onMain: () => pick(ask),
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(SafetyCopy.gateInvitedBy(by),
                textAlign: TextAlign.center, style: Warm.axInviter),
          ),
          _Title(title, size: 26),
          const _Body(SafetyCopy.gateBody),
          Padding(
            padding: const EdgeInsets.only(top: 23),
            child: SizedBox(
              width: double.infinity,
              child: PanelButton(SafetyCopy.gateOpen,
                  buttonKey: const Key('album-gate-open'),
                  onTap: () => pick(AlbumGateChoice.open)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: SizedBox(
              height: 35,
              child: OverflowBox(
                maxHeight: 44,
                alignment: Alignment.topCenter,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _Link(SafetyCopy.gateLeave,
                        narrow: narrow,
                        onTap: () =>
                            setState(() => _ask = AlbumGateChoice.leave)),
                    if (widget.canBlock) ...[
                      Container(width: 1, height: 14, color: Warm.axLine),
                      _Link(SafetyCopy.gateBlockAndLeave,
                          narrow: narrow,
                          red: true,
                          onTap: () =>
                              setState(() => _ask = AlbumGateChoice.block)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Link extends StatelessWidget {
  final String text;
  final bool red;
  final bool narrow;
  final VoidCallback onTap;

  const _Link(this.text,
      {required this.onTap, required this.narrow, this.red = false});

  @override
  Widget build(BuildContext context) => PanelTap(
        onTap: onTap,
        child: Container(
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 20),
          alignment: Alignment.center,
          child: Text(text,
              style: Warm.axLink.copyWith(
                  fontSize: narrow ? 12.5 : 13.5,
                  color: red ? Warm.axDanger : Warm.ink)),
        ),
      );
}

class PanelPerson {
  final String token;
  final String name;
  final Widget Function(double size) face;

  const PanelPerson(
      {required this.token, required this.name, required this.face});
}

enum OwnerStart { deleteAsk, delete, successor }

// What the owner chose: delete for everyone, or hand it to someone and leave
class OwnerDecision {
  final PanelPerson? heir;
  final LeaveChoice choice;

  const OwnerDecision.delete()
      : heir = null,
        choice = const LeaveChoice();
  const OwnerDecision.handOver(PanelPerson this.heir, this.choice);
}

Future<OwnerDecision?> askOwnerLeave(
  BuildContext context, {
  required AlbumModel album,
  required String title,
  required int photos,
  required int people,
  required List<PanelPerson> members,
  required YourPhotos yours,
  required LeaveChoice usual,
  required bool talk,
  required OwnerStart start,
}) =>
    showPanel<OwnerDecision>(
      context,
      (_) => _Owner(
        album: album,
        title: title,
        photos: photos,
        people: people,
        members: members,
        yours: yours,
        usual: usual,
        talk: talk,
        start: start,
      ),
    );

enum _OwnerStep { deleteAsk, delete, successor, handoff }

class _Owner extends StatefulWidget {
  final AlbumModel album;
  final String title;
  final int photos;
  final int people;
  final List<PanelPerson> members;
  final YourPhotos yours;
  final LeaveChoice usual;
  final bool talk;
  final OwnerStart start;

  const _Owner({
    required this.album,
    required this.title,
    required this.photos,
    required this.people,
    required this.members,
    required this.yours,
    required this.usual,
    required this.talk,
    required this.start,
  });

  @override
  State<_Owner> createState() => _OwnerState();
}

class _OwnerState extends State<_Owner> {
  late final _OwnerStep _first = _OwnerStep.values[widget.start.index];
  late _OwnerStep _step = _first;
  PanelPerson? _heir;

  void _go(_OwnerStep s) => setState(() => _step = s);

  @override
  Widget build(BuildContext context) {
    final heir = _heir;
    final back = _step == _first
        ? null
        : () =>
            _go(_step == _OwnerStep.handoff ? _OwnerStep.successor : _first);
    if (_step == _OwnerStep.handoff && heir != null) {
      return LeaveContent(
        title: widget.title,
        yours: widget.yours,
        usual: widget.usual,
        talk: widget.talk,
        heir: heir.name,
        onBack: back,
        onLeave: (choice) =>
            Navigator.of(context).pop(OwnerDecision.handOver(heir, choice)),
      );
    }
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    final people = widget.people;
    return PanelBody(
      onBack: back,
      step: _step,
      child: switch (_step) {
        _OwnerStep.deleteAsk => Column(children: [
            AlbumPrints(album: widget.album),
            _Title(widget.title),
            _Body(AlbumCopy.albumCounts(widget.photos, people), top: 4),
            const SizedBox(height: 14),
            _Row(
              title: AlbumCopy.transferOwnership,
              note: AlbumCopy.transferNote,
              trailing: narrow
                  ? null
                  : _Faces([for (final m in widget.members.take(3)) m]),
              onTap: () => _go(_OwnerStep.successor),
            ),
            const _Rule(),
            _Row(
              title: AlbumCopy.deleteForEveryone,
              note: AlbumCopy.deleteForEveryoneRow,
              red: true,
              bottom: 5,
              onTap: () => _go(_OwnerStep.delete),
            ),
          ]),
        _OwnerStep.successor => Padding(
            padding: const EdgeInsets.only(top: 35),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(AlbumCopy.chooseOwner, style: Warm.axTitle),
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Text(AlbumCopy.chooseOwnerBody(widget.title),
                        style: Warm.axBody),
                  ),
                  const SizedBox(height: 14),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: (MediaQuery.sizeOf(context).height * 0.45)
                            .clamp(0, 390)),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: widget.members.length,
                      separatorBuilder: (_, __) => const _Rule(),
                      itemBuilder: (_, i) {
                        final m = widget.members[i];
                        return _PersonRow(
                          person: m,
                          onTap: () => setState(() {
                            _heir = m;
                            _step = _OwnerStep.handoff;
                          }),
                        );
                      },
                    ),
                  ),
                ]),
          ),
        _ => Column(children: [
            AlbumPrints(album: widget.album),
            _Title(AlbumCopy.deleteAlbumAsk(widget.title)),
            const _Body(AlbumCopy.deleteAlbumNote),
            PanelActions(
              quiet: AlbumCopy.keep,
              onQuiet: () => Navigator.of(context).pop(),
              main: AlbumCopy.deleteForEveryone,
              mainKey: const Key('album-delete-confirm'),
              onMain: () =>
                  Navigator.of(context).pop(const OwnerDecision.delete()),
            ),
          ]),
      },
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 1, child: ColoredBox(color: Warm.axLine));
}

class _Row extends StatelessWidget {
  final String title;
  final String note;
  final bool red;
  final double bottom;
  final Widget? trailing;
  final VoidCallback onTap;

  const _Row({
    required this.title,
    required this.note,
    required this.onTap,
    this.red = false,
    this.bottom = 13,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final color = red ? Warm.axDanger : Warm.ink;
    return PanelTap(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 70),
        child: Padding(
          padding: EdgeInsets.only(top: 13, bottom: bottom),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Warm.axRowTitle.copyWith(color: color)),
                  const SizedBox(height: 4),
                  Text(note, style: Warm.axRowNote),
                ],
              ),
            ),
            if (trailing != null)
              Padding(
                  padding: const EdgeInsets.only(left: 15), child: trailing),
            const SizedBox(width: 9),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: Color(0xFF9B9087)),
          ]),
        ),
      ),
    );
  }
}

class _Faces extends StatelessWidget {
  final List<PanelPerson> people;

  const _Faces(this.people);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 26 + 18.0 * (people.length - 1).clamp(0, 2),
      height: 26,
      child: Stack(children: [
        for (var i = 0; i < people.length; i++)
          Positioned(
            left: 18.0 * i,
            child: Container(
              decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Warm.panel, spreadRadius: 2)]),
              child: people[i].face(26),
            ),
          ),
      ]),
    );
  }
}

class _PersonRow extends StatelessWidget {
  final PanelPerson person;
  final VoidCallback onTap;

  const _PersonRow({required this.person, required this.onTap});

  @override
  Widget build(BuildContext context) => PanelTap(
        onTap: onTap,
        label: person.name,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(children: [
              person.face(36),
              const SizedBox(width: 12),
              Expanded(child: Text(person.name, style: Warm.axRowTitle)),
              const Icon(Icons.chevron_right_rounded,
                  size: 18, color: Color(0xFF9B9087)),
            ]),
          ),
        ),
      );
}

// Your own photos in the album: how many, and up to three to show
class YourPhotos {
  final int count;
  final List<Widget> thumbs;

  const YourPhotos(this.count, this.thumbs);
}

// Leaving, alone or after a handover, with what goes too
// Null when the panel closed
Future<LeaveChoice?> askLeave(
  BuildContext context, {
  required String title,
  required YourPhotos yours,
  required LeaveChoice usual,
  required bool talk,
  String? blockName,
}) =>
    showPanel<LeaveChoice>(
      context,
      (_) => LeaveContent(
        title: title,
        yours: yours,
        usual: usual,
        talk: talk,
        blockName: blockName,
        onLeave: (choice) =>
            Navigator.of(context, rootNavigator: true).pop(choice),
      ),
    );

class LeaveContent extends StatefulWidget {
  final String title;
  final YourPhotos yours;
  // What the setting says, this panel can differ for one album
  final LeaveChoice usual;
  // Whether this album has comments and hearts
  final bool talk;
  final String? heir;
  final String? blockName;
  final VoidCallback? onBack;
  final ValueChanged<LeaveChoice> onLeave;

  const LeaveContent({
    super.key,
    required this.title,
    required this.yours,
    required this.usual,
    required this.talk,
    required this.onLeave,
    this.heir,
    this.blockName,
    this.onBack,
  });

  @override
  State<LeaveContent> createState() => _LeaveContentState();
}

class _LeaveContentState extends State<LeaveContent> {
  // Your setting decides even before your photos are counted
  late LeaveChoice _choice = widget.usual;

  @override
  Widget build(BuildContext context) {
    final n = widget.yours.count;
    final heir = widget.heir;
    final blocking = widget.blockName;
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    final title = blocking != null
        ? AlbumCopy.blockAndLeaveTitle
        : heir != null
            ? AlbumCopy.transferAndLeaveTitle
            : AlbumCopy.leaveAsk(widget.title);
    final body = [
      if (blocking != null) AlbumCopy.leaveBlocking(blocking, widget.title),
      if (heir != null) AlbumCopy.leaveHeir(heir, widget.title),
      AlbumCopy.leaveComeBack,
    ].join(' ');
    // Uncounted photos still go when the setting says so, the label just
    // doesn't promise any
    final gone = AlbumCopy.goingToo(
        photos: _choice.photos && n > 0,
        talk: _choice.interactions && widget.talk);
    final main = blocking != null
        ? (gone == null
            ? AlbumCopy.blockAndLeave
            : AlbumCopy.blockLeaveDelete(gone))
        : gone != null
            ? AlbumCopy.leaveAndDelete(gone)
            : heir != null
                ? AlbumCopy.transferAndLeave
                : AlbumCopy.leaveAlbum;

    return PanelBody(
      onBack: widget.onBack,
      step: 'leave',
      child: Padding(
        padding: EdgeInsets.only(top: widget.onBack != null ? 35 : 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 29),
              child: Text(title,
                  style: Warm.axTitle.copyWith(fontSize: narrow ? 19 : 21)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(body, style: Warm.axBody),
            ),
            if (n > 0) ...[
              Padding(
                padding: const EdgeInsets.only(top: 24, bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(AlbumCopy.yourPhotos(n), style: Warm.axRowTitle),
                    Row(children: [
                      for (final (i, t)
                          in widget.yours.thumbs.take(3).indexed) ...[
                        if (i > 0) const SizedBox(width: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(7),
                          child: SizedBox.square(dimension: 33, child: t),
                        ),
                      ],
                    ]),
                  ],
                ),
              ),
              KeepDeleteSegment(
                delete: _choice.photos,
                onChanged: (v) =>
                    setState(() => _choice = _choice.copyWith(photos: v)),
              ),
              _Outcome(
                  _choice.photos ? AlbumCopy.leaveDeletes : AlbumCopy.leaveKeeps),
            ],
            if (widget.talk) ...[
              Padding(
                padding: EdgeInsets.only(top: n > 0 ? 14 : 24, bottom: 12),
                child: Text(AlbumCopy.yourTalk, style: Warm.axRowTitle),
              ),
              KeepDeleteSegment(
                key: const Key('leave-talk'),
                delete: _choice.interactions,
                onChanged: (v) =>
                    setState(() => _choice = _choice.copyWith(interactions: v)),
              ),
              _Outcome(_choice.interactions
                  ? AlbumCopy.talkDeletes
                  : AlbumCopy.talkKeeps(photosGo: _choice.photos)),
            ],
            PanelActions(
              quiet: AlbumCopy.stay,
              onQuiet: () => Navigator.of(context).maybePop(),
              main: main,
              mainKey: const Key('album-leave-confirm'),
              onMain: () => widget.onLeave(_choice),
            ),
          ],
        ),
      ),
    );
  }
}

// Three lines held so the choice below never jumps
class _Outcome extends StatelessWidget {
  final String text;

  const _Outcome(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 11, 2, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 13 * 1.45 * 3),
          child: Text(text, style: Warm.axBody.copyWith(fontSize: 13)),
        ),
      );
}

// Keep in album or Delete for all, the light thumb sliding under the pick
class KeepDeleteSegment extends StatelessWidget {
  final bool delete;
  final ValueChanged<bool> onChanged;
  // The When you leave page's rounder, larger version
  final bool roomy;

  const KeepDeleteSegment(
      {super.key,
      required this.delete,
      required this.onChanged,
      this.roomy = false});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    final still = MediaQuery.disableAnimationsOf(context);
    Widget option(String label, bool value) {
      final on = delete == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (on) return;
              HapticFeedback.selectionClick();
              onChanged(value);
            },
            child: SizedBox(
              height: 38,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: (roomy ? Warm.prefsChoice : Warm.axButton).copyWith(
                    fontSize: roomy ? null : (narrow ? 12.5 : 13.5),
                    color: !on
                        ? Warm.axMuted
                        : value
                            ? (roomy ? const Color(0xFF993B2B) : Warm.axDanger)
                            : Warm.ink,
                  ),
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: roomy ? const Color(0xFFEAE5DD) : const Color(0xFFEEE9E1),
        borderRadius: BorderRadius.circular(roomy ? 24 : 16),
      ),
      child: Stack(children: [
        Positioned.fill(
          child: AnimatedAlign(
            alignment: delete ? Alignment.centerRight : Alignment.centerLeft,
            duration: still ? Duration.zero : const Duration(milliseconds: 240),
            curve: const Cubic(0.22, 0.74, 0.24, 1),
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFEFB),
                  borderRadius: BorderRadius.circular(roomy ? 20 : 12),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x21382415),
                        blurRadius: 3,
                        offset: Offset(0, 1)),
                    BoxShadow(
                        color: Color(0x08382415),
                        blurRadius: 1,
                        offset: Offset(0, 1)),
                  ],
                ),
              ),
            ),
          ),
        ),
        Row(children: [
          option(AlbumCopy.keepInAlbum, false),
          option(AlbumCopy.deleteForAll, true),
        ]),
      ]),
    );
  }
}

// The owner renames it beside the print it names. Null when cancelled
Future<String?> askRename(BuildContext context,
        {required AlbumModel album, required String current}) =>
    askName(
      context,
      title: AlbumCopy.renameAlbum,
      current: current,
      hint: AlbumCopy.renameHint,
      limit: AlbumCopy.nameMax,
      preview: AlbumPrints(album: album, edit: true),
    );

// A name typed beside the print it names. Null when cancelled
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String current,
  required String hint,
  required int limit,
  required Widget preview,
  Widget? note,
  Iterable<String>? autofill,
}) =>
    showPanel<String>(
      context,
      (_) => _NamePanel(
        title: title,
        current: current,
        hint: hint,
        limit: limit,
        preview: preview,
        note: note,
        autofill: autofill,
      ),
    );

class _NamePanel extends StatefulWidget {
  final String title;
  final String current;
  final String hint;
  final int limit;
  final Widget preview;
  final Widget? note;
  final Iterable<String>? autofill;

  const _NamePanel({
    required this.title,
    required this.current,
    required this.hint,
    required this.limit,
    required this.preview,
    this.note,
    this.autofill,
  });

  @override
  State<_NamePanel> createState() => _NamePanelState();
}

class _NamePanelState extends State<_NamePanel> {
  late final TextEditingController _name =
      TextEditingController(text: widget.current)
        ..selection = TextSelection.collapsed(offset: widget.current.length);
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  String get _clean => _name.text.trim();
  bool get _ready => _clean.isNotEmpty && _clean != widget.current.trim();

  void _save() {
    if (_ready) Navigator.of(context).pop(_clean);
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 369;
    return PanelBody(
      showClose: false,
      handle: 14,
      padding: EdgeInsets.fromLTRB(narrow ? 18 : 24, 13, narrow ? 18 : 24, 22),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: PanelTap(
                onTap: () => Navigator.of(context).maybePop(),
                child: SizedBox(
                  height: 44,
                  child: Center(
                    child: Text(AlbumCopy.renameCancel,
                        style: Warm.axButton.copyWith(
                            fontSize: narrow ? 13 : 14,
                            fontVariations: const [FontVariation('wght', 460)],
                            color: const Color(0xFF70645B))),
                  ),
                ),
              ),
            ),
          ),
          Text(widget.title,
              style: Warm.axTitle
                  .copyWith(fontSize: narrow ? 15 : 16, letterSpacing: -0.4)),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: ListenableBuilder(
                listenable: _name,
                builder: (_, __) => _SmallMain(
                    key: const Key('rename-save'),
                    label: AlbumCopy.renameSave,
                    narrow: narrow,
                    onTap: _ready ? _save : null),
              ),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(3, 21, 3, 11),
          child: Row(children: [
            SizedBox(
              width: 72,
              height: 79,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(top: -8, left: 0, child: widget.preview),
              ]),
            ),
            const SizedBox(width: 19),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([_name, _focus]),
                builder: (_, __) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _name,
                      focusNode: _focus,
                      autofocus: true,
                      minLines: 1,
                      maxLines: null,
                      maxLength: widget.limit,
                      autofillHints: widget.autofill,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      inputFormatters: [
                        FilteringTextInputFormatter.deny(RegExp(r'[\r\n]+'),
                            replacementString: ' '),
                      ],
                      cursorColor: Warm.cta,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: Warm.axTitle.copyWith(
                          fontSize: narrow ? 18 : 21,
                          fontVariations: const [FontVariation('wght', 570)],
                          letterSpacing: -0.65,
                          height: 1.24),
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: widget.hint,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        enabledBorder: const UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFB7AFA5))),
                        focusedBorder: const UnderlineInputBorder(
                            borderSide: BorderSide(color: Warm.cta)),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text('${_name.text.length} / ${widget.limit}',
                        textAlign: TextAlign.right,
                        style: Warm.axBase.copyWith(
                            fontSize: 11.5,
                            color: Warm.axMuted,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ])),
                  ],
                ),
              ),
            ),
          ]),
        ),
        if (widget.note case final note?) note,
      ]),
    );
  }
}

class _SmallMain extends StatelessWidget {
  final String label;
  final bool narrow;
  final VoidCallback? onTap;

  const _SmallMain(
      {super.key,
      required this.label,
      required this.narrow,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    return PanelTap(
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            constraints: const BoxConstraints(minHeight: 35),
            padding:
                EdgeInsets.symmetric(vertical: 8, horizontal: narrow ? 10 : 16),
            decoration: BoxDecoration(
              color: off ? const Color(0xFFECE6DD) : Warm.cta,
              borderRadius: BorderRadius.circular(32),
              boxShadow: off
                  ? null
                  : const [
                      BoxShadow(
                          color: Color(0x14432E18),
                          blurRadius: 6,
                          offset: Offset(0, 3)),
                    ],
            ),
            child: Text(label,
                style: Warm.axButton.copyWith(
                    fontSize: 14,
                    color: off ? const Color(0xFF91877E) : Warm.ctaInk)),
          ),
        ),
      ),
    );
  }
}
