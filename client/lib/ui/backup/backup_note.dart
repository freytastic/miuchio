import 'package:flutter/material.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_page.dart';
import 'package:miuchio/ui/backup/backup_setup_screen.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kDismissedKey = 'miuchio.backup.note_dismissed';

// One row under the shelf headline. Suggests backup until it is on or
// dismissed, and always shows a problem
class BackupNote extends StatefulWidget {
  const BackupNote({super.key});

  @override
  State<BackupNote> createState() => _BackupNoteState();
}

class _BackupNoteState extends State<BackupNote> {
  // Unknown until read, so the suggestion never flashes for someone who
  // dismissed it
  bool? _dismissed;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final dismissed = p.getBool(_kDismissedKey) ?? false;
      if (mounted) setState(() => _dismissed = dismissed);
    });
  }

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    await (await SharedPreferences.getInstance()).setBool(_kDismissedKey, true);
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final writer = context.read<BackupWriter?>();
    if (writer == null) return const SizedBox.shrink();
    return StreamBuilder<BackupStatus>(
      stream: writer.statuses,
      initialData: writer.status,
      builder: (context, snap) {
        final status = snap.data ?? BackupStatus.loading;
        final suggest = status == BackupStatus.off && _dismissed == false;
        final problem = status == BackupStatus.attention;
        return AnimatedSize(
          duration: Warm.quick,
          curve: Warm.easeOut,
          alignment: Alignment.topCenter,
          child: !suggest && !problem
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(
                      Warm.pagePad, 16, Warm.pagePad, 0),
                  child: _Row(
                    problem: problem,
                    onTap: () => _open(problem
                        ? const BackupPage()
                        : const BackupSetupScreen()),
                    onDismiss: suggest ? _dismiss : null,
                  ),
                ),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  final bool problem;
  final VoidCallback onTap;
  final VoidCallback? onDismiss;

  const _Row({required this.problem, required this.onTap, this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final color = problem ? Warm.warn : Warm.ink;
    return PressableScale(
      onTap: onTap,
      child: Container(
        height: 46,
        padding: const EdgeInsets.only(left: 14, right: 4),
        decoration: BoxDecoration(
          color: Warm.stoneTop,
          borderRadius: BorderRadius.circular(14),
          boxShadow: Warm.stoneShadow,
        ),
        child: Row(
          children: [
            Icon(problem ? Icons.cloud_off_outlined : Icons.vpn_key_outlined,
                size: 18, color: problem ? Warm.warn : Warm.inkSoft),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                problem ? BackupCopy.noteAttention : BackupCopy.noteOff,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Warm.rowTitle.copyWith(fontSize: 14, color: color),
              ),
            ),
            if (onDismiss case final dismiss?)
              Semantics(
                button: true,
                label: BackupCopy.notNow,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: dismiss,
                  child: const SizedBox(
                    width: 38,
                    height: 46,
                    child: Icon(Icons.close_rounded,
                        size: 16, color: Warm.inkFaint),
                  ),
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.chevron_right_rounded,
                    size: 18, color: Warm.inkSoft),
              ),
          ],
        ),
      ),
    );
  }
}
