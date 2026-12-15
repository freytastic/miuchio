import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/restore_prints.dart';
import 'package:miuchio/ui/backup/restore_screen.dart';
import 'package:miuchio/ui/backup/start_over_screen.dart';
import 'package:miuchio/ui/screens/account_conflict_screens.dart'
    show ScreenAction;
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// The keys lost screen for an account that has a backup
class WelcomeBackScreen extends StatefulWidget {
  final String userId;
  final ScreenAction onOldPhone;

  const WelcomeBackScreen({
    super.key,
    required this.userId,
    required this.onOldPhone,
  });

  @override
  State<WelcomeBackScreen> createState() => _WelcomeBackScreenState();
}

class _WelcomeBackScreenState extends State<WelcomeBackScreen> {
  String? _account;

  @override
  void initState() {
    super.initState();
    StorageService().getEmail().then((e) {
      if (mounted) setState(() => _account = e);
    });
  }

  Future<void> _oldPhone() async {
    final ok = await confirmSheet(
      context,
      key: 'old-phone',
      title: BackupCopy.oldPhoneTitle,
      body: BackupCopy.oldPhoneBody,
      confirm: BackupCopy.gotIt,
      cancel: BackupCopy.back,
    );
    if (ok && mounted) widget.onOldPhone(context);
  }

  Future<void> _lostCode() async {
    final ok = await confirmSheet(
      context,
      key: 'lost-code',
      title: BackupCopy.lostTitle,
      body: BackupCopy.lostBody,
      confirm: BackupCopy.startOver,
      cancel: BackupCopy.keepLooking,
    );
    if (ok && mounted) {
      unawaited(Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const StartOverScreen())));
    }
  }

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
                          badge: PrintBadge(),
                        ),
                        const SizedBox(height: 14),
                        Text(BackupCopy.welcomeTitle, style: Warm.welcomeTitle),
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 272),
                          child: Text(BackupCopy.welcomeLead,
                              textAlign: TextAlign.center,
                              style: Warm.pageLead),
                        ),
                        if (_account case final a?) ...[
                          const SizedBox(height: 16),
                          Text(a, style: Warm.version.copyWith(fontSize: 13)),
                        ],
                        const Spacer(),
                        WarmButton(
                          label: BackupCopy.useCode,
                          width: double.infinity,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) =>
                                      RestoreScreen(userId: widget.userId))),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            WarmTextButton(
                                label: BackupCopy.oldPhone, onTap: _oldPhone),
                            WarmTextButton(
                                label: BackupCopy.lostCode, onTap: _lostCode),
                          ],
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
