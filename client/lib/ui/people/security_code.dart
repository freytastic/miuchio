import 'package:flutter/material.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/panel.dart';

// Three rows of ten to read aloud, a row marks your place. onVerify fires only
// after the second ask, since verifying also grants signer authority and TOFU
// cannot rule out someone who was there at first sight
Future<void> showSecurityCode(
  BuildContext context, {
  required String name,
  required String digits,
  required TrustState state,
  required VoidCallback onVerify,
  String? subtitle,
  Widget? face,
}) =>
    showPanel<void>(
      context,
      (_) => _SecurityCode(
        name: name,
        digits: digits,
        state: state,
        subtitle: subtitle,
        face: face,
        onVerify: onVerify,
      ),
    );

enum _Step { compare, ask, mismatch }

class _SecurityCode extends StatefulWidget {
  final String name;
  final String digits;
  final TrustState state;
  final String? subtitle;
  final Widget? face;
  final VoidCallback onVerify;

  const _SecurityCode({
    required this.name,
    required this.digits,
    required this.state,
    required this.subtitle,
    required this.face,
    required this.onVerify,
  });

  @override
  State<_SecurityCode> createState() => _SecurityCodeState();
}

class _SecurityCodeState extends State<_SecurityCode> {
  late final String _all = widget.digits.replaceAll(RegExp(r'\s'), '');
  late final bool _ok = RegExp(r'^\d{30}$').hasMatch(_all);
  int _row = 0;
  _Step _step = _Step.compare;

  void _back() => setState(() => _step = _Step.compare);

  @override
  Widget build(BuildContext context) {
    final name = widget.name;
    final short = MediaQuery.sizeOf(context).height <= 725;
    final close = Navigator.of(context).maybePop;
    Widget copy(String text, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 298),
            child: Text(text,
                textAlign: TextAlign.center,
                style: color == null
                    ? Warm.axBody
                    : Warm.axBody.copyWith(color: color)),
          ),
        );
    Widget main(String label, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.only(top: 22),
          child: SizedBox(
            width: double.infinity,
            child: PanelButton(label, onTap: onTap),
          ),
        );

    return PanelBody(
      onBack: _step == _Step.compare ? null : _back,
      child: Column(children: [
        widget.face ??
            const Icon(Icons.verified_user_outlined, size: 38, color: Warm.ink),
        const SizedBox(height: 10),
        Text(name, textAlign: TextAlign.center, style: Warm.axTitle),
        copy(widget.subtitle ?? SafetyCopy.codeTitle),
        if (widget.state == TrustState.changed)
          copy(SafetyCopy.codeChanged(name), color: Warm.axDanger),
        if (_ok)
          Semantics(
            label: _all,
            child: Container(
              margin: EdgeInsets.symmetric(vertical: short ? 14 : 22),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFF0EBE3),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(children: [
                for (var i = 0; i < 3; i++)
                  _Row(
                    left: _all.substring(i * 10, i * 10 + 5),
                    right: _all.substring(i * 10 + 5, i * 10 + 10),
                    on: _row == i,
                    short: short,
                    onTap: () => setState(() => _row = i),
                  ),
              ]),
            ),
          )
        else
          copy(SafetyCopy.codeUnavailable),
        ...switch (_step) {
          _Step.mismatch => [
              Text(SafetyCopy.codeMismatchTitle, style: Warm.axH3),
              copy(SafetyCopy.codeMismatchBody(name)),
              main(SafetyCopy.close, close),
            ],
          _Step.ask => [
              Text(SafetyCopy.codeAskTitle, style: Warm.axH3),
              copy(SafetyCopy.codeAskBody(name)),
              PanelActions(
                quiet: SafetyCopy.goBack,
                onQuiet: _back,
                main: SafetyCopy.yesVerify,
                mainKey: const Key('code-verify'),
                onMain: _ok
                    ? () {
                        Navigator.of(context).pop();
                        widget.onVerify();
                      }
                    : null,
              ),
            ],
          _ when widget.state == TrustState.verified => [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.verified_user_outlined,
                      size: 18, color: Warm.ink),
                  const SizedBox(width: 6),
                  Text(SafetyCopy.verified, style: Warm.axH3),
                ],
              ),
              main(SafetyCopy.done, close),
            ],
          _ => [
              copy(SafetyCopy.codeCompare(name)),
              main(SafetyCopy.allMatch,
                  _ok ? () => setState(() => _step = _Step.ask) : null),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SizedBox(
                  height: 38,
                  child: OverflowBox(
                    maxHeight: 44,
                    alignment: Alignment.topCenter,
                    child: PanelTap(
                      onTap: () => setState(() => _step = _Step.mismatch),
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(SafetyCopy.noMatch,
                              style:
                                  Warm.axSmall.copyWith(color: Warm.axMuted)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
        },
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  final String left;
  final String right;
  final bool on;
  final bool short;
  final VoidCallback onTap;

  const _Row({
    required this.left,
    required this.right,
    required this.on,
    required this.short,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final style = Warm.axDigits
        .copyWith(fontSize: short ? 20 : 23, color: on ? Warm.cta : null);
    return PanelTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: short ? 44 : 53,
        decoration: BoxDecoration(
          color: on ? Warm.panel : Warm.panel.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(17),
          boxShadow: [
            BoxShadow(
                color: on ? const Color(0x15291806) : const Color(0x00291806),
                blurRadius: 4,
                offset: const Offset(0, 1)),
          ],
        ),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 200),
          style: style,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [Text(left), Text(right)],
          ),
        ),
      ),
    );
  }
}
