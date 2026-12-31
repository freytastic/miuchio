import 'package:flutter/material.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/create/glass_sheet.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

import 'album_copy.dart';
import 'album_stats.dart';
import 'photo_times.dart';
import 'safety_copy.dart';

Future<T?> _paperSheet<T>(BuildContext context, WidgetBuilder builder,
    {Color background = Warm.paper}) {
  // Keep sheets above the transparent peek route
  final navigator = Navigator.of(context, rootNavigator: true);
  final labels = MaterialLocalizations.of(context);
  return navigator.push(_PaperSheetRoute<T>(
    builder: builder,
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: labels.scrimLabel,
    barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
    backgroundColor: background,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
  ));
}

class _PaperSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _PaperSheetRoute({
    required super.builder,
    required super.capturedThemes,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    required super.backgroundColor,
    required super.isScrollControlled,
    required super.shape,
  });

  double _dragFrom = 0;

  void _close() {
    if (isCurrent) navigator?.pop();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      NotificationListener<OverscrollNotification>(
        onNotification: (n) {
          if (n.overscroll < 0 && n.dragDetails != null) _close();
          return false;
        },
        child: super.buildPage(context, animation, secondaryAnimation),
      );

  @override
  Widget buildModalBarrier() => GestureDetector(
        onVerticalDragStart: (d) => _dragFrom = d.globalPosition.dy,
        onVerticalDragEnd: (d) {
          if (d.globalPosition.dy - _dragFrom > 24 ||
              (d.primaryVelocity ?? 0) > 300) {
            _close();
          }
        },
        child: super.buildModalBarrier(),
      );
}

Future<bool> confirmSheet(
  BuildContext context, {
  required String key,
  required String title,
  required String body,
  Widget? detail,
  required String confirm,
  required String cancel,
}) async =>
    await confirmPick(context,
        key: key,
        title: title,
        body: body,
        detail: detail,
        confirm: confirm,
        cancel: cancel) ==
    Confirmed.yes;

enum Confirmed { yes, also }

// The confirm sheet with room for a second, wider choice. Null keeps things
// as they are
Future<Confirmed?> confirmPick(
  BuildContext context, {
  required String key,
  required String title,
  required String body,
  Widget? detail,
  required String confirm,
  String? also,
  required String cancel,
}) =>
    _paperSheet<Confirmed>(
      context,
      (_) => _ConfirmSheet(
        keyPrefix: key,
        title: title,
        body: body,
        detail: detail,
        confirm: confirm,
        also: also,
        cancel: cancel,
      ),
    );

// Glass over the photo, which stays in view behind it
Future<void> showPhotoDetails(
  BuildContext context, {
  required MediaRecord record,
  required Widget face,
  required String? name,
  required bool mine,
  required String album,
  required String position,
  required PhotoTimes times,
  VoidCallback? onAsk,
}) =>
    _paperSheet<void>(
      context,
      (_) => _DetailsSheet(
        record: record,
        face: face,
        name: name,
        mine: mine,
        album: album,
        position: position,
        times: times,
        onAsk: onAsk,
      ),
      background: Colors.transparent,
    );

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String formatFullDay(DateTime at) {
  final local = at.toLocal();
  return '${_weekdays[local.weekday - 1]}, '
      '${local.day} ${_months[local.month - 1]} ${local.year}';
}

String formatPhotoDay(DateTime at, {DateTime? now}) {
  // Server times parse as UTC, so a late night upload read in UTC days
  // lands on the previous calendar day
  final local = at.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  final days = DateTime(today.year, today.month, today.day)
      .difference(DateTime(local.year, local.month, local.day))
      .inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 365 && local.year == today.year) {
    return '${local.day} ${_months[local.month - 1]}';
  }
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}

class _Grab extends StatelessWidget {
  const _Grab();

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: Warm.inkGhost,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}

class _ConfirmSheet extends StatelessWidget {
  final String keyPrefix;
  final String title;
  final String body;
  final Widget? detail;
  final String confirm;
  final String? also;
  final String cancel;

