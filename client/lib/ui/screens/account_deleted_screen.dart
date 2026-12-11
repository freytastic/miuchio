import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

// Terminal screen after the device wipe. The service graph behind the app was
// built on keys that no longer exist, so nothing here may touch it
class AccountDeletedScreen extends StatelessWidget {
  const AccountDeletedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // iOS ignores programmatic exits, so there the user closes it
    final canClose = defaultTargetPlatform != TargetPlatform.iOS;
    return PopScope(
      canPop: false,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Warm.overlayOnGround,
        child: Scaffold(
          backgroundColor: Warm.ground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, 36, 36, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 230,
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.4, end: 1),
                        duration: Warm.springSoft,
                        curve: Curves.easeOutBack,
                        builder: (context, t, child) => Opacity(
                          opacity: ((t - 0.4) / 0.6).clamp(0.0, 1.0),
                          child: Transform.scale(scale: t, child: child),
                        ),
                        child: Container(
                          width: 84,
                          height: 84,
                          decoration: BoxDecoration(
                            color: Warm.cta,
                            borderRadius: BorderRadius.circular(26),
                            boxShadow: Warm.ctaShadow,
                          ),
                          child: const Icon(Icons.check_rounded,
                              size: 34, color: Warm.ctaInk),
                        ),
                      ),
                    ),
                  ),
                  Text('All clear.',
                      textAlign: TextAlign.center, style: Warm.welcomeTitle),
                  const SizedBox(height: 10),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 272),
                      child: Text(
                        canClose
                            ? 'Close Miuchio and open it again to start fresh.'
                            : 'Swipe Miuchio away and open it again to start '
                                'fresh.',
                        textAlign: TextAlign.center,
                        style: Warm.pageLead,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (canClose)
                    WarmButton(
                      label: 'Close Miuchio',
                      onTap: () => SystemNavigator.pop(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
