import 'package:flutter/material.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/handle.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/reels.dart';

const _slow = ReelTiming(base: 0.35, step: 0.025);
const _quick = ReelTiming(base: 0.15, step: 0.01);
const Size _cell = Size(13.5, 20);
const String _hidden = '••••';

// The code as a numbered paper card. Showing it rolls every character in from
// a dot, the slow roll for a new code and a quick one when held
class RecoveryCard extends StatefulWidget {
  // Null until known, the card stays masked meanwhile
  final List<String>? groups;
  final bool shown;
  final bool slow;
  final String? account;
  final Widget? footer;
  final VoidCallback? onLanded;

  const RecoveryCard({
    super.key,
    required this.groups,
    required this.shown,
    this.slow = false,
    this.account,
    this.footer,
    this.onLanded,
  });

  @override
  State<RecoveryCard> createState() => _RecoveryCardState();
}

class _RecoveryCardState extends State<RecoveryCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this)
    ..addStatusListener((s) {
      if (s != AnimationStatus.completed) return;
      // Landing can happen during a build, so tell the parent after it
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onLanded?.call();
      });
    });
  final ReelGlyphs _glyphs = ReelGlyphs(Warm.codeGroup);

  bool get _visible => widget.shown && widget.groups != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_visible && _spin.isDismissed) _roll();
  }

  @override
  void didUpdateWidget(RecoveryCard old) {
    super.didUpdateWidget(old);
    final was = old.shown && old.groups != null;
    if (_visible && !was) _roll();
    if (!_visible) _spin.reset();
  }

  void _roll() {
    final count = widget.groups!.length * kRecoveryCodeGroup;
    final timing = widget.slow ? _slow : _quick;
    _spin.duration =
        Duration(milliseconds: (timing.total(count) * 1000).round());
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _spin.value = 1;
    } else {
      _spin.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _glyphs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups ??
        List.filled(kRecoveryCodeChars ~/ kRecoveryCodeGroup, _hidden);
    final visible = _visible;
    final timing = widget.slow ? _slow : _quick;
    final count = groups.length * kRecoveryCodeGroup;
    final chips = [
      for (var i = 0; i < groups.length; i++)
        _Chip(
          number: i + 1,
          child: visible
              ? Reels(
                  text: groups[i],
                  spin: _spin,
                  glyphs: _glyphs,
                  cell: _cell,
                  alphabet: kCrockfordAlphabet,
                  offset: i * kRecoveryCodeGroup,
                  count: count,
                  timing: timing,
                  start: '•',
                )
              : Text(_hidden,
                  style: Warm.codeGroup.copyWith(color: Warm.inkFaint)),
        ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: Warm.stoneTop,
        borderRadius: BorderRadius.circular(20),
        boxShadow: Warm.stoneShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(BackupCopy.codeLabel.toUpperCase(),
                          style: Warm.codeBrand),
                      if (widget.account case final a?) ...[
                        const SizedBox(height: 2),
                        Text(a,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Warm.version),
                      ],
                    ],
                  ),
                ),
              ),
              const _Hole(),
            ],
          ),
          Semantics(
            label: visible ? groups.join(' ') : null,
            excludeSemantics: visible,
            child: RepaintBoundary(child: _Grid(chips)),
          ),
          if (widget.footer != null) widget.footer!,
        ],
      ),
    );
  }
}

// Three to a row, the way the kit prints them
class _Grid extends StatelessWidget {
  final List<Widget> chips;

  const _Grid(this.chips);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var r = 0; r < chips.length; r += 3)
          Padding(
            padding: EdgeInsets.only(top: r == 0 ? 0 : 6),
            child: Row(
              children: [
                for (var c = r; c < r + 3; c++) ...[
                  if (c > r) const SizedBox(width: 8),
                  Expanded(
                      child: c < chips.length ? chips[c] : const SizedBox()),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final int number;
  final Widget child;

  const _Chip({required this.number, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Warm.codeChip,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Text(number.toString().padLeft(2, '0'), style: Warm.codeNumber),
          const SizedBox(width: 5),
          child,
        ],
      ),
    );
  }
}

// A punched hole, so it reads as a tag to keep
class _Hole extends StatelessWidget {
  const _Hole();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      margin: const EdgeInsets.only(top: 2, right: 2),
      decoration: BoxDecoration(
        color: Warm.ground,
        shape: BoxShape.circle,
        border: Border.all(color: Warm.inkGhost, width: 0.5),
      ),
    );
  }
}