  const _ConfirmSheet({
    required this.keyPrefix,
    required this.title,
    required this.body,
    required this.detail,
    required this.confirm,
    required this.also,
    required this.cancel,
  });

  static Widget _quiet(String key, String label, VoidCallback onTap,
          {Color? color}) =>
      PressableScale(
        key: Key(key),
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Center(
            child: Text(label,
                style: Warm.acBtnQuiet.copyWith(fontSize: 15, color: color)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Grab(),
            const SizedBox(height: 20),
            Text(title, style: Warm.cardTitle),
            const SizedBox(height: 6),
            Text(body, style: Warm.note),
            if (detail != null)
              Flexible(child: SingleChildScrollView(child: detail)),
            const SizedBox(height: 22),
            WarmButton(
              key: Key('$keyPrefix-confirm'),
              label: confirm,
              onTap: () => Navigator.of(context).pop(Confirmed.yes),
            ),
            const SizedBox(height: 6),
            if (also case final also?)
              _quiet('$keyPrefix-also', also,
                  () => Navigator.of(context).pop(Confirmed.also),
                  color: Warm.warn),
            _quiet(
                '$keyPrefix-keep', cancel, () => Navigator.of(context).pop()),
          ],
        ),
      ),
    );
  }
}

class _DetailsSheet extends StatelessWidget {
  final MediaRecord record;
  final Widget face;
  final String? name;
  final bool mine;
  final String album;
  final String position;
  final PhotoTimes times;
  final VoidCallback? onAsk;

  const _DetailsSheet({
    required this.record,
    required this.face,
    required this.name,
    required this.mine,
    required this.album,
    required this.position,
    required this.times,
    this.onAsk,
  });

  static String formatOf(MediaRecord record) {
    final mime = record.mimeType;
    if (mime == null || !mime.contains('/')) {
      return record.mediaType == 'video' ? 'Video' : 'Photo';
    }
    final sub = mime.split('/').last.toUpperCase();
    return sub == 'JPG' ? 'JPEG' : sub;
  }

  @override
  Widget build(BuildContext context) {
    final who = mine ? AlbumCopy.you : name ?? AlbumCopy.unknownMember;
    return GlassPanel(
      key: const Key('photo-details'),
      radius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Warm.glassHairlineStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  face,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          who,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Warm.glassInk,
                          ),
                        ),
                        const SizedBox(height: 1),
                        ListenableBuilder(
                          listenable: times,
                          builder: (context, _) => Text(
                            times.full(context, record),
                            style: const TextStyle(
                                fontSize: 13, color: Warm.glassInkSoft),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _Fact(label: AlbumCopy.factAlbum, value: album),
              _Fact(label: AlbumCopy.factPosition, value: position),
              _Fact(
                label: AlbumCopy.factFile,
                value: '${formatOf(record)} · '
                    '${AlbumStats.formatBytes(AlbumStats.storedBytes(record))}',
              ),
              if (record.mediaType == 'photo')
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(
                    color: const Color(0x14FFFFFF),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(children: [
                    Icon(Icons.lock_outline_rounded,
                        size: 16, color: _detailSoft),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(AlbumCopy.privateNote,
                          style: TextStyle(
                              fontSize: 13, height: 1.4, color: _detailSoft)),
                    ),
                  ]),
                ),
              if (onAsk != null) ...[
                const SizedBox(height: 18),
                PressableScale(
                  key: const Key('photo-details-ask'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onAsk!();
                  },
                  child: const SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        Icon(Icons.flag_outlined,
                            size: 17, color: Warm.glassInkSoft),
                        SizedBox(width: 8),
                        Text(SafetyCopy.askOwnerAction,
                            style: TextStyle(
                                fontSize: 14, color: Warm.glassInkSoft)),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

const _detailSoft = Color(0x75FFFFFF);

// One line of the details: what it is on the left, the value on the right
class _Fact extends StatelessWidget {
  final String label;
  final String value;

  const _Fact({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1FFFFFFF))),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(label,
                style: const TextStyle(fontSize: 14, color: _detailSoft)),
            const SizedBox(width: 16),
            const Spacer(),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.69),
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  fontVariations: [FontVariation('wght', 520)],
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
