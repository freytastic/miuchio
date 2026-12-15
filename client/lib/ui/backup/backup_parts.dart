import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

void backupSay(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
    ));
}

// Words with a glyph under a card, never a second button shape
class GlyphActions extends StatelessWidget {
  final List<(IconData, String, VoidCallback?)> actions;

  const GlyphActions(this.actions, {super.key});

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(-8, 0),
      child: Wrap(
        children: [
          for (final (icon, label, onTap) in actions)
            PressableScale(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 17, color: Warm.ink),
                    const SizedBox(width: 7),
                    Text(label,
                        style: Warm.textAction.copyWith(color: Warm.ink)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// One dot per step, the current one stretched
class StepDots extends StatelessWidget {
  final int count;
  final int at;

  const StepDots({super.key, required this.count, required this.at});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: Warm.springSoft,
            curve: Warm.easeSoft,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == at ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == at ? Warm.ink : Warm.inkGhost,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }
}

// A card tilted with a key, or tucked under a lock once it is done
class CardArt extends StatelessWidget {
  final bool locked;

  const CardArt({super.key, this.locked = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 180,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Warm.springSoft,
        curve: Warm.easeSoft,
        builder: (context, t, _) {
          final rotate = locked ? -0.12 * (1 - t) : -0.24 + 0.12 * t;
          final dy = locked ? 26 * t : 20 * (1 - t);
          final scale = locked ? 1 - 0.28 * t : 1.0;
          final badge =
              Curves.easeOutBack.transform(((t - 0.45) / 0.55).clamp(0.0, 1.0));
          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Opacity(
                opacity: locked ? 1 - 0.4 * t : t,
                child: Transform.translate(
                  offset: Offset(0, dy),
                  child: Transform.rotate(
                    angle: rotate,
                    child:
                        Transform.scale(scale: scale, child: const _MiniCard()),
                  ),
                ),
              ),
              if (locked)
                Positioned(
                  top: 26,
                  child: Transform.scale(
                    scale: badge,
                    child: const _Badge(
                        icon: Icons.lock_outline_rounded, size: 68, radius: 22),
                  ),
                )
              else
                Positioned(
                  right: 0,
                  left: 90,
                  bottom: 14,
                  child: Center(
                    child: Transform.scale(
                      scale: badge,
                      child: const _Badge(
                          icon: Icons.vpn_key_outlined,
                          size: 44,
                          radius: 22,
                          ring: true),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _MiniCard extends StatelessWidget {
  const _MiniCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 168,
      padding: const EdgeInsets.fromLTRB(16, 40, 16, 18),
      decoration: BoxDecoration(
        color: Warm.stoneTop,
        borderRadius: BorderRadius.circular(18),
        boxShadow: Warm.printShadowSmall,
      ),
      child: Column(
        children: [
          for (var r = 0; r < 3; r++)
            Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : 7),
              child: Row(
                children: [
                  for (var c = 0; c < 3; c++) ...[
                    if (c > 0) const SizedBox(width: 7),
                    Expanded(
                      child: Container(
                        height: 15,
                        decoration: BoxDecoration(
                          color: const Color(0x121C1917),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final double size;
  final double radius;
  final bool ring;

  const _Badge({
    required this.icon,
    required this.size,
    required this.radius,
    this.ring = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Warm.cta,
        borderRadius: BorderRadius.circular(radius),
        border: ring ? Border.all(color: Warm.ground, width: 3) : null,
        boxShadow: Warm.ctaShadow,
      ),
      child: Icon(icon, size: size * 0.44, color: Warm.ctaInk),
    );
  }
}

// A pushed step of a flow: back, title, lead, then the body above a foot
class StepPage extends StatelessWidget {
  final String title;
  final String lead;
  final List<Widget> body;
  final List<Widget> foot;

  const StepPage({
    super.key,
    required this.title,
    required this.lead,
    required this.body,
    required this.foot,
  });

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnGround,
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 10, 32, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(alignment: Alignment.centerLeft, child: WarmBack()),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: Warm.pageTitle),
                        const SizedBox(height: 10),
                        Text(lead, style: Warm.pageLead),
                        ...body,
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                ...foot,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef StoneRow = ({Widget lead, String text, Color? color, IconData? tail});

// Rows on one stone card, a hairline between each
class StoneList extends StatelessWidget {
  final List<StoneRow> rows;

  const StoneList(this.rows, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: Warm.stoneTop,
        borderRadius: BorderRadius.circular(20),
        boxShadow: Warm.stoneShadow,
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: _hair),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Row(
                  children: [
                    rows[i].lead,
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(rows[i].text,
                          style: Warm.rowTitle.copyWith(
                              fontWeight: FontWeight.w500,
                              color: rows[i].color)),
                    ),
                    if (rows[i].tail case final tail?)
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Icon(tail, size: 18, color: Warm.inkFaint),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static const Color _hair = Color(0x0F1C1917);
}

// The soil circle a numbered step leads with
class StepNumber extends StatelessWidget {
  final int n;

  const StepNumber(this.n, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: Warm.cta, shape: BoxShape.circle),
      child: Text('$n',
          style: Warm.codeNumber.copyWith(
              fontSize: 12.5, fontWeight: FontWeight.w700, color: Warm.ctaInk)),
    );
  }
}
