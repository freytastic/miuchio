import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/app/app.dart' show rootNavigatorKey;
import 'package:miuchio/data/storage/session_moved_marker.dart';
import 'package:miuchio/domain/account/account_deletion.dart' show TerminalWipe;
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

bool _presented = false;

// Every request after the move reports it, so only the first one acts
Future<void> presentAccountMoved() async {
  if (_presented) return;
  _presented = true;
  await SessionMovedMark.set();
  final navigator = rootNavigatorKey.currentState;
  // Before the first frame the next request tries again, and a relaunch
  // finds the mark either way
  if (navigator == null) {
    _presented = false;
    return;
  }
  await navigator.pushAndRemoveUntil(
    MaterialPageRoute<void>(builder: (_) => const MovedScreen()),
    (_) => false,
  );
}

enum _Phase { clearing, clear, stuck }

// Clears this phone the moment it shows. The service graph behind the app was
// built on keys that are gone afterwards, so it ends at closing the app
class MovedScreen extends StatefulWidget {
  const MovedScreen({super.key});

  @override
  State<MovedScreen> createState() => _MovedScreenState();
}

class _MovedScreenState extends State<MovedScreen> {
  late final TerminalWipe _wipe = context.read<TerminalWipe>();
  _Phase _phase = _Phase.clearing;

  @override
  void initState() {
    super.initState();
    // Shown at launch from the mark, so later reports must not stack a second
    _presented = true;
    _clear();
  }

  Future<void> _clear() async {
    if (_phase != _Phase.clearing) setState(() => _phase = _Phase.clearing);
    try {
      await _wipe.run();
      await SessionMovedMark.clear();
      if (mounted) setState(() => _phase = _Phase.clear);
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.stuck);
    }
  }

  @override
  Widget build(BuildContext context) {
    // iOS ignores programmatic exits, so there the user closes it
    final canClose = defaultTargetPlatform != TargetPlatform.iOS;
    final (title, lead) = switch (_phase) {
      _Phase.clearing => (BackupCopy.movedTitle, BackupCopy.movedClearing),
      _Phase.clear => (
          BackupCopy.movedTitle,
          canClose ? BackupCopy.movedClose : BackupCopy.movedSwipe
        ),
      _Phase.stuck => (BackupCopy.movedStuckTitle, BackupCopy.movedStuck),
    };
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
                  const SizedBox(height: 230, child: Center(child: _Badge())),
                  Text(title,
                      textAlign: TextAlign.center,
                      style: Warm.welcomeTitle.copyWith(fontSize: 30)),
                  const SizedBox(height: 10),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 272),
                      child: AnimatedSwitcher(
                        duration: Warm.quick,
                        child: Text(lead,
                            key: ValueKey(lead),
                            textAlign: TextAlign.center,
                            style: Warm.pageLead),
                      ),
                    ),
                  ),
                  if (_phase == _Phase.clearing)
                    const Padding(
                      padding: EdgeInsets.only(top: 26),
                      child: Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Warm.inkSoft),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (_phase == _Phase.stuck)
                    WarmButton(label: BackupCopy.tryAgain, onTap: _clear)
                  else if (_phase == _Phase.clear && canClose)
                    WarmButton(
                      label: BackupCopy.closeMiuchio,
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

class _Badge extends StatelessWidget {
  const _Badge();

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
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
        child:
            const Icon(Icons.smartphone_outlined, size: 34, color: Warm.ctaInk),
      ),
    );
  }
}
