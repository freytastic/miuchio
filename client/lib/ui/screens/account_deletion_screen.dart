import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/account/account_deletion.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/backup/restore_prints.dart';
import 'package:miuchio/ui/screens/account_deleted_screen.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

enum _Phase { working, offline, stuck, unconfirmed }

// Server silence keeps the app blocked until the user chooses the next action
class AccountDeletionScreen extends StatefulWidget {
  final AccountDeletion deletion;
  final DeletionPlan? plan;
  final LeaveChoice choice;
  final WidgetBuilder? onNotAccepted;

  const AccountDeletionScreen({
    super.key,
    required this.deletion,
    this.plan,
    this.choice = LeaveChoice.everything,
    this.onNotAccepted,
  });

  @override
  State<AccountDeletionScreen> createState() => _AccountDeletionScreenState();
}

class _AccountDeletionScreenState extends State<AccountDeletionScreen> {
  _Phase _phase = _Phase.working;

  @override
  void initState() {
    super.initState();
    final plan = widget.plan;
    _run(plan != null
        ? () => widget.deletion.confirm(plan, choice: widget.choice)
        : () async =>
            await widget.deletion.resume() ?? DeletionResult.notAccepted);
  }

  Future<void> _run(Future<DeletionResult> Function() step) async {
    setState(() => _phase = _Phase.working);
    final nav = Navigator.of(context);
    try {
      final result = await step();
      if (!mounted) return;
      switch (result) {
        case DeletionResult.deleted:
          nav.pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const AccountDeletedScreen()),
            (_) => false,
          );
        case DeletionResult.unconfirmed:
          setState(() => _phase = _Phase.unconfirmed);
        case DeletionResult.planChanged:
        case DeletionResult.notAccepted:
          final next = widget.onNotAccepted;
          if (next != null) {
            nav.pushReplacement(MaterialPageRoute(builder: next));
          } else {
            nav.pop(result);
          }
      }
    } on WipeIncomplete {
      if (mounted) setState(() => _phase = _Phase.stuck);
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.offline);
    }
  }

  Future<DeletionResult> _resume() async =>
      await widget.deletion.resume() ?? DeletionResult.notAccepted;

  @override
  Widget build(BuildContext context) {
    final (title, body) = switch (_phase) {
      _Phase.working => ('Deleting your account', 'Keep Miuchio open.'),
      _Phase.offline => (
          'Couldn’t reach Miuchio',
          'It may already be deleting. Connect and try again.',
        ),
      _Phase.stuck => (
          'Couldn’t clear this phone',
          'Your account is deleted. Some of its data is still here.',
        ),
      _Phase.unconfirmed => (
          'Finish deleting?',
          'Your account isn’t fully deleted yet.',
        ),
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
              child: Stack(
                children: [
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: RestorePrints(
                        develop: kAlwaysDismissedAnimation, leaving: true),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: Warm.quick,
                            child: _Words(
                              key: ValueKey(_phase),
                              title: title,
                              body: body,
                              busy: _phase == _Phase.working,
                            ),
                          ),
                        ),
                      ),
                      ..._actions(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _actions() => switch (_phase) {
        _Phase.working => const [],
        _Phase.offline || _Phase.stuck => [
            WarmButton(label: 'Try again', onTap: () => _run(_resume)),
          ],
        _Phase.unconfirmed => [
            WarmButton(
              label: 'Continue deleting',
              onTap: () => _run(widget.deletion.continueDeleting),
            ),
            const SizedBox(height: 4),
            Center(
              child: WarmTextButton(
                label: 'Keep my account',
                onTap: () => _run(widget.deletion.keepAccount),
              ),
            ),
          ],
      };
}

class _Words extends StatelessWidget {
  final String title;
  final String body;
  final bool busy;

  const _Words({
    super.key,
    required this.title,
    required this.body,
    required this.busy,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title,
            textAlign: TextAlign.center,
            style: Warm.welcomeTitle.copyWith(fontSize: 28)),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 272),
          child: Text(body, textAlign: TextAlign.center, style: Warm.pageLead),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.only(top: 26),
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Warm.inkSoft),
            ),
          ),
      ],
    );
  }
}
