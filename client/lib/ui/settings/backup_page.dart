import 'package:flutter/material.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/settings/backup_copy.dart';
import 'package:miuchio/ui/settings/backup_setup_screen.dart';
import 'package:miuchio/ui/settings/settings_page.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _lost = false;
  bool _busy = false;
  List<String>? _shown;

  void _say(String message) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));

  Future<void> _turnOn() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const BackupSetupScreen()));

  Future<void> _newCode() {
    setState(() => _shown = null);
    return Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const BackupSetupScreen(replacing: true)));
  }

  Future<void> _toggleCode(BackupWriter writer) async {
    if (_shown != null) return setState(() => _shown = null);
    final groups = await writer.codeGroups();
    if (mounted) setState(() => _shown = groups);
  }

  Future<void> _run(Future<void> Function() action, String failed) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) _say(failed);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _turnOff(BackupWriter writer) async {
    final ok = await confirmSheet(
      context,
      key: 'backup-off',
      title: BackupCopy.offTitle,
      body: BackupCopy.offBody,
      confirm: BackupCopy.offConfirm,
      cancel: BackupCopy.cancel,
    );
    if (!ok || !mounted) return;
    _shown = null;
    await _run(writer.disable, BackupCopy.offFailed);
  }

  @override
  Widget build(BuildContext context) {
    final writer = context.read<BackupWriter>();
    return StreamBuilder<BackupStatus>(
      stream: writer.statuses,
      initialData: writer.status,
      builder: (context, snap) {
        final status = snap.data ?? writer.status;
        final on = status != BackupStatus.off && status != BackupStatus.loading;
        final attention = writer.attention;
        return SettingsPage(
          title: BackupCopy.title,
          glyph: Icons.cloud_outlined,
          children: [
            SettingsLead(BackupCopy.status(status)),
            if (status == BackupStatus.attention && attention != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(BackupCopy.attention(attention),
                    style: Warm.pageFact.copyWith(color: Warm.warn)),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Transform.translate(
                  offset: const Offset(-12, 0),
                  child: WarmTextButton(
                    label: BackupCopy.attentionAction(attention),
                    color: Warm.ink,
                    onTap: _busy
                        ? null
                        : () => _run(writer.retry, BackupCopy.retryFailed),
                  ),
                ),
              ),
            ],
            _KeyMap(lost: _lost, on: on),
            const SizedBox(height: 28),
            SettingsPills<bool>(
              options: const [
                ('This phone', false, null),
                ('Phone lost', true, null)
              ],
              value: _lost,
              onChanged: (v) => setState(() => _lost = v),
            ),
            const SizedBox(height: 16),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, if (current != null) current],
              ),
              child: Text(
                BackupCopy.phone(on: on, lost: _lost),
                key: ValueKey((_lost, on)),
                style:
                    Warm.pageFact.copyWith(fontSize: 14, color: Warm.inkSoft),
              ),
            ),
            const SizedBox(height: 32),
            if (status == BackupStatus.off)
              WarmButton(label: BackupCopy.turnOn, onTap: _turnOn)
            else if (on) ...[
              if (_shown != null) ...[
                RecoveryCodeGrid(groups: _shown!),
                const SettingsSoft(BackupCopy.codeWarning),
                const SizedBox(height: 8),
              ],
              Transform.translate(
                offset: const Offset(-12, 0),
                child: WarmTextButton(
                  label: _shown == null
                      ? BackupCopy.showCode
                      : BackupCopy.hideCode,
                  color: Warm.ink,
                  onTap: () => _toggleCode(writer),
                ),
              ),
              if (writer.codeChangeWaiting) ...[
                const SettingsSoft(BackupCopy.newCodeWaiting),
                if (status != BackupStatus.attention)
                  Transform.translate(
                    offset: const Offset(-12, 0),
                    child: WarmTextButton(
                      label: BackupCopy.tryAgain,
                      color: Warm.ink,
                      onTap: _busy
                          ? null
                          : () => _run(writer.retry, BackupCopy.retryFailed),
                    ),
                  ),
              ]
              // Whatever needs attention would stop the new code's file too
              else if (status != BackupStatus.attention)
                Transform.translate(
                  offset: const Offset(-12, 0),
                  child: WarmTextButton(
                    label: BackupCopy.newCode,
                    color: Warm.ink,
                    onTap: _busy ? null : _newCode,
                  ),
                ),
              Transform.translate(
                offset: const Offset(-12, 0),
                child: WarmTextButton(
                  label: BackupCopy.turnOff,
                  color: Warm.warn,
                  onTap: _busy ? null : () => _turnOff(writer),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

// Where the keys are: the phone holds them, Miuchio holds locked copies
class _KeyMap extends StatelessWidget {
  final bool lost;
  final bool on;

  const _KeyMap({required this.lost, required this.on});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              curve: Warm.easeOut,
              opacity: lost ? 0.35 : 1,
              child: _KeyNode(
                icon: Icons.smartphone_outlined,
                title: 'This phone',
                note: lost ? BackupCopy.phoneGone : BackupCopy.phoneHolds,
                badge: _KeyBadge(shown: !lost),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 28),
            child: SizedBox(
              width: 38,
              height: 1.5,
              child: CustomPaint(painter: _DashPainter()),
            ),
          ),
          Expanded(
            child: _KeyNode(
              icon: Icons.cloud_outlined,
              title: 'Miuchio',
              note: BackupCopy.cloud(on: on),
              badge: _KeyBadge(shown: on, locked: true),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyBadge extends StatelessWidget {
  final bool shown;
  final bool locked;

  const _KeyBadge({required this.shown, this.locked = false});

  @override
  Widget build(BuildContext context) => AnimatedScale(
        duration: const Duration(milliseconds: 350),
        curve: Warm.easeOut,
        scale: shown ? 1 : 0,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Warm.cocoa,
            shape: BoxShape.circle,
            border: Border.all(color: Warm.ground, width: 2),
          ),
          child: Icon(
              locked ? Icons.lock_outline_rounded : Icons.vpn_key_outlined,
              size: 12,
              color: Warm.ctaInk),
        ),
      );
}

class _KeyNode extends StatelessWidget {
  final IconData icon;
  final String title;
  final String note;
  final Widget? badge;

  const _KeyNode({
    required this.icon,
    required this.title,
    required this.note,
    this.badge,
  });

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  gradient: Warm.stoneFill,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: Warm.stoneShadow,
                ),
                child: Icon(icon, size: 26, color: Warm.ink),
              ),
              if (badge != null)
                Positioned(right: -5, bottom: -5, child: badge!),
            ],
          ),
          const SizedBox(height: 11),
          Text(title, style: Warm.pageSubhead.copyWith(fontSize: 14)),
          const SizedBox(height: 3),
          AnimatedSwitcher(
            duration: Warm.quick,
            child: Text(note,
                key: ValueKey(note),
                textAlign: TextAlign.center,
                style: Warm.pageSoft.copyWith(fontSize: 12, height: 1.3)),
          ),
        ],
      );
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
