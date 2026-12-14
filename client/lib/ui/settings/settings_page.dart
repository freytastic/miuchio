import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// One page a settings row opens: bare back, optional glyph, title, then content
class SettingsPage extends StatelessWidget {
  final String title;
  final IconData? glyph;
  final List<Widget> children;
  // Long content built lazily below the children
  final List<Widget> slivers;

  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.glyph,
    this.slivers = const [],
  });

  static const _physics =
      BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget build(BuildContext context) {
    final head = [
      const Align(alignment: Alignment.centerLeft, child: WarmBack()),
      Padding(
        padding: const EdgeInsets.only(left: 8, top: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (glyph != null) ...[
              Icon(glyph, size: 30, color: Warm.inkSoft),
              const SizedBox(height: 18),
            ],
            Text(title, style: Warm.pageTitle),
            ...children,
          ],
        ),
      ),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnGround,
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: SafeArea(
          bottom: false,
          child: slivers.isEmpty
              ? ListView(
                  physics: _physics,
                  padding: const EdgeInsets.fromLTRB(
                      Warm.pagePad - 8, 16, Warm.pagePad, 56),
                  children: head,
                )
              : CustomScrollView(
                  physics: _physics,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                          Warm.pagePad - 8, 16, Warm.pagePad, 0),
                      sliver: SliverList.list(children: head),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                          Warm.pagePad, 0, Warm.pagePad, 56),
                      sliver: SliverMainAxisGroup(slivers: slivers),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class SettingsLead extends StatelessWidget {
  final String text;

  const SettingsLead(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(text, style: Warm.pageLead),
      );
}

class SettingsFacts extends StatelessWidget {
  final List<(IconData, String)> facts;

  const SettingsFacts(this.facts, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        children: [
          for (final (icon, text) in facts)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(icon, size: 18, color: Warm.inkSoft),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Text(text, style: Warm.pageFact)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
