import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/data/api/update_gate.dart';
import 'package:miuchio/ui/backup/restore_prints.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/external_link.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// Covers the whole app while its build is refused. The app stays mounted
// underneath so work already running, such as a wipe, can finish
class UpdateCover extends StatelessWidget {
  final Widget child;

  const UpdateCover({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: UpdateGate.required,
      child: child,
      builder: (context, blocked, child) => Stack(
        children: [
          ExcludeFocus(
            excluding: blocked,
            child: ExcludeSemantics(
              excluding: blocked,
              child: TickerMode(enabled: !blocked, child: child!),
            ),
          ),
          if (blocked) const Positioned.fill(child: UpdateScreen()),
        ],
      ),
    );
  }
}

class UpdateScreen extends StatelessWidget {
  const UpdateScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Its own messenger, or errors from the hidden app would show here
    return ScaffoldMessenger(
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
                        // Developed, since an update loses nothing
                        const RestorePrints(
                          develop: kAlwaysCompleteAnimation,
                          badge: PrintBadge(icon: Icons.arrow_downward_rounded),
                        ),
                        const SizedBox(height: 14),
                        Text('Time to update.',
                            textAlign: TextAlign.center,
                            style: Warm.welcomeTitle),
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 272),
                          child: Text(
                            'You need the latest version to use Miuchio. '
                            'Your albums stay on this phone.',
                            textAlign: TextAlign.center,
                            style: Warm.pageLead,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Spacer(),
                        Builder(
                          builder: (context) => WarmButton(
                            label: 'Update Miuchio',
                            width: double.infinity,
                            onTap: () =>
                                openExternalLink(context, UpdateGate.url),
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
