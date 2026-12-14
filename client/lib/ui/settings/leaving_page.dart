import 'dart:async';

import 'package:flutter/material.dart';
import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/album_panels.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:provider/provider.dart';

import 'prefs_page.dart';
import 'settings_copy.dart';

// The default the leave panel starts from
class LeavingPage extends StatefulWidget {
  const LeavingPage({super.key});

  @override
  State<LeavingPage> createState() => _LeavingPageState();
}

class _LeavingPageState extends State<LeavingPage> {
  bool _saving = false;
  List<MediaRecord> _yours = const [];
  List<MediaRecord> _others = const [];

  @override
  void initState() {
    super.initState();
    _loadPhotos();
  }

  // The newest thumbnails this phone already shows, only from albums opened
  Future<void> _loadPhotos() async {
    final MediaCatalog catalog;
    try {
      catalog = context.read<MediaCatalog>();
    } catch (_) {
      return;
    }
    final safety = context.read<SafetyStore?>();
    // Most recently active albums first, stopping once every slot is filled
    final albums = [...context.read<AppState>().albums]..sort((a, b) =>
        (b.latestActivityAt ?? b.createdAt)
            .compareTo(a.latestActivityAt ?? a.createdAt));
    const wantYours = 2, wantOthers = 3, page = 30;
    final yours = <MediaRecord>[];
    final others = <MediaRecord>[];
    bool full() => yours.length >= wantYours && others.length >= wantOthers;
    for (final a in albums) {
      if (full()) break;
      if (safety?.accepted(a.id) == false) continue;
      // A page at a time in the album's own order, newest first
      for (var offset = 0; !full(); offset += page) {
        final rows = await catalog.listRecordsForAlbum(a.id,
            limit: page, offset: offset);
        for (final r in rows) {
          if (!r.hasThumb) continue;
          if (r.uploaderToken == a.memberToken) {
            if (yours.length < wantYours) yours.add(r);
          } else if (others.length < wantOthers) {
            others.add(r);
          }
          if (full()) break;
        }
        // Corrupt rows are skipped, so only an empty page ends the album
        if (rows.isEmpty) break;
      }
    }
    if (!mounted) return;
    setState(() {
      _yours = yours;
      _others = others;
    });
  }

  Widget? _thumb(List<MediaRecord> records, int i) {
    if (i >= records.length) return null;
    final MediaCacheManager cache;
    try {
      cache = context.read<MediaCacheManager>();
    } catch (_) {
      return null;
    }
    return EncryptedThumbnail(record: records[i], cache: cache);
  }

  Future<void> _set(bool delete) async {
    if (_saving) return;
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final was = state.deleteMediaOnLeave;
    setState(() => _saving = true);
    state.setDeleteMediaOnLeave(delete);
    final saved = await UserService().setDeleteMediaOnLeave(delete);
    if (!saved) {
      state.setDeleteMediaOnLeave(was);
      messenger.showSnackBar(const SnackBar(
        content: Text(SettingsCopy.saveFailed),
        behavior: SnackBarBehavior.floating,
      ));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final delete = context.select<AppState, bool>((s) => s.deleteMediaOnLeave);
    return PrefsPage(
      title: SettingsCopy.leavingTitle,
      children: [
        const PrefsLead(SettingsCopy.leavingLead),
        _LeaveExample(
          remove: delete,
          photos: [
            _thumb(_others, 0),
            _thumb(_others, 1),
            _thumb(_others, 2),
            _thumb(_yours, 0),
            _thumb(_yours, 1),
          ],
        ),
        KeepDeleteSegment(delete: delete, onChanged: _set, roomy: true),
        Padding(
          padding: const EdgeInsets.fromLTRB(5, 22, 5, 0),
          child: Column(children: [
            Text(delete ? SettingsCopy.leaveWith : SettingsCopy.leaveStay,
                textAlign: TextAlign.center, style: Warm.prefsH2),
            const SizedBox(height: 7),
            // Three lines held so the help below never jumps
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: 14 * 1.48 * 3),
              child: Text(
                  delete
                      ? SettingsCopy.leaveWithBody
                      : SettingsCopy.leaveStayBody,
                  textAlign: TextAlign.center,
                  style: Warm.prefsLead.copyWith(fontSize: 14)),
            ),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 30),
          child: Column(children: [
            PrefsMore(
                title: SettingsCopy.eachTime, body: SettingsCopy.eachTimeBody),
            PrefsMore(
                title: SettingsCopy.deleteAccount,
                body: SettingsCopy.deleteAccountBody),
          ]),
        ),
      ],
    );
  }
}

