import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/domain/safety/reporter.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/album_panels.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/panel.dart';

enum PersonPick {
  photos,
  security,
  owner,
  remove,
  block,
  blockAndRemove,
  blockAndLeave,
  report,
}

class PersonChoice {
  final PersonPick pick;
  final ReportDraft? report;

  const PersonChoice(this.pick, {this.report});
}

// One panel per person that steps into make owner, remove, block and report
// Null when closed
Future<PersonChoice?> showPersonPanel(
  BuildContext context, {
  required AlbumModel album,
  required String albumTitle,
  required String name,
  required Widget Function(double size) face,
  required Widget Function(double size) myFace,
  required bool owner,
  required bool admin,
  required bool canMakeOwner,
  required TrustState? trust,
  required List<Widget> photos,
  required int photoCount,
}) =>
    showPanel<PersonChoice>(
      context,
      (_) => _PersonPanel(
        album: album,
        albumTitle: albumTitle,
        name: name,
        face: face,
        myFace: myFace,
        owner: owner,
        admin: admin,
        canMakeOwner: canMakeOwner,
        trust: trust,
        photos: photos,
        photoCount: photoCount,
      ),
    );

enum _Step { menu, owner, remove, block, report }

const _height = Cubic(0.22, 0.88, 0.32, 1);

class _PersonPanel extends StatefulWidget {
  final AlbumModel album;
  final String albumTitle;
  final String name;
  final Widget Function(double size) face;
  final Widget Function(double size) myFace;
  final bool owner;
  final bool admin;
  final bool canMakeOwner;
  final TrustState? trust;
  final List<Widget> photos;
  final int photoCount;

  const _PersonPanel({
    required this.album,
    required this.albumTitle,
    required this.name,
    required this.face,
    required this.myFace,
    required this.owner,
    required this.admin,
    required this.canMakeOwner,
    required this.trust,
    required this.photos,
    required this.photoCount,
  });

  @override
  State<_PersonPanel> createState() => _PersonPanelState();
}

class _PersonPanelState extends State<_PersonPanel> {
  _Step _step = _Step.menu;
  bool _also = false;
  ReportReason? _reason;
  bool _writing = false;
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _go(_Step s) => setState(() {
        _step = s;
        if (s == _Step.menu) _also = false;
      });

