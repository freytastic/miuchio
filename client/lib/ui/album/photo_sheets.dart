import 'package:flutter/material.dart';
import 'package:miuchio/domain/safety/reporter.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/create/glass_sheet.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:miuchio/ui/widgets/warm_field.dart';

import 'album_copy.dart';
import 'album_stats.dart';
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
  required String confirm,
  required String cancel,
}) async =>
    await _paperSheet<bool>(
      context,
      (_) => _ConfirmSheet(
        keyPrefix: key,
        title: title,
        body: body,
        confirm: confirm,
        cancel: cancel,
      ),
    ) ??
    false;

// Null when dismissed
Future<ReportDraft?> askPhotoReport(BuildContext context) =>
    _paperSheet<ReportDraft>(context, (_) => const _ReportSheet());

// Glass over the photo, which stays in view behind it
Future<void> showPhotoDetails(
  BuildContext context, {
  required MediaRecord record,
  required Widget face,
  required String? name,
  required bool mine,
  required String album,
  required String position,
  VoidCallback? onReport,
  DateTime? now,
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
        onReport: onReport,
        now: now,
      ),
      background: Colors.transparent,
    );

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
  const months = [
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
  if (days < 365 && local.year == today.year) {
    return '${local.day} ${months[local.month - 1]}';
  }
  return '${local.day} ${months[local.month - 1]} ${local.year}';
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
  final String confirm;
  final String cancel;

  const _ConfirmSheet({
    required this.keyPrefix,
    required this.title,
    required this.body,
    required this.confirm,
    required this.cancel,
  });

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
            const SizedBox(height: 22),
            WarmButton(
              key: Key('$keyPrefix-confirm'),
              label: confirm,
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 6),
            PressableScale(
              key: Key('$keyPrefix-keep'),
              onTap: () => Navigator.of(context).pop(false),
              child: SizedBox(
                height: 46,
                child: Center(
                  child: Text(cancel,
                      style: Warm.acBtnQuiet.copyWith(fontSize: 15)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuietButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _QuietButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => PressableScale(
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Center(
            child: Text(label, style: Warm.acBtnQuiet.copyWith(fontSize: 15)),
          ),
        ),
      );
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet();

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final TextEditingController _note = TextEditingController();
  ReportReason? _reason;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grab(),
              const SizedBox(height: 20),
              Text(SafetyCopy.reportPhotoTitle, style: Warm.cardTitle),
              const SizedBox(height: 4),
              Text(SafetyCopy.reportAsk, style: Warm.note),
              const SizedBox(height: 8),
              for (final r in ReportReason.values)
                PressableScale(
                  key: Key('report-${r.code}'),
                  onTap: () => setState(() => _reason = r),
                  child: SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        Expanded(
                            child: Text(SafetyCopy.reason(r),
                                style: Warm.rowTitle)),
                        Icon(
                          r == reason
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: r == reason ? Warm.ink : Warm.inkFaint,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              WarmField(
                key: const Key('report-note'),
                controller: _note,
                label: SafetyCopy.reportNote,
                maxLength: SafetyCopy.reportNoteMax,
                textInputAction: TextInputAction.done,
              ),
              const SizedBox(height: 14),
              Text(SafetyCopy.reportPhotoConsent, style: Warm.meta),
              const SizedBox(height: 18),
              WarmButton(
                key: const Key('report-send'),
                label: SafetyCopy.reportSend,
                onTap: reason == null
                    ? null
                    : () => Navigator.of(context)
                        .pop(ReportDraft(reason, note: _note.text)),
              ),
              const SizedBox(height: 6),
              _QuietButton(
                label: SafetyCopy.cancel,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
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
  final VoidCallback? onReport;
  final DateTime? now;

  const _DetailsSheet({
    required this.record,
    required this.face,
    required this.name,
    required this.mine,
    required this.album,
    required this.position,
    this.onReport,
    this.now,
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
                        Text(
                          formatPhotoDay(record.createdAt, now: now),
                          style: const TextStyle(
                              fontSize: 13, color: Warm.glassInkSoft),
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
              if (onReport != null) ...[
                const SizedBox(height: 18),
                PressableScale(
                  key: const Key('photo-details-report'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onReport!();
                  },
                  child: const SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        Icon(Icons.flag_outlined,
                            size: 17, color: Warm.glassInkSoft),
                        SizedBox(width: 8),
                        Text(SafetyCopy.reportPhotoAction,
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
