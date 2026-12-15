import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// The calmer settings page of When you leave and Blocked: a lifted ground,
// a plain title and room for a picture
class PrefsPage extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const PrefsPage({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnGround,
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Warm.groundLift, Warm.ground],
              stops: [0, 0.48],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: ListView(
              physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics()),
              padding: EdgeInsets.fromLTRB(
                  34, 16, 34, 30 + MediaQuery.paddingOf(context).bottom),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Transform.translate(
                      offset: const Offset(-6, 0), child: const WarmBack()),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 23, bottom: 8),
                  child: Text(title, style: Warm.prefsTitle),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PrefsLead extends StatelessWidget {
  final String text;

  const PrefsLead(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text, style: Warm.prefsLead);
}

// A question that opens to its answer in place
class PrefsMore extends StatefulWidget {
  final String title;
  final String body;

  const PrefsMore({super.key, required this.title, required this.body});

  @override
  State<PrefsMore> createState() => _PrefsMoreState();
}

class _PrefsMoreState extends State<PrefsMore> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Warm.prefsRule))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _open = !_open);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 55),
                child: Row(children: [
                  Expanded(child: Text(widget.title, style: Warm.prefsMore)),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: _open ? -0.25 : 0.25,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.ease,
                    child: const Icon(Icons.chevron_right_rounded,
                        size: 18, color: Warm.inkSoft),
                  ),
                ]),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Text(widget.body,
                  style: Warm.prefsLead.copyWith(fontSize: 14)),
            ),
        ],
      ),
    );
  }
}

// A blocked person's initial, or a plain figure when this phone lost the name
class PrefsBadge extends StatelessWidget {
  final String? name;
  final double size;

  const PrefsBadge({super.key, required this.name, this.size = 45});

  @override
  Widget build(BuildContext context) {
    final known = name != null && name!.isNotEmpty;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: known ? const Color(0xFFEED5BF) : const Color(0xFFE9E4DC),
        shape: BoxShape.circle,
      ),
      child: known
          ? Text(name!.characters.first.toUpperCase(),
              style: Warm.prefsBadge.copyWith(fontSize: size > 45 ? 25 : 17))
          : const Icon(Icons.person_outline_rounded,
              size: 23, color: Color(0xFF817369)),
    );
  }
}
