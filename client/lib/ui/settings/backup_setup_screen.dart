import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/handle.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/ui/settings/backup_copy.dart';
import 'package:miuchio/ui/settings/settings_page.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:miuchio/ui/widgets/warm_field.dart';
import 'package:provider/provider.dart';

enum _Step { intro, code, check, done }

// Makes a code, shows it, has two groups typed back, then turns backup on or
// replaces the code backup already uses
class BackupSetupScreen extends StatefulWidget {
  final bool replacing;

  const BackupSetupScreen({super.key, this.replacing = false});

  @override
  State<BackupSetupScreen> createState() => _BackupSetupScreenState();
}

class _BackupSetupScreenState extends State<BackupSetupScreen> {
  _Step _step = _Step.intro;
  RecoveryCode? _code;
  // Zero based group indexes to type back
  late (int, int) _asked;
  final _first = TextEditingController();
  final _second = TextEditingController();
  bool _busy = false;
  bool _copied = false;
  // On, but the first file may not have reached the server yet
  bool _waiting = false;
  String? _error;

  @override
  void dispose() {
    _code?.zero();
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  void _make() {
    _code ??= RecoveryCode.generate();
    final rnd = Random.secure();
    final a = rnd.nextInt(kRecoveryCodeChars ~/ kRecoveryCodeGroup);
    var b = a;
    while (b == a) {
      b = rnd.nextInt(kRecoveryCodeChars ~/ kRecoveryCodeGroup);
    }
    _asked = a < b ? (a, b) : (b, a);
    setState(() => _step = _Step.code);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code!.display));
    if (mounted) setState(() => _copied = true);
  }

  bool _matches(String typed, int index) {
    try {
      return foldCrockford(typed, kRecoveryCodeGroup, '') ==
          _code!.groups[index];
    } on FormatException {
      return false;
    }
  }

  Future<void> _turnOn() async {
    if (!_matches(_first.text, _asked.$1) ||
        !_matches(_second.text, _asked.$2)) {
      setState(() => _error = BackupCopy.mismatch);
      return;
    }
    final identity = context.read<IdentityService>();
    final writer = context.read<BackupWriter>();
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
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
      _error = error;
      if (error == null) _step = _Step.done;
    });
  }

  bool get _new => widget.replacing;

  // Leaving disposes the screen, which zeroes the code
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: _page(context));

  Widget _page(BuildContext context) => switch (_step) {
        _Step.intro => SettingsPage(
            title: _new ? BackupCopy.newIntroTitle : BackupCopy.introTitle,
            glyph: Icons.cloud_outlined,
            children: [
              SettingsLead(
                  _new ? BackupCopy.newIntroLead : BackupCopy.introLead),
              const SizedBox(height: 32),
              WarmButton(
                  label: _new ? BackupCopy.makeNew : BackupCopy.make,
                  onTap: _make),
              const SizedBox(height: 6),
              Center(
                child: WarmTextButton(
                  label: BackupCopy.notNow,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        _Step.code => SettingsPage(
            title: _new ? BackupCopy.newCodeTitle : BackupCopy.codeTitle,
            children: [
              const SettingsLead(BackupCopy.codeWarning),
              const SizedBox(height: 26),
              RecoveryCodeGrid(groups: _code!.groups),
              Align(
                alignment: Alignment.centerLeft,
                child: Transform.translate(
                  offset: const Offset(-12, 0),
                  child: WarmTextButton(
                    label: _copied ? BackupCopy.copied : BackupCopy.copy,
                    color: Warm.ink,
                    onTap: _copy,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              WarmButton(
                label: BackupCopy.saved,
                onTap: () => setState(() => _step = _Step.check),
              ),
            ],
          ),
        _Step.check => SettingsPage(
            title: BackupCopy.checkTitle,
            children: [
              SettingsLead(BackupCopy.checkLead(_asked.$1 + 1, _asked.$2 + 1)),
              const SizedBox(height: 26),
              WarmField(
                controller: _first,
                label: BackupCopy.group(_asked.$1 + 1),
                maxLength: kRecoveryCodeGroup,
                autocorrect: false,
                autofocus: true,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              WarmField(
                controller: _second,
                label: BackupCopy.group(_asked.$2 + 1),
                maxLength: kRecoveryCodeGroup,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _busy ? null : _turnOn(),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(_error!,
                      style: Warm.pageFact.copyWith(color: Warm.warn)),
                ),
              const SizedBox(height: 26),
              WarmButton(
                  label: _new ? BackupCopy.saveNew : BackupCopy.turnOn,
                  busy: _busy,
                  onTap: _turnOn),
              const SizedBox(height: 6),
              Center(
                child: WarmTextButton(
                  label: BackupCopy.seeAgain,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                            _error = null;
                            _step = _Step.code;
                          }),
                ),
              ),
            ],
          ),
        _Step.done => SettingsPage(
            title: _new ? BackupCopy.newDoneTitle : BackupCopy.doneTitle,
            glyph: Icons.cloud_done_outlined,
            children: [
              SettingsLead(switch ((_new, _waiting)) {
                (false, false) => BackupCopy.doneLead,
                (false, true) => BackupCopy.doneWaitingLead,
                (true, false) => BackupCopy.newDoneLead,
                (true, true) => BackupCopy.newWaitingLead,
              }),
              const SizedBox(height: 32),
              WarmButton(
                label: BackupCopy.done,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
      };
}

// The code in numbered groups, as the check step asks for them
class RecoveryCodeGrid extends StatelessWidget {
  final List<String> groups;

  const RecoveryCodeGrid({super.key, required this.groups});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        decoration: BoxDecoration(
          gradient: Warm.stoneFill,
          borderRadius: BorderRadius.circular(18),
          boxShadow: Warm.stoneShadow,
        ),
        child: Semantics(
          label: groups.join(' '),
          excludeSemantics: true,
          child: Wrap(
            spacing: 18,
            runSpacing: 14,
            children: [
              for (var i = 0; i < groups.length; i++)
                SizedBox(
                  width: 58,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${i + 1}', style: Warm.sectionLabel),
                      const SizedBox(height: 3),
                      Text(groups[i], style: Warm.idValue),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
}