  void _pick(PersonPick p, {ReportDraft? report}) =>
      Navigator.of(context).pop(PersonChoice(p, report: report));

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final narrow = MediaQuery.sizeOf(context).width <= 345;
    final menu = _step == _Step.menu;
    return PanelBody(
      onBack: menu ? null : () => _go(_Step.menu),
      child: DefaultTextStyle.merge(
        textAlign: TextAlign.center,
        child: AnimatedSize(
          duration: still ? Duration.zero : const Duration(milliseconds: 235),
          curve: _height,
          alignment: Alignment.topCenter,
          child: _Slide(
            key: ValueKey(_step),
            from: menu ? -9 : 12,
            child: switch (_step) {
              _Step.menu => _menu(),
              _Step.owner || _Step.remove => _change(narrow),
              _Step.block => _block(narrow),
              _Step.report => _report(),
            },
          ),
        ),
      ),
    );
  }

  Widget _title(String text) => Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(text,
              textAlign: TextAlign.center,
              style: MediaQuery.sizeOf(context).width <= 345
                  ? Warm.axTitle.copyWith(fontSize: 21)
                  : Warm.axTitle),
        ),
      );

  Widget _copy(String text, {double top = 9, double? size}) => Padding(
        padding: EdgeInsets.only(top: top),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(text,
                textAlign: TextAlign.center,
                style: size == null
                    ? Warm.axCopy
                    : Warm.axCopy.copyWith(fontSize: size)),
          ),
        ),
      );

  Widget _menu() {
    final name = widget.name;
    final trust = widget.trust;
    final n = widget.photoCount;
    final changed = trust == TrustState.changed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Center(child: _Portrait(face: widget.face, size: 74)),
        ),
        _title(name),
        _copy(
            '${widget.owner ? AlbumCopy.ownsThisAlbum : AlbumCopy.member} · '
            '${widget.albumTitle}',
            top: 5,
            size: 13),
        Padding(
          padding: const EdgeInsets.only(top: 21, bottom: 12),
          child: Row(children: [
            Expanded(
              child: _Shortcut(
                key: const Key('person-photos'),
                label: AlbumCopy.photoCount(n),
                onTap: n == 0 ? null : () => _pick(PersonPick.photos),
                icon: n == 0
                    ? const Icon(Icons.photo_library_outlined, size: 22)
                    : _Tiles(widget.photos),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: _Shortcut(
                key: const Key('person-safety'),
                alert: changed,
                label: changed
                    ? SafetyCopy.codeChangedShort
                    : trust == TrustState.verified
                        ? SafetyCopy.verified
                        : SafetyCopy.codeTitle,
                onTap: trust == null ? null : () => _pick(PersonPick.security),
                icon: Icon(
                    changed
                        ? Icons.gpp_maybe_outlined
                        : trust == TrustState.verified
                            ? Icons.verified_user_outlined
                            : Icons.shield_outlined,
                    size: 25),
              ),
            ),
          ]),
        ),
        if (widget.admin && !widget.owner)
          Padding(
            padding: const EdgeInsets.only(bottom: 11),
            child: Column(children: [
              if (widget.canMakeOwner)
                _AdminRow(
                  key: const Key('person-make-owner'),
                  icon: const _Svg(_crown, size: 23, color: Color(0xFF614834)),
                  label: AlbumCopy.makeOwner,
                  onTap: () => _go(_Step.owner),
                ),
              _AdminRow(
                key: const Key('person-remove'),
                icon: const _Svg(_removePerson, size: 22, color: Warm.axDanger),
                label: AlbumCopy.removeFromAlbum,
                red: true,
                onTap: () => _go(_Step.remove),
              ),
            ]),
          ),
        Transform.translate(
          offset: const Offset(0, 7),
          child: Container(
            padding: const EdgeInsets.only(top: 11),
            decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Warm.axLine))),
            child: Stack(children: [
              Row(children: [
                Expanded(
                  child: _Quiet(
                    icon: Icons.flag_outlined,
                    label: SafetyCopy.report,
                    color: const Color(0xFF65574E),
                    onTap: () => _go(_Step.report),
                  ),
                ),
                Expanded(
                  child: _Quiet(
                    key: const Key('person-block'),
                    icon: Icons.block_outlined,
                    label: SafetyCopy.block,
                    color: Warm.axDanger,
                    onTap: () => _go(_Step.block),
                  ),
                ),
              ]),
              const Positioned(
                top: 13,
                bottom: 13,
                left: 0,
                right: 0,
                child: Center(
                    child: SizedBox(
                        width: 1, child: ColoredBox(color: Warm.axLine))),
              ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _change(bool narrow) {
    final owner = _step == _Step.owner;
    final name = widget.name;
    final title = widget.albumTitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: narrow ? 30 : 13, bottom: 26),
          child: _Change(
            owner: owner,
            album: widget.album,
            face: widget.face,
            myFace: widget.myFace,
          ),
        ),
        _title(owner
            ? AlbumCopy.makeOwnerTitle(name)
            : AlbumCopy.removeTitle(name)),
        if (owner)
          _copy(AlbumCopy.makeOwnerBody(name, title))
        else ...[
          _copy(AlbumCopy.removeBody(name, title)),
          Container(
            margin: const EdgeInsets.only(top: 17),
            padding: EdgeInsets.symmetric(
                vertical: narrow ? 12 : 13, horizontal: narrow ? 12 : 16),
            decoration: BoxDecoration(
              color: Warm.axWash,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Row(children: [
              const Icon(Icons.photo_library_outlined,
                  size: 20, color: Color(0xFF795C46)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(AlbumCopy.theirSettings(name),
                    textAlign: TextAlign.left, style: Warm.axNote),
              ),
            ]),
          ),
        ],
        _Actions(
          narrow: narrow,
          onCancel: () => _go(_Step.menu),
          main: owner ? AlbumCopy.makeOwner : AlbumCopy.removeName(name),
          mainKey:
              Key(owner ? 'person-owner-confirm' : 'person-remove-confirm'),
          onMain: () => _pick(owner ? PersonPick.owner : PersonPick.remove),
        ),
      ],
    );
  }

  Widget _block(bool narrow) {
    final name = widget.name;
    final admin = widget.admin && !widget.owner;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 19),
          child: Center(
            child: Stack(clipBehavior: Clip.none, children: [
              _Portrait(face: widget.face, size: 74),
              const Positioned(
                right: -6,
                bottom: -5,
                child: _Seal(
                    size: 33,
                    color: Color(0xFFA54B35),
                    ink: Color(0xFFFFF7EE),
                    child: Icon(Icons.block_rounded, size: 19)),
              ),
            ]),
          ),
        ),
        _title(SafetyCopy.blockTitle(name)),
        _copy(SafetyCopy.blockAsk(name)),
        Container(
          margin: const EdgeInsets.only(top: 20),
          padding: const EdgeInsets.fromLTRB(16, 7, 16, 16),
          decoration: BoxDecoration(
            color: Warm.axWash,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                toggled: _also,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _also = !_also);
                  },
                  child: SizedBox(
                    height: 44,
                    child: Row(children: [
                      Expanded(
                        child: Text(
                            admin
                                ? SafetyCopy.alsoRemove(name)
                                : SafetyCopy.alsoLeave,
                            textAlign: TextAlign.left,
                            style: Warm.axChoice
                                .copyWith(fontSize: narrow ? 14 : 15)),
                      ),
                      const SizedBox(width: 10),
                      _Toggle(on: _also),
                    ]),
                  ),
                ),
              ),
              Text(
                _also
                    ? admin
                        ? '${SafetyCopy.loseAccess(name)} '
                            '${AlbumCopy.theirSettings(name)}'
                        : SafetyCopy.chooseBeforeLeave
                    : SafetyCopy.bothStay(widget.albumTitle),
                textAlign: TextAlign.left,
                style: Warm.axBody.copyWith(fontSize: 13),
              ),
            ],
          ),
        ),
        _Actions(
          narrow: narrow,
          onCancel: () => _go(_Step.menu),
          main: _also
              ? admin
                  ? SafetyCopy.blockAndRemove
                  : SafetyCopy.continueLeave
              : SafetyCopy.blockName(name),
          mainKey: const Key('person-block-confirm'),
          onMain: () => _pick(_also
              ? admin
                  ? PersonPick.blockAndRemove
                  : PersonPick.blockAndLeave
              : PersonPick.block),
        ),
      ],
    );
  }

  Widget _report() {
    final short = MediaQuery.sizeOf(context).height <= 700;
    final reason = _reason;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Center(child: _Portrait(face: widget.face, size: 54)),
        ),
        _title(SafetyCopy.reportPersonTitle(widget.name)),
        _copy(SafetyCopy.reportReviewer, top: 5, size: 13),
        Padding(
          padding: EdgeInsets.only(top: short ? 8 : 15, bottom: short ? 2 : 8),
          child: Column(children: [
            for (final r in ReportReason.values)
              _Reason(
                label: SafetyCopy.reason(r),
                on: r == reason,
                short: short,
                onTap: () => setState(() => _reason = r),
              ),
          ]),
        ),
        if (_writing)
          TextField(
            controller: _note,
            autofocus: true,
            minLines: 2,
            maxLines: 2,
            maxLength: SafetyCopy.reportNoteMax,
            cursorColor: Warm.cta,
            style: Warm.axField.copyWith(color: Warm.ink),
            decoration: InputDecoration(
              counterText: '',
              hintText: SafetyCopy.reportNote,
              hintStyle: Warm.axField.copyWith(color: Warm.axMuted),
              filled: true,
              fillColor: const Color(0xFFFFFDF9),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFD4C9BA)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Warm.cta, width: 2),
              ),
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: PanelTap(
              onTap: () => setState(() => _writing = true),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.add_rounded,
                      size: 17, color: Color(0xFF6B5748)),
                  const SizedBox(width: 7),
                  Text(SafetyCopy.addNote,
                      style: Warm.axSmall
                          .copyWith(color: const Color(0xFF6B5748))),
                ]),
              ),
            ),
          ),
        _Actions(
          narrow: MediaQuery.sizeOf(context).width <= 345,
          top: short ? 11 : 23,
          onCancel: () => _go(_Step.menu),
          main: SafetyCopy.reportSend,
          mainKey: const Key('person-report-send'),
          onMain: reason == null
              ? null
              : () => _pick(PersonPick.report,
                  report: ReportDraft(reason, note: _note.text.trim())),
        ),
      ],
    );
  }
}

