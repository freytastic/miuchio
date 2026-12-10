import 'dart:async';

import 'package:flutter/material.dart';
import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/ui/screens/landing_screen.dart';
import 'package:miuchio/ui/settings/backup_copy.dart';
import 'package:miuchio/ui/settings/settings_page.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:miuchio/ui/widgets/warm_field.dart';
import 'package:provider/provider.dart';

// Opened from the keys lost screen for an account that has a backup
class RestoreScreen extends StatefulWidget {
  final String userId;

  const RestoreScreen({super.key, required this.userId});

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final restorer = context.read<BackupRestorer>();
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await restorer.restore(userId: widget.userId, typed: _code.text);
      _code.clear();
      // Normal startup runs from the top with the restored keys
      unawaited(navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const LandingPage()),
        (_) => false,
      ));
    } on RestoreFailed catch (e) {
      final error = BackupCopy.restoreProblem(e.problem);
      if (mounted) setState(() => _error = error);
    } catch (_) {
      if (mounted) setState(() => _error = BackupCopy.restoreFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: SettingsPage(
          title: BackupCopy.restoreTitle,
          glyph: Icons.cloud_download_outlined,
          children: [
            const SettingsLead(BackupCopy.restoreLead),
            const SizedBox(height: 26),
            WarmField(
              controller: _code,
              label: BackupCopy.codeField,
              autocorrect: false,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _busy ? null : _restore(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(_error!,
                    style: Warm.pageFact.copyWith(color: Warm.warn)),
              ),
            const SettingsSoft(BackupCopy.restoreSignsOut),
            const SizedBox(height: 22),
            WarmButton(label: BackupCopy.restore, busy: _busy, onTap: _restore),
          ],
        ),
      );
}
