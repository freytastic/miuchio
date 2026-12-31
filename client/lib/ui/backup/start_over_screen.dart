import 'package:flutter/material.dart';
import 'package:miuchio/domain/account/account_deletion.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_parts.dart';
import 'package:miuchio/ui/screens/account_deletion_screen.dart';
import 'package:miuchio/ui/settings/keep_or_delete.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

// Deleting from a phone that lost its keys. Album names can't be read here,
// so shared albums are a count, and the button itself says they go for
// everyone
class StartOverScreen extends StatefulWidget {
  const StartOverScreen({super.key});

  @override
  State<StartOverScreen> createState() => _StartOverScreenState();
}

class _StartOverScreenState extends State<StartOverScreen> {
  late final AccountDeletion _deletion = context.read<AccountDeletion>();
  DeletionPlan? _plan;
  bool _failed = false;
  // The plan moved after it was shown, so it is shown again before deleting
  bool _changed = false;
  bool _deleting = false;
  LeaveChoice _choice = LeaveChoice.everything;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _failed = false;
      _plan = null;
      _choice = LeaveChoice.everything;
    });
    try {
      final plan = await _deletion.plan();
      if (mounted) setState(() => _plan = plan);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _delete() async {
    final plan = _plan;
    if (plan == null || _deleting) return;
    final root = Navigator.of(context, rootNavigator: true);
    setState(() => _deleting = true);
    // The deletion screen owns the outcome from here, including a lost response
    final result = await root.push<DeletionResult>(MaterialPageRoute(
      builder: (_) => AccountDeletionScreen(
          deletion: _deletion, plan: plan, choice: _choice),
    ));
    if (!mounted) return;
    setState(() => _deleting = false);
    // A finished deletion replaces the route stack and returns null
    if (result == null) return;
    if (result == DeletionResult.planChanged) {
      _changed = true;
      await _load();
      return;
    }
    if (mounted) backupSay(context, BackupCopy.notDeleted);
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final shared = plan?.shared.length ?? 0;
    return StepPage(
      title: BackupCopy.startOverTitle,
      lead: _changed ? BackupCopy.startOverChanged : BackupCopy.startOverLead,
      body: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 30, 0, 10),
          child: Text(BackupCopy.deletedForGood,
              style: Warm.sectionLabel.copyWith(fontSize: 12)),
        ),
        StoneList([
          (
            lead: const Icon(Icons.photo_library_outlined,
                size: 19, color: Warm.inkSoft),
            text: BackupCopy.lostAlbums,
            color: null,
            tail: null,
          ),
          if (shared > 0)
            (
              lead: const Icon(Icons.people_outline_rounded,
                  size: 19, color: Warm.warn),
              text: BackupCopy.lostShared(shared),
              color: Warm.warn,
              tail: null,
            ),
          (
            lead: const Icon(Icons.person_outline_rounded,
                size: 19, color: Warm.inkSoft),
            text: BackupCopy.lostAccount,
            color: null,
            tail: null,
          ),
        ]),
        if (plan != null && plan.left.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 28, 2, 12),
            child: DeletionChoices(
              staying: plan.left.length,
              choice: _choice,
              onChanged:
                  _deleting ? (_) {} : (c) => setState(() => _choice = c),
            ),
          ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                    child: Text(BackupCopy.planFailed, style: Warm.pageSoft)),
                WarmTextButton(label: BackupCopy.tryAgain, onTap: _load),
              ],
            ),
          ),
      ],
      foot: [
        WarmButton(
          label: shared > 0
              ? BackupCopy.deleteForEveryone
              : BackupCopy.deleteAndStartOver,
          busy: _deleting || (plan == null && !_failed),
          onTap: plan == null ? null : _delete,
        ),
        const SizedBox(height: 4),
        Center(
          child: WarmTextButton(
            label: BackupCopy.keepAccount,
            onTap: _deleting ? null : () => Navigator.of(context).maybePop(),
          ),
        ),
      ],
    );
  }
}