// The step arrives from a little to the side at a third of its opacity
class _Slide extends StatelessWidget {
  final double from;
  final Widget child;

  const _Slide({super.key, required this.from, required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (_, t, c) => Opacity(
        opacity: 0.35 + 0.65 * t,
        child: Transform.translate(offset: Offset(from * (1 - t), 0), child: c),
      ),
      child: child,
    );
  }
}

class _Actions extends StatelessWidget {
  final bool narrow;
  final double top;
  final VoidCallback onCancel;
  final String main;
  final Key mainKey;
  final VoidCallback? onMain;

  const _Actions({
    required this.narrow,
    required this.onCancel,
    required this.main,
    required this.mainKey,
    required this.onMain,
    this.top = 23,
  });

  @override
  Widget build(BuildContext context) => PanelActions(
        quiet: SafetyCopy.cancel,
        onQuiet: onCancel,
        main: main,
        mainKey: mainKey,
        onMain: onMain,
        top: top,
        mainSize: narrow ? 13 : null,
      );
}

// The face lifted on a paper ring
class _Portrait extends StatelessWidget {
  final Widget Function(double size) face;
  final double size;

  const _Portrait({required this.face, required this.size});

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
                color: Color(0x123B281E), blurRadius: 2, offset: Offset(0, 1)),
            BoxShadow(color: Color(0xFFFFFEFA), spreadRadius: 3),
            BoxShadow(
                color: Color(0x25492507), blurRadius: 12, offset: Offset(0, 3)),
          ],
        ),
        child: face(size),
      );
}

