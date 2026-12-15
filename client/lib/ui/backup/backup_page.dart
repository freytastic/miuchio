import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_parts.dart';
import 'package:miuchio/ui/backup/backup_setup_screen.dart';
import 'package:miuchio/ui/backup/kit_file.dart';
import 'package:miuchio/ui/backup/recovery_card.dart';
import 'package:miuchio/ui/settings/settings_page.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/grouped_list.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  // Read from storage on the first hold and kept while the page is open
  List<String>? _groups;
  String? _account;
  bool _held = false;
  bool _busy = false;
  Timer? _hold;
  Offset? _down;

  BackupWriter get _writer => context.read<BackupWriter>();

  @override
  void initState() {
    super.initState();
    StorageService().getEmail().then((e) {
      if (mounted) setState(() => _account = e);
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  Future<List<String>?> _code() async {
    if (_groups != null) return _groups;
    try {
      final groups = await _writer.codeGroups();
      if (mounted) setState(() => _groups = groups);
      return groups;
    } catch (_) {
      return null;
    }
  }

  // A short, still hold, so a scroll that starts on the card never shows it
  void _press(Offset at) {
    _down = at;
    unawaited(_code());
    _hold?.cancel();
    _hold = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _held = true);
    });
  }

  void _moved(Offset at) {
    if (_down != null && (at - _down!).distance > kTouchSlop) _release();
  }

  void _release() {
    _down = null;
    _hold?.cancel();
    if (_held) setState(() => _held = false);
  }

  Future<void> _saveKit() async {
    final groups = await _code();
    if (groups == null || !mounted) return;
    try {
      if (await saveRecoveryKit(groups, account: _account) && mounted) {
        backupSay(context, BackupCopy.kitSaved);
      }
    } catch (_) {
      if (mounted) backupSay(context, BackupCopy.kitFailed);
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _newCode() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const BackupSetupScreen(replacing: true)));
    // The old code is no longer the one to show
    if (mounted) setState(() => _groups = null);
  }

  Future<void> _run(Future<void> Function() action, String failed) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) backupSay(context, failed);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _turnOff() async {
    final ok = await confirmSheet(
      context,
      key: 'backup-off',
      title: BackupCopy.offTitle,
      body: BackupCopy.offBody,
      confirm: BackupCopy.offConfirm,
      cancel: BackupCopy.keepOn,
    );
    if (!ok || !mounted) return;
    _groups = null;
    await _run(_writer.disable, BackupCopy.offFailed);
  }

  @override
  Widget build(BuildContext context) {
    final writer = _writer;
    return StreamBuilder<BackupStatus>(
      stream: writer.statuses,
      initialData: writer.status,
      builder: (context, snap) {
        final status = snap.data ?? writer.status;
        final on = status != BackupStatus.off && status != BackupStatus.loading;
        final attention =
            status == BackupStatus.attention ? writer.attention : null;
        final waiting = writer.codeChangeWaiting;
        return SettingsPage(
          title: BackupCopy.title,
          children: [
            if (status != BackupStatus.loading)
              _StatusLine(
                text: attention != null
                    ? BackupCopy.attention(attention)
                    : BackupCopy.status(status, newCodeWaiting: waiting),
                status: status,
              ),
            if (attention != null)
              Transform.translate(
                offset: const Offset(-12, 0),
                child: WarmTextButton(
                  label: BackupCopy.attentionAction(attention),
                  color: Warm.ink,
                  onTap: _busy
                      ? null
                      : () => _run(writer.retry, BackupCopy.retryFailed),
                ),
              ),
            if (status == BackupStatus.off) ...[
              const _KeyMap(),
              const SettingsLead(BackupCopy.offLead),
              const SizedBox(height: 30),
              WarmButton(
                label: BackupCopy.turnOn,
                onTap: () => _open(const BackupSetupScreen()),
              ),
            ],
            if (on) ...[
              SizedBox(height: attention != null ? 8 : 24),
              Listener(
                onPointerDown: (e) => _press(e.position),
                onPointerMove: (e) => _moved(e.position),
                onPointerUp: (_) => _release(),
                onPointerCancel: (_) => _release(),
                child: RecoveryCard(
                  groups: _groups,
                  shown: _held,
                  account: _account,
                  footer: _HoldHint(held: _held),
                ),
              ),
              const SizedBox(height: 16),
              GroupCard(children: [
                SettingsRow(
                  lead: SettingsRow.icon(Icons.download_rounded),
                  title: BackupCopy.saveKit,
                  onTap: _saveKit,
                ),
                // Whatever needs attention would stop a new code's file too
                if (!waiting && attention == null)
                  SettingsRow(
                    lead: SettingsRow.icon(Icons.refresh_rounded),
                    title: BackupCopy.newCode,
                    onTap: _busy ? null : _newCode,
                  ),
              ]),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: Transform.translate(
                  offset: const Offset(-12, 0),
                  child: WarmTextButton(
                    label: BackupCopy.turnOff,
                    color: Warm.warn,
                    onTap: _busy ? null : _turnOff,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _StatusLine extends StatelessWidget {
  final String text;
  final BackupStatus status;

  const _StatusLine({required this.text, required this.status});

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      BackupStatus.attention => Warm.warn,
      BackupStatus.off => Warm.inkFaint,
      _ => Warm.ink,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Warm.pageLead.copyWith(
                fontSize: 15,
                color: status == BackupStatus.attention ? Warm.warn : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoldHint extends StatelessWidget {
  final bool held;

  const _HoldHint({required this.held});

  @override
  Widget build(BuildContext context) {
    final color = held ? Warm.ink : Warm.inkSoft;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(held ? Icons.visibility_outlined : Icons.touch_app_outlined,
              size: 15, color: color),
          const SizedBox(width: 6),
          Text(held ? BackupCopy.letGo : BackupCopy.holdToShow,
              style: Warm.idLabel.copyWith(fontSize: 12.5, color: color)),
        ],
      ),
    );
  }
}

// Off: the phone holds the only keys, Miuchio has photos it can't open
class _KeyMap extends StatelessWidget {
  const _KeyMap();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 30, bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _KeyNode(
            icon: Icons.smartphone_outlined,
            title: BackupCopy.thisPhone,
            note: BackupCopy.hasKeys,
            holdsKey: true,
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(14, 0, 14, 40),
            child: SizedBox(
              width: 40,
              height: 1.5,
              child: CustomPaint(painter: _DashPainter()),
            ),
          ),
          _KeyNode(
            icon: Icons.cloud_outlined,
            title: BackupCopy.miuchio,
            note: BackupCopy.noKeys,
          ),
        ],
      ),
    );
  }
}

class _KeyNode extends StatelessWidget {
  final IconData icon;
  final String title;
  final String note;
  final bool holdsKey;

  const _KeyNode({
    required this.icon,
    required this.title,
    required this.note,
    this.holdsKey = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Warm.stoneTop,
                borderRadius: BorderRadius.circular(18),
                boxShadow: Warm.stoneShadow,
              ),
              child: Icon(icon,
                  size: 24, color: holdsKey ? Warm.ink : Warm.inkFaint),
            ),
            if (holdsKey)
              Positioned(
                right: -5,
                bottom: -5,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Warm.cta,
                    shape: BoxShape.circle,
                    border: Border.all(color: Warm.ground, width: 2),
                  ),
                  child: const Icon(Icons.vpn_key_outlined,
                      size: 11, color: Warm.ctaInk),
                ),
              ),
          ],
        ),
        const SizedBox(height: 9),
        Text(title, style: Warm.pageSubhead.copyWith(fontSize: 13.5)),
        const SizedBox(height: 2),
        Text(note, style: Warm.pageSoft.copyWith(fontSize: 12)),
      ],
    );
  }
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Warm.inkGhost
      ..strokeWidth = size.height;
    final y = size.height / 2;
    for (var x = 0.0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, y), Offset(x + 3, y), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}
