import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_parts.dart';
import 'package:miuchio/ui/backup/restore_prints.dart';
import 'package:miuchio/ui/backup/start_over_screen.dart';
import 'package:miuchio/ui/screens/account_conflict_screens.dart'
    show ScreenAction;
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// New identity keys cannot recover album keys lost with the old installation,
// and an account with a backup gets WelcomeBackScreen instead
class KeysLostScreen extends StatefulWidget {
  final ScreenAction onSignIn;

  const KeysLostScreen({super.key, required this.onSignIn});

  @override
  State<KeysLostScreen> createState() => _KeysLostScreenState();
}

class _KeysLostScreenState extends State<KeysLostScreen> {
  String? _account;

  @override
  void initState() {
    super.initState();
    StorageService().getEmail().then((e) {
      if (mounted) setState(() => _account = e);
    });
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Warm.overlayOnGround,
        child: Scaffold(
          backgroundColor: Warm.ground,
          body: SafeArea(
            child: CustomScrollView(
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(36, 36, 36, 20),
                    child: Column(
                      children: [
                        const RestorePrints(
                          develop: kAlwaysDismissedAnimation,
                          badge: PrintBadge(icon: Icons.smartphone_outlined),
                        ),
                        const SizedBox(height: 14),
                        Text(BackupCopy.lockedTitle, style: Warm.welcomeTitle),
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 272),
                          child: Text(BackupCopy.lockedLead,
                              textAlign: TextAlign.center,
                              style: Warm.pageLead),
                        ),
                        if (_account case final a?) ...[
                          const SizedBox(height: 16),
                          Text(a, style: Warm.version.copyWith(fontSize: 13)),
                        ],
                        const Spacer(),
                        WarmButton(
                          label: BackupCopy.haveIt,
                          width: double.infinity,
                          onTap: () =>
                              _push(_BringThemHere(onSignIn: widget.onSignIn)),
                        ),
                        const SizedBox(height: 4),
                        WarmTextButton(
                          label: BackupCopy.dontHaveIt,
                          onTap: () => _push(const StartOverScreen()),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Backup turned on there makes this phone a restore, not a dead end
class _BringThemHere extends StatelessWidget {
  final ScreenAction onSignIn;

  const _BringThemHere({required this.onSignIn});

  static const _icons = [
    Icons.smartphone_outlined,
    Icons.vpn_key_outlined,
    Icons.lock_outline_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: BackupCopy.bringTitle,
      lead: BackupCopy.bringLead,
      body: [
        const SizedBox(height: 28),
        StoneList([
          for (var i = 0; i < BackupCopy.bringSteps.length; i++)
            (
              lead: StepNumber(i + 1),
              text: BackupCopy.bringSteps[i],
              color: null,
              tail: _icons[i],
            ),
        ]),
      ],
      foot: [
        WarmButton(
          label: BackupCopy.backToSignIn,
          onTap: () => onSignIn(context),
        ),
      ],
    );
  }
}