class _Seal extends StatelessWidget {
  final double size;
  final Color color;
  final Color ink;
  final Widget child;

  const _Seal({
    required this.size,
    required this.color,
    required this.ink,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Warm.panel, width: 3),
        ),
        child: IconTheme(
          data: IconThemeData(color: ink),
          child: Center(child: child),
        ),
      );
}

// The crown moves from you to them, or the album print is cut from them
class _Change extends StatelessWidget {
  final bool owner;
  final AlbumModel album;
  final Widget Function(double size) face;
  final Widget Function(double size) myFace;

  const _Change({
    required this.owner,
    required this.album,
    required this.face,
    required this.myFace,
  });

  static const _move = Duration(milliseconds: 320);
  static const _seal = Duration(milliseconds: 490);

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final cover = printPhoto(context, album, 0);
    Widget ease(Duration d, Curve curve,
            Widget Function(double t, Widget? child) build, Widget child) =>
        still
            ? build(1, child)
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: d,
                curve: curve,
                builder: (_, t, c) => build(t, c),
                child: child,
              );

    final left = owner
        ? _Portrait(face: myFace, size: 64)
        : Container(
            width: 65,
            height: 73,
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(3),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x16281805),
                    blurRadius: 4,
                    offset: Offset(0, 2)),
                BoxShadow(
                    color: Color(0x16281805),
                    blurRadius: 14,
                    offset: Offset(0, 6)),
              ],
            ),
            child: cover == null
                ? const Center(
                    child: Icon(Icons.photo_album_outlined,
                        size: 23, color: Color(0xFF826B53)))
                : ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: Image.memory(cover,
                        fit: BoxFit.cover, gaplessPlayback: true),
                  ),
          );

    // The delay sits inside the seal's own timeline
    const sealCurve = Interval(70 / 490, 1, curve: Cubic(0.2, 0.78, 0.22, 1));

    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ease(
            _move,
            Curves.ease,
            (t, c) => Transform.translate(
              offset: Offset(owner ? 0 : 22 * (1 - t), 0),
              child: Transform.rotate(
                  angle: owner ? 0 : -9 * t * 3.141592653589793 / 180,
                  child: c),
            ),
            left,
          ),
          SvgPicture.string(owner ? _threadOwner : _threadCut,
              width: 66,
              height: 36,
              colorFilter: ColorFilter.mode(
                  owner ? const Color(0xFFA68765) : const Color(0xFFBF8D75),
                  BlendMode.srcIn)),
          ease(
            _move,
            Curves.ease,
            (t, c) => Transform.translate(
                offset: Offset(owner ? 0 : -22 * (1 - t), 0), child: c),
            Stack(clipBehavior: Clip.none, children: [
              _Portrait(face: face, size: 68),
              Positioned(
                right: -6,
                bottom: -5,
                child: ease(
                  _seal,
                  sealCurve,
                  (t, c) => owner
                      ? Transform.translate(
                          offset: Offset(-132 * (1 - t), 0),
                          child: Transform.rotate(
                              angle: -25 * (1 - t) * 3.141592653589793 / 180,
                              child: c))
                      : Transform.scale(scale: t, child: c),
                  owner
                      ? const _Seal(
                          size: 35,
                          color: Color(0xFF4B3020),
                          ink: Color(0xFFFFD397),
                          child:
                              _Svg(_crown, size: 18, color: Color(0xFFFFD397)))
                      : const _Seal(
                          size: 33,
                          color: Color(0xFFA54B35),
                          ink: Color(0xFFFFF7EE),
                          child:
                              _Svg(_minus, size: 18, color: Color(0xFFFFF7EE))),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

const _crown = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" '
    'stroke-linecap="round" stroke-linejoin="round" stroke-width="1.8">'
    '<path d="m3 6 5.3 4.2L12 4l3.7 6.2L21 6l-2 10H5zM6 20h12"/></svg>';

const _removePerson = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" '
    'stroke-linecap="round" stroke-width="1.8">'
    '<circle cx="9" cy="7.5" r="3.4"/>'
    '<path d="M2.5 19.5v-1c0-5.1 13-5.1 13 0v1H2.5ZM16.6 10h5"/></svg>';

const _minus = '<svg viewBox="0 0 16 16"><path d="M3 8h10" stroke="#000" '
    'stroke-width="2" stroke-linecap="round"/></svg>';

const _threadOwner = '<svg viewBox="0 0 66 36" fill="none" stroke="#000" '
    'stroke-width="1.8" stroke-linecap="round">'
    '<path d="M5 22 Q32 1 58 21" stroke-dasharray="1 5"/>'
    '<path d="m51 22 8 0 -2 -8" stroke-linejoin="round"/></svg>';

const _threadCut = '<svg viewBox="0 0 66 36" fill="none" stroke="#000" '
    'stroke-width="1.8" stroke-linecap="round">'
    '<path d="M4 19h15m28 0h15" stroke-dasharray="1 5"/>'
    '<path d="m29 13 8 12m0-12-8 12"/></svg>';

class _Svg extends StatelessWidget {
  final String svg;
  final double size;
  final Color color;

  const _Svg(this.svg, {required this.size, required this.color});

  @override
  Widget build(BuildContext context) => SvgPicture.string(svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn));
}

class _Shortcut extends StatelessWidget {
  final Widget icon;
  final String label;
  final bool alert;
  final VoidCallback? onTap;

  const _Shortcut({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.alert = false,
  });

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final color = off
        ? Warm.axMuted
        : alert
            ? Warm.axDanger
            : Warm.cta;
    return PanelTap(
      onTap: onTap,
      label: label,
      child: Opacity(
        opacity: off ? 0.7 : 1,
        child: Container(
          constraints: const BoxConstraints(minHeight: 82),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 3),
          decoration: BoxDecoration(
            color: Warm.axWash,
            borderRadius: BorderRadius.circular(20),
          ),
          child: IconTheme(
            data: IconThemeData(color: color),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                const SizedBox(height: 8),
                Text(label,
                    textAlign: TextAlign.center,
                    style: Warm.axSmall.copyWith(color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tiles extends StatelessWidget {
  final List<Widget> photos;

  const _Tiles(this.photos);

  @override
  Widget build(BuildContext context) {
    final shown = photos.take(3).toList();
    return SizedBox(
      height: 25,
      width: 30 + 21.0 * (shown.length - 1),
      child: Stack(clipBehavior: Clip.none, children: [
        for (var i = 0; i < shown.length; i++)
          Positioned(
            left: 21.0 * i,
            top: -2.5,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                border: Border.all(color: Warm.axWash, width: 2),
                borderRadius: BorderRadius.circular(9),
              ),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(7), child: shown[i]),
            ),
          ),
      ]),
    );
  }
}

class _AdminRow extends StatelessWidget {
  final Widget icon;
  final String label;
  final bool red;
  final VoidCallback onTap;

  const _AdminRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.red = false,
  });

  @override
  Widget build(BuildContext context) => PanelTap(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 53),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            icon,
            const SizedBox(width: 13),
            Expanded(
              child: Text(label,
                  textAlign: TextAlign.left,
                  style: Warm.axAdmin
                      .copyWith(color: red ? Warm.axDanger : Warm.ink)),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: Color(0xFFA39789)),
          ]),
        ),
      );
}

class _Quiet extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _Quiet({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => PanelTap(
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 7),
              Text(label,
                  style: Warm.axButton.copyWith(fontSize: 14, color: color)),
            ],
          ),
        ),
      );
}

