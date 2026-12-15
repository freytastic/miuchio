import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_parts.dart';
import 'package:miuchio/ui/backup/kit_file.dart';
import 'package:miuchio/ui/backup/recovery_card.dart';
import 'package:miuchio/ui/screens/main_shell.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

enum _Step { intro, code, done }

// Makes a code, shows it, then turns backup on or replaces the code backup
// already uses
class BackupSetupScreen extends StatefulWidget {
  final bool replacing;
  // Shown straight after sign up, so leaving it opens the shelf
  final bool firstRun;

  const BackupSetupScreen({
    super.key,
    this.replacing = false,
    this.firstRun = false,
  });

  @override
  State<BackupSetupScreen> createState() => _BackupSetupScreenState();
}

class _BackupSetupScreenState extends State<BackupSetupScreen> {
  _Step _step = _Step.intro;
  RecoveryCode? _code;
  List<String>? _groups;
  String? _account;
  bool _landed = false;
  bool _busy = false;
  // On, but the first file may not have reached the server yet
  bool _waiting = false;

  bool get _new => widget.replacing;

  @override
  void initState() {
    super.initState();
    StorageService().getEmail().then((e) {
      if (mounted) setState(() => _account = e);
    });
  }

  @override
  void dispose() {
    _code?.zero();
    super.dispose();
  }

  void _make() {
    final code = _code ??= RecoveryCode.generate();
    setState(() {
      _groups = code.groups;
      _step = _Step.code;
    });
  }

  void _back() {
    if (_step == _Step.code && !_busy) {
      setState(() => _step = _Step.intro);
    } else if (_step != _Step.code) {
      _close();
    }
  }

  void _close() {
    if (!widget.firstRun) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => const MainShell(),
        transitionsBuilder: (_, a, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOutQuad),
          child: child,
        ),
      ),
      (_) => false,
    );
  }

  Future<void> _saveKit() async {
    try {
      if (await saveRecoveryKit(_groups!, account: _account) && mounted) {
        backupSay(context, BackupCopy.kitSaved);
      }
    } catch (_) {
      if (mounted) backupSay(context, BackupCopy.kitFailed);
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code!.display));
    if (mounted) backupSay(context, BackupCopy.copied);
  }

  Future<void> _turnOn() async {
    final identity = context.read<IdentityService>();
    final writer = context.read<BackupWriter>();
    setState(() => _busy = true);
    String? error;
    try {
      // Right after sign up the keys may still be on their way to the server
      if (!await identity.isBootstrapped()) {
        try {
          await identity.cryptoReady.timeout(const Duration(seconds: 20));
        } catch (_) {}
      }
      if (!await identity.isBootstrapped()) {
        error = BackupCopy.notReady;
      } else if (_new) {
        await writer.changeCode(_code!);
      } else {
        await writer.enable(_code!);
      }
    } on CodeChangeWaiting {
      _waiting = true;
    } catch (_) {
      if (_new) {
        error = BackupCopy.newCodeFailed;
      } else if (writer.status == BackupStatus.off) {
        error = BackupCopy.failed;
      } else {
        _waiting = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (error == null) _step = _Step.done;
    });
    if (error != null) backupSay(context, error);
  }

  (String, String) get _words => switch (_step) {
        _Step.intro => _new
            ? (BackupCopy.newIntroTitle, BackupCopy.newIntroLead)
            : (BackupCopy.introTitle, BackupCopy.introLead),
        _Step.code => (
            _new ? BackupCopy.newCodeTitle : BackupCopy.codeTitle,
            BackupCopy.codeLead
          ),
        _Step.done => switch ((_new, _waiting)) {
            (false, false) => (BackupCopy.doneTitle, BackupCopy.doneLead),
            (false, true) => (BackupCopy.doneTitle, BackupCopy.doneWaitingLead),
            (true, false) => (BackupCopy.newDoneTitle, BackupCopy.newDoneLead),
            (true, true) => (
                BackupCopy.newDoneTitle,
                BackupCopy.newWaitingLead
              ),
          },
      };

  @override
  Widget build(BuildContext context) {
    final (title, lead) = _words;
    return PopScope(
      canPop: _step != _Step.code && !_busy && !widget.firstRun,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Warm.overlayOnGround,
        child: Scaffold(
          backgroundColor: Warm.ground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 10, 32, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 40,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Nothing sits behind a first run intro to go back to
                        if (_step == _Step.code ||
                            (_step == _Step.intro && !widget.firstRun))
                          Align(
                            alignment: Alignment.centerLeft,
                            child: WarmBack(onTap: _back),
                          ),
                        StepDots(count: 3, at: _step.index),
                      ],
                    ),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: Warm.crossfade ~/ 2,
                      switchInCurve: Warm.easeSoft,
                      switchOutCurve: Curves.easeIn,
                      // Every step starts at the top, like any other page
                      layoutBuilder: (current, previous) => Stack(
                        fit: StackFit.expand,
                        children: [...previous, if (current != null) current],
                      ),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(
                                  begin: const Offset(0, 0.03),
                                  end: Offset.zero)
                              .animate(a),
                          child: child,
                        ),
                      ),
                      child: SingleChildScrollView(
                        key: ValueKey(_step),
                        padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_step != _Step.code)
                              CardArt(locked: _step == _Step.done),
                            Text(title, style: Warm.pageTitle),
                            const SizedBox(height: 10),
                            Text(lead, style: Warm.pageLead),
                            if (_step == _Step.intro && !_new) const _Facts(),
                            if (_step == _Step.code) ...[
                              const SizedBox(height: 24),
                              RecoveryCard(
                                groups: _groups,
                                shown: true,
                                slow: true,
                                account: _account,
                                onLanded: () => setState(() => _landed = true),
                              ),
                              const SizedBox(height: 4),
                              GlyphActions([
                                (
                                  Icons.download_rounded,
                                  BackupCopy.kit,
                                  _saveKit
                                ),
                                (Icons.copy_rounded, BackupCopy.copy, _copy),
                              ]),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  ..._foot(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _foot() => switch (_step) {
        _Step.intro => [
            WarmButton(
                label: _new ? BackupCopy.makeNew : BackupCopy.make,
                onTap: _make),
            const SizedBox(height: 4),
            Center(
              child: WarmTextButton(
                label: BackupCopy.notNow,
                onTap: _close,
              ),
            ),
          ],
        // Locked until every character lands, so the code gets looked at
        _Step.code => [
            WarmButton(
              label: BackupCopy.saved,
              busy: _busy,
              onTap: _landed ? _turnOn : null,
            ),
          ],
        _Step.done => [
            WarmButton(
              label: BackupCopy.done,
              onTap: _close,
            ),
          ],
      };
}

class _Facts extends StatelessWidget {
  const _Facts();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        children: [
          for (final (icon, text) in const [
            (Icons.lock_outline_rounded, BackupCopy.factOnlyYou),
            (Icons.visibility_off_outlined, BackupCopy.factPrivate),
            (Icons.schedule_rounded, BackupCopy.factQuick),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: Warm.inkSoft),
                  const SizedBox(width: 12),
                  Text(text, style: Warm.pageFact),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