typedef _Spot = ({double x, double y, double tilt, bool yours});

// A small pile of prints. Deleting slides yours out and closes the gap
class _LeaveExample extends StatelessWidget {
  final bool remove;
  final List<Widget?> photos;

  const _LeaveExample({required this.remove, required this.photos});

  static const List<_Spot> _spots = [
    (x: -93, y: 9, tilt: -15, yours: false),
    (x: 92, y: 11, tilt: 14, yours: false),
    (x: 0, y: -9, tilt: 1, yours: false),
    (x: -40, y: 17, tilt: -8, yours: true),
    (x: 41, y: 20, tilt: 7, yours: true),
  ];

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        height: 203,
        margin: const EdgeInsets.only(top: 21, bottom: 24),
        child: LayoutBuilder(
          builder: (context, box) {
            final width = (box.maxWidth * 0.24).clamp(0.0, 99.0);
            return Stack(
              alignment: Alignment.center,
              children: [
                for (var i = 0; i < _spots.length; i++)
                  _ExamplePrint(
                    spot: _spots[i],
                    middle: i == 2,
                    remove: remove,
                    width: width,
                    photo: photos[i],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ExamplePrint extends StatefulWidget {
  final _Spot spot;
  final bool middle;
  final bool remove;
  final double width;
  final Widget? photo;

  const _ExamplePrint({
    required this.spot,
    required this.middle,
    required this.remove,
    required this.width,
    required this.photo,
  });

  @override
  State<_ExamplePrint> createState() => _ExamplePrintState();
}

class _ExamplePrintState extends State<_ExamplePrint>
    with SingleTickerProviderStateMixin {
  late final _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    value: widget.remove ? 1 : 0,
  );
  late final _curve =
      CurvedAnimation(parent: _move, curve: const Cubic(0.23, 0.82, 0.24, 1));
  Timer? _wait;

  @override
  void didUpdateWidget(_ExamplePrint old) {
    super.didUpdateWidget(old);
    if (old.remove == widget.remove) return;
    _wait?.cancel();
    final to = widget.remove ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _move.value = to;
      return;
    }
    // The others close the gap a beat after yours start to go
    if (widget.remove && !widget.spot.yours) {
      _wait =
          Timer(const Duration(milliseconds: 100), () => _move.animateTo(to));
    } else {
      _move.animateTo(to);
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _curve.dispose();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.spot;
    final (x, y, tilt, scale) = s.yours
        ? (s.x * 1.2, 72.0, s.tilt * 2, 0.78)
        : (s.x * 0.73, widget.middle ? 3.0 : 11.0, s.tilt * 0.72, 1.0);
    final w = widget.width;
    final print = Container(
      width: w,
      height: w * 372 / 300,
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF9),
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [
          BoxShadow(
              color: Color(0x1C291708), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(
              color: Color(0x17291708), blurRadius: 9, offset: Offset(0, 4)),
          BoxShadow(
              color: Color(0x10291708), blurRadius: 22, offset: Offset(0, 14)),
        ],
      ),
      child: Column(children: [
        AspectRatio(
          aspectRatio: 260 / 278,
          child: ClipRect(
            child: widget.photo ?? const ColoredBox(color: Color(0xFFECE6DC)),
          ),
        ),
        if (s.yours)
          Expanded(
            child: Center(child: Text(AlbumCopy.you, style: Warm.prefsYou)),
          ),
      ]),
    );
    return AnimatedOpacity(
      opacity: s.yours && widget.remove ? 0 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.ease,
      child: AnimatedBuilder(
        animation: _curve,
        builder: (_, child) {
          final t = _curve.value;
          double lerp(double a, double b) => a + (b - a) * t;
          return FractionalTranslation(
            translation: Offset(lerp(s.x, x) / 100, lerp(s.y, y) / 100),
            child: Transform.rotate(
              angle: lerp(s.tilt, tilt) * 3.141592653589793 / 180,
              child: Transform.scale(scale: lerp(1, scale), child: child),
            ),
          );
        },
        child: RepaintBoundary(child: print),
      ),
    );
  }
}