class _Toggle extends StatelessWidget {
  final bool on;

  const _Toggle({required this.on});

  @override
  Widget build(BuildContext context) {
    final d = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 230);
    return AnimatedContainer(
      duration: d,
      width: 43,
      height: 26,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: on ? Warm.cta : const Color(0xFFCCC3B9),
        borderRadius: BorderRadius.circular(18),
      ),
      child: AnimatedAlign(
        duration: d,
        curve: Curves.ease,
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 20,
          height: 20,
          decoration: const BoxDecoration(
            color: Color(0xFFFFFEFA),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                  color: Color(0x283B281E),
                  blurRadius: 2,
                  offset: Offset(0, 1)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Reason extends StatelessWidget {
  final String label;
  final bool on;
  final bool short;
  final VoidCallback onTap;

  const _Reason({
    required this.label,
    required this.on,
    required this.short,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        selected: on,
        child: PanelTap(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            constraints: BoxConstraints(minHeight: short ? 44 : 45),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: on ? Warm.axWash : Warm.axWash.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(children: [
              Expanded(
                child: Text(label,
                    textAlign: TextAlign.left, style: Warm.axReason),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 21,
                height: 21,
                decoration: BoxDecoration(
                  color: on ? Warm.cta : Warm.cta.withValues(alpha: 0),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: on ? Warm.cta : const Color(0xFFCEC4B7),
                      width: 1.5),
                ),
                child: on
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white)
                    : null,
              ),
            ]),
          ),
        ),
      );
}

// Pending invite: the letter, and who won't be able to join
Future<bool> confirmCancelInvite(BuildContext context,
        {required String albumTitle}) async =>
    await showPanel<bool>(
      context,
      (context) => PanelBody(
        child: Column(children: [
          const GinkgoLetter(width: 108),
          Text(AlbumCopy.cancelInviteTitle,
              textAlign: TextAlign.center, style: Warm.axTitle),
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(AlbumCopy.cancelInviteBody(albumTitle),
                  textAlign: TextAlign.center, style: Warm.axCopy),
            ),
          ),
          PanelActions(
            quiet: AlbumCopy.keepInvite,
            onQuiet: () => Navigator.of(context).pop(false),
            main: AlbumCopy.cancelInvite,
            mainKey: const Key('invite-cancel-confirm'),
            onMain: () => Navigator.of(context).pop(true),
          ),
        ]),
      ),
    ) ??
    false;
