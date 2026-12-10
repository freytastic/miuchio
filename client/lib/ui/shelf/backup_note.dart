import 'package:flutter/material.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/ui/settings/backup_copy.dart';
import 'package:miuchio/ui/settings/backup_page.dart';
import 'package:miuchio/ui/settings/backup_setup_screen.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kDismissedKey = 'miuchio.backup.note_dismissed';

// Suggests backup until it is on or dismissed, and always shows a problem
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
                      Warm.pagePad, 18, Warm.pagePad, 0),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
                    decoration: BoxDecoration(
                      gradient: Warm.stoneFill,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: Warm.stoneShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                                problem
                                    ? Icons.cloud_off_outlined
                                    : Icons.cloud_outlined,
                                size: 18,
                                color: problem ? Warm.warn : Warm.inkSoft),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                  problem
                                      ? BackupCopy.noteAttention
                                      : BackupCopy.noteOff,
                                  style: Warm.rowTitle.copyWith(fontSize: 14)),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (suggest)
                              WarmTextButton(
                                  label: BackupCopy.notNow, onTap: _dismiss),
                            WarmTextButton(
                              label:
                                  problem ? BackupCopy.open : BackupCopy.turnOn,
                              color: Warm.ink,
                              onTap: () => _open(problem
                                  ? const BackupPage()
                                  : const BackupSetupScreen()),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}
