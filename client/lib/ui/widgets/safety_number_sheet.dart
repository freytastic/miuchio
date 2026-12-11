import 'package:flutter/material.dart';

import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/reels.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// The out of band comparison. Nothing reassuring is shown until the user has
// read the digits back, since trust on first use cannot rule out a MITM who
// was there at first sight
class SafetyNumberSheet extends StatefulWidget {
  final String displayName;
  final String digits;
  final TrustState state;
  final String? subtitle;
  final Widget? face;
  // Fired only after the user confirms every digit. There is no way to accept
  // without comparing because verification also grants signer authority
  final VoidCallback onVerify;

  const SafetyNumberSheet({
    super.key,
    required this.displayName,
    required this.digits,
    required this.state,
    required this.onVerify,
    this.subtitle,
    this.face,
  });

  @override
  State<SafetyNumberSheet> createState() => _SafetyNumberSheetState();
}

const _timing = ReelTiming(base: 0.35, step: 0.025);

class _SafetyNumberSheetState extends State<SafetyNumberSheet>
    with SingleTickerProviderStateMixin {
  late final List<String> _groups =
      widget.digits.split(RegExp(r'\s+')).where((g) => g.isNotEmpty).toList();
  late final int _count = _groups.fold(0, (n, g) => n + g.length);
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_timing.total(_count) * 1000).round()),
  );
  final _ink = ReelGlyphs(_Reels.style(Warm.ink));
  final _settled = ReelGlyphs(_Reels.style(Warm.inkSoft));
  bool _why = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_spin.isAnimating || _spin.isCompleted) return;
    // The number rolls in on open and lands on the real digits
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _spin.value = 1;
    } else {
      _spin.forward();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _ink.dispose();
    _settled.dispose();
    super.dispose();
  }

  // Verification is durable across shared albums and may authorize a blocked
  // signer, so require a deliberate confirmation
  Future<void> _confirmThenVerify() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Warm.ground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('Did every digit match?', style: Warm.sheetTitle),
        content: Text(
          'Only confirm if all ${_count > 0 ? _count : 30} digits match on '
          "both phones. You can't undo this.",
          style: Warm.pageSoft.copyWith(color: Warm.inkSoft),
        ),
        // The default inset is too narrow for both labels on one line, and
        // the dialog then stacks the pair unevenly
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        actions: [
          Row(
            children: [
              WarmTextButton(
                label: "They didn't",
                onTap: () => Navigator.of(ctx).pop(false),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: WarmButton(
                  label: 'They matched',
                  small: true,
                  onTap: () => Navigator.of(ctx).pop(true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).maybePop();
    widget.onVerify();
  }

  @override
  Widget build(BuildContext context) {
    final changed = widget.state == TrustState.changed;
    final verified = widget.state == TrustState.verified;
    final name = widget.displayName;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 12, 26, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Warm.inkGhost,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                if (widget.face != null) ...[
                  widget.face!,
                  const SizedBox(width: 13),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: Warm.sheetTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(widget.subtitle!,
                            style: Warm.rowValue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Semantics(
              label: widget.digits,
              excludeSemantics: true,
              child: _Reels(
                groups: _groups,
                count: _count,
                spin: _spin,
                glyphs: verified ? _settled : _ink,
              ),
            ),
            const SizedBox(height: 18),
            Center(
              child: verified
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_rounded,
                            size: 17, color: Warm.ink),
                        const SizedBox(width: 6),
                        Text('Verified', style: Warm.pageSubhead),
                      ],
                    )
                  : Text(
                      changed
                          ? "$name's security code changed. Compare it with "
                              'them in person before trusting new photos.'
                          : "Compare this with $name's screen, in person.",
                      textAlign: TextAlign.center,
                      style: Warm.acCardBody
                          .copyWith(color: changed ? Warm.warn : Warm.inkSoft),
                    ),
            ),
            AnimatedSize(
              duration: Warm.quick,
              curve: Warm.easeOut,
              child: _why
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Your photos are encrypted either way. Matching '
                        'numbers confirm the key your phone uses for $name '
                        "really belongs to $name's phone. Miuchio isn't told "
                        'when you check.',
                        textAlign: TextAlign.center,
                        style: Warm.pageSoft,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            if (!verified) ...[
              const SizedBox(height: 22),
              AnimatedBuilder(
                animation: _spin,
                builder: (_, __) => WarmButton(
                  label: 'They match',
                  onTap: _spin.isCompleted ? _confirmThenVerify : null,
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: WarmTextButton(
                  label: _why ? 'Hide' : 'Why compare?',
                  onTap: () => setState(() => _why = !_why),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// Each digit spins on its own reel and always lands back on itself
class _Reels extends StatelessWidget {
  final List<String> groups;
  final int count;
  final Animation<double> spin;
  final ReelGlyphs glyphs;

  const _Reels({
    required this.groups,
    required this.count,
    required this.spin,
    required this.glyphs,
  });

  static const Size _cell = Size(13.5, 27);

  static TextStyle style(Color color) => TextStyle(
        fontFamily: 'monospace',
        fontSize: 19,
        height: _cell.height / 19,
        fontWeight: FontWeight.w600,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  @override
  Widget build(BuildContext context) {
    var offset = 0;
    return RepaintBoundary(
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 22,
        runSpacing: 8,
        children: [
          for (final g in groups)
            Reels(
              text: g,
              spin: spin,
              glyphs: glyphs,
              cell: _cell,
              alphabet: '0123456789',
              offset: (offset += g.length) - g.length,
              count: count,
              timing: _timing,
            ),
        ],
      ),
    );
  }
}
