import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/domain/backup/recovery_kit.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_parts.dart';
import 'package:miuchio/ui/backup/code_entry.dart';
import 'package:miuchio/ui/backup/kit_file.dart';
import 'package:miuchio/ui/backup/restore_prints.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/screens/landing_screen.dart';
import 'package:miuchio/ui/screens/main_shell.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

class RestoreScreen extends StatefulWidget {
  final String userId;

  const RestoreScreen({super.key, required this.userId});

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  final _entry = CodeEntry();
  final _focus = FocusNode();
  bool _busy = false;
  String? _problem;
  // A character codes never use, shown for a moment
  String? _refused;
  Timer? _refusedTimer;

  @override
  void initState() {
    super.initState();
    _entry.addListener(_edited);
  }

  @override
  void dispose() {
    _refusedTimer?.cancel();
    _entry
      ..removeListener(_edited)
      ..clear()
      ..dispose();
    _focus.dispose();
    super.dispose();
  }

  // Any edit clears an old problem, and the button follows the code
  void _edited() => setState(() => _problem = null);

  void _refuse(String ch) {
    _refusedTimer?.cancel();
    setState(() => _refused = ch);
    _refusedTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _refused = null);
    });
  }

  void _take(String text) {
    final code = recoveryCodeIn(text);
    if (code != null) {
      _entry.fill(code);
    } else if (_entry.write(text) case final refused?) {
      _refuse(refused);
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty && mounted) _take(text);
  }

  Future<void> _openKit() async {
    try {
      final text = await pickRecoveryKit();
      if (text == null || !mounted) return;
      final code = recoveryCodeIn(text);
      if (code == null) {
        setState(() => _problem = BackupCopy.noCodeFound);
      } else {
        _entry.fill(code);
      }
    } catch (_) {
      if (mounted) setState(() => _problem = BackupCopy.kitUnreadable);
    }
  }

  Future<void> _restore() async {
    if (!_entry.full || _busy) return;
    final restorer = context.read<BackupRestorer>();
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    String? problem;
    try {
      await restorer.restore(userId: widget.userId, typed: _entry.text);
      _entry.clear();
      unawaited(navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const _RestoredScreen()),
        (_) => false,
      ));
      return;
    } on RestoreFailed catch (e) {
      problem = BackupCopy.restoreProblem(e.problem);
    } catch (_) {
      problem = BackupCopy.restoreFailed;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final under = _problem ??
        (_refused != null ? BackupCopy.notInCodes(_refused!) : null);
    return PopScope(
      canPop: !_busy,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Warm.overlayOnGround,
        child: Scaffold(
          backgroundColor: Warm.ground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 10, 28, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                      alignment: Alignment.centerLeft, child: WarmBack()),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(left: 4, top: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(BackupCopy.enterTitle,
                              style: Warm.pageTitle.copyWith(fontSize: 28)),
                          const SizedBox(height: 8),
                          Text(BackupCopy.enterLead,
                              style: Warm.pageLead.copyWith(fontSize: 15)),
                          const SizedBox(height: 6),
                          GlyphActions([
                            (
                              Icons.content_paste_rounded,
                              BackupCopy.paste,
                              _busy ? null : _paste
                            ),
                            (
                              Icons.description_outlined,
                              BackupCopy.openKit,
                              _busy ? null : _openKit
                            ),
                          ]),
                          const SizedBox(height: 4),
                          CodeEntryField(
                            entry: _entry,
                            focus: _focus,
                            problem: _problem != null,
                            onRefused: _refuse,
                            onSubmit: _restore,
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: AnimatedSwitcher(
                              duration: Warm.quick,
                              child: Text(
                                under ??
                                    BackupCopy.groupsDone(
                                        _entry.groupsDone,
                                        kRecoveryCodeChars ~/
                                            kRecoveryCodeGroup),
                                key: ValueKey(under ?? 'count'),
                                style: Warm.note.copyWith(
                                  color: _problem != null
                                      ? Warm.warn
                                      : under != null
                                          ? Warm.inkSoft
                                          : Warm.inkFaint,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  WarmButton(
                    label: BackupCopy.restore,
                    busy: _busy,
                    onTap: _entry.full ? _restore : null,
                  ),
                  const SizedBox(height: 12),
                  Text(BackupCopy.signsOut,
                      textAlign: TextAlign.center,
                      style: Warm.pageSoft.copyWith(fontSize: 12.5)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// The restore is already done. The prints develop and the steps tick in
// order so the moment reads, then normal startup runs with the new keys
class _RestoredScreen extends StatefulWidget {
  const _RestoredScreen();

  @override
  State<_RestoredScreen> createState() => _RestoredScreenState();
}

class _RestoredScreenState extends State<_RestoredScreen>
    with SingleTickerProviderStateMixin {
  static const int _steps = 3;
  // Past this the shelf opens anyway and fills in as it would on launch
  static const Duration _shelfWait = Duration(seconds: 10);

  late final AnimationController _develop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )
    ..addListener(_tick)
    ..addStatusListener((_) => _tick());
  int _done = 0;
  bool _shelfReady = false;

  bool get _landed => _done == _steps;
  // The last step waits on the real shelf, not on the animation
  bool get _waiting => _develop.isCompleted && !_shelfReady;

  @override
  void initState() {
    super.initState();
    _develop.forward();
    _prepareShelf();
  }

  @override
  void dispose() {
    _develop.dispose();
    super.dispose();
  }

  // Albums, keys, name and photo load while the prints develop, so the shelf
  // opens complete
  Future<void> _prepareShelf() async {
    await restoreCachedAccount(context.read<AppState>());
    if (!mounted) return;
    await warmSession(context).timeout(_shelfWait, onTimeout: () {});
    if (!mounted) return;
    _shelfReady = true;
    _tick();
  }

  // Rebuilds only when a step ticks, not on every frame of the develop
  void _tick() {
    final shown = (_develop.value * (_steps + 0.5)).floor().clamp(0, _steps);
    final done = _shelfReady ? shown : math.min(shown, _steps - 1);
    if (done != _done || _develop.isCompleted) setState(() => _done = done);
  }

  void _open() => Navigator.of(context).pushAndRemoveUntil(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 250),
          pageBuilder: (_, __, ___) => const MainShell(),
          transitionsBuilder: (_, a, __, child) => FadeTransition(
            opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
            child: child,
          ),
        ),
        (_) => false,
      );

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
                        RestorePrints(develop: _develop),
                        const SizedBox(height: 14),
                        Text(BackupCopy.restoredTitle,
                            style: Warm.welcomeTitle),
                        const SizedBox(height: 20),
                        _Steps(done: _done, waiting: _waiting),
                        const Spacer(),
                        AnimatedOpacity(
                          opacity: _landed ? 1 : 0,
                          duration: Warm.springSoft,
                          curve: Warm.easeSoft,
                          child: WarmButton(
                            label: BackupCopy.openAlbums,
                            width: double.infinity,
                            onTap: _landed ? _open : null,
                          ),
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

class _Steps extends StatelessWidget {
  final int done;
  final bool waiting;

  const _Steps({required this.done, required this.waiting});

  @override
  Widget build(BuildContext context) {
    const steps = BackupCopy.restoredSteps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: Warm.quick,
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: i < done ? Warm.cta : Warm.codeChip,
                    shape: BoxShape.circle,
                  ),
                  padding: const EdgeInsets.all(5),
                  child: i < done
                      ? const Icon(Icons.check_rounded,
                          size: 12, color: Warm.ctaInk)
                      : waiting && i == done
                          ? const CircularProgressIndicator(
                              strokeWidth: 1.6, color: Warm.inkSoft)
                          : null,
                ),
                const SizedBox(width: 12),
                Text(steps[i],
                    style: Warm.pageFact
                        .copyWith(color: i < done ? Warm.ink : Warm.inkFaint)),
              ],
            ),
          ),
      ],
    );
  }
}
