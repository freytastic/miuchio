import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/album_summary.dart';
import 'package:miuchio/domain/account/account_deletion.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/screens/account_deletion_screen.dart';
import 'package:miuchio/ui/settings/keep_or_delete.dart';
import 'package:miuchio/ui/settings/settings_copy.dart';
import 'package:miuchio/ui/settings/settings_page.dart';
import 'package:miuchio/ui/shelf/album_print.dart';
import 'package:miuchio/ui/shelf/shelf_data.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';
import 'package:provider/provider.dart';

const _holdFor = Duration(milliseconds: 1800);

// Albums this account administers go for everyone, so each is ticked on its own
class DeleteAccountScreen extends StatefulWidget {
  final AccountDeletion deletion;

  const DeleteAccountScreen({super.key, required this.deletion});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  DeletionPlan? _plan;
  bool _failed = false;
  bool _changed = false;
  bool _deleting = false;
  final Set<String> _ticked = {};
  LeaveChoice _choice = LeaveChoice.everything;

  @override
  void initState() {
    super.initState();
    _plan = widget.deletion.heldPlan(context.read<AppState>().userId);
    _load();
  }

  String _stamp(List<AlbumModel> albums) => ([
        for (final a in albums) '${a.id} ${a.myRole} ${a.activeMemberCount}'
      ]..sort()).join(',');

  Future<void> _load() async {
    final state = context.read<AppState>();
    setState(() => _failed = false);
    try {
      final plan = await widget.deletion
          .planFor(state.userId, _stamp(state.albums));
      if (!mounted) return;
      setState(() {
        if (!_sameStaying(_plan, plan)) _choice = LeaveChoice.everything;
        _plan = plan;
        _ticked.retainWhere((id) => plan.shared.any((a) => a.albumId == id));
      });
    } catch (_) {
      if (mounted) setState(() => _failed = _plan == null);
    }
  }

  // Keeping was agreed to for these albums only
  static bool _sameStaying(DeletionPlan? a, DeletionPlan b) =>
      a != null &&
      setEquals({for (final x in a.left) x.albumId},
          {for (final x in b.left) x.albumId});

  bool get _ready {
    final plan = _plan;
    if (plan == null || _deleting) return false;
    return plan.shared.every((a) => _ticked.contains(a.albumId));
  }

  // Everything a hold agrees to
  (String, LeaveChoice) get _terms => (
        ([
          if (_plan case final plan?)
            for (final a in plan.albums) '${a.albumId} ${a.outcome.name}'
        ]..sort())
            .join(','),
        _choice,
      );

  Future<void> _delete((String, LeaveChoice) agreed) async {
    final plan = _plan;
    // A hold can finish before the rebuild that would have stopped it
    if (plan == null || !_ready || agreed != _terms) return;
    final messenger = ScaffoldMessenger.of(context);
    final rootNav = Navigator.of(context, rootNavigator: true);
    setState(() => _deleting = true);
    // The deletion screen owns the outcome from here, including a lost response
    final result = await rootNav.push<DeletionResult>(MaterialPageRoute(
      builder: (_) => AccountDeletionScreen(
          deletion: widget.deletion, plan: plan, choice: _choice),
    ));
    if (!mounted) return;
    setState(() => _deleting = false);
    // Successful deletion replaces the route stack and returns null
    if (result == null) return;
    if (result == DeletionResult.planChanged) {
      setState(() {
        _changed = true;
        _plan = null;
        _ticked.clear();
      });
      await _load();
      return;
    }
    messenger.showSnackBar(const SnackBar(
      content: Text('Your account was not deleted. Try again.'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final terms = _terms;
    final state = context.watch<AppState>();
    return SettingsPage(
      title: 'Delete account',
      children: [
        const SettingsFacts([
          (
            Icons.photo_album_outlined,
            'Albums you made are deleted for everyone in them.'
          ),
          (Icons.logout_rounded, 'You leave every album someone else made.'),
          (
            Icons.photo_outlined,
            'You choose what happens to what you added there. Albums you '
                'already left keep what you chose then.'
          ),
          (
            Icons.smartphone_outlined,
            'Photos people already saved stay on their phones.'
          ),
          (Icons.lock_outline_rounded, "This can't be undone."),
        ]),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text("Couldn't reach Miuchio.", style: Warm.pageSoft),
                ),
                WarmTextButton(label: 'Try again', onTap: _load),
              ],
            ),
          )
        else if (plan == null)
          const Padding(
            padding: EdgeInsets.only(top: 20),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: Warm.ink),
              ),
            ),
          )
        else if (plan.shared.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 10),
            child: Text(
              _changed
                  ? 'Your albums changed. Tick them again'
                  : 'These will be deleted for everyone',
              style: Warm.pageSubhead,
            ),
          ),
          for (final a in plan.shared)
            _AlbumTick(
              album: state.albums.where((m) => m.id == a.albumId).firstOrNull,
              name: state.albumDisplayName(a.albumId) ?? 'Untitled album',
              nameOf: (m) => state.memberDisplayName(a.albumId, m.memberToken),
              people: a.activeMemberCount,
              on: _ticked.contains(a.albumId),
              onTap: () => setState(() {
                if (!_ticked.remove(a.albumId)) _ticked.add(a.albumId);
              }),
            ),
        ],
        if (plan != null && plan.solo.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
                SettingsCopy.going(plan.solo.length + plan.shared.length),
                style: Warm.pageSoft),
          ),
        if (plan != null && plan.left.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: DeletionChoices(
              staying: plan.left.length,
              choice: _choice,
              onChanged:
                  _deleting ? (_) {} : (c) => setState(() => _choice = c),
            ),
          ),
        const SizedBox(height: 36),
        _HoldToDelete(
          enabled: _ready,
          busy: _deleting,
          terms: terms,
          onDone: () => _delete(terms),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Center(
            child: Text(
              plan != null && !_ready && !_deleting
                  ? 'Tick each album to continue'
                  : 'Press and hold to delete',
              style: Warm.pageSoft,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: WarmTextButton(
            label: 'Keep my account',
            color: Warm.ink,
            onTap: _deleting ? null : () => Navigator.of(context).maybePop(),
          ),
        ),
      ],
    );
  }
}

class _AlbumTick extends StatelessWidget {
  final AlbumModel? album;
  final String name;
  final String? Function(MemberPreview) nameOf;
  final int people;
  final bool on;
  final VoidCallback onTap;

  const _AlbumTick({
    required this.album,
    required this.name,
    required this.nameOf,
    required this.people,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final a = album;
    return Semantics(
      checked: on,
      label: name,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              _Cover(album: a),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: Warm.rowTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 5),
                    a == null || a.memberPreviews.isEmpty
                        ? Text('$people ${people == 1 ? 'person' : 'people'}',
                            style: Warm.pageSoft)
                        : PrintFaces(
                            albumId: a.id,
                            members: a.memberPreviews,
                            total: people,
                            nameOf: nameOf,
                            ring: Warm.ground,
                          ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration: Warm.quick,
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on ? Warm.warn : Colors.transparent,
                  border:
                      on ? null : Border.all(color: Warm.inkGhost, width: 1.6),
                ),
                child: on
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Warm.ground)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// The same cover the shelf print shows, decrypted from this phone's cache
class _Cover extends StatefulWidget {
  final AlbumModel? album;

  const _Cover({required this.album});

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  ShelfCovers? get _covers {
    try {
      return context.read<ShelfCovers>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final a = widget.album;
    if (a != null && a.previewMedia.isNotEmpty) {
      _covers?.ensureCover(a.id, a.previewMedia);
    }
  }

  @override
  Widget build(BuildContext context) {
    final covers = _covers;
    final a = widget.album;
    return ListenableBuilder(
      listenable: covers ?? const AlwaysStoppedAnimation(0),
      builder: (_, __) {
        final bytes = a == null ? null : covers?.bytes(a.id, 0);
        return Container(
          width: 46,
          height: 46,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Warm.wellEmpty,
            borderRadius: BorderRadius.circular(7),
            boxShadow: [
              BoxShadow(
                  color: Warm.shadow(0.16),
                  blurRadius: 3,
                  offset: const Offset(0, 1)),
            ],
          ),
          child: bytes == null
              ? const Icon(Icons.photo_outlined, size: 18, color: Warm.inkGhost)
              : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        );
      },
    );
  }
}

// Only completes while the finger stays down, so it can't be done by accident
class _HoldToDelete extends StatefulWidget {
  final bool enabled;
  final bool busy;
  final Object terms;
  final VoidCallback onDone;

  const _HoldToDelete({
    required this.enabled,
    required this.busy,
    required this.terms,
    required this.onDone,
  });

  @override
  State<_HoldToDelete> createState() => _HoldToDeleteState();
}

class _HoldToDeleteState extends State<_HoldToDelete>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fill =
      AnimationController(vsync: this, duration: _holdFor)
        ..addStatusListener((s) {
          if (s != AnimationStatus.completed) return;
          HapticFeedback.heavyImpact();
          _fill.value = 0;
          widget.onDone();
        });

  // A plan or choice that changed under the finger needs a new hold
  @override
  void didUpdateWidget(_HoldToDelete old) {
    super.didUpdateWidget(old);
    if (old.enabled && !widget.enabled || old.terms != widget.terms) _stop();
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  void _start() {
    if (!widget.enabled || widget.busy) return;
    HapticFeedback.selectionClick();
    _fill.forward();
  }

  void _stop() {
    if (_fill.isCompleted) return;
    _fill.animateBack(0, duration: Warm.quick, curve: Warm.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !widget.busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Delete account',
      hint: 'Press and hold',
      onLongPress: enabled ? widget.onDone : null,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => _start(),
        onTapUp: (_) => _stop(),
        onTapCancel: _stop,
        child: AnimatedOpacity(
          opacity: enabled || widget.busy ? 1 : 0.4,
          duration: Warm.quick,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(27),
            child: SizedBox(
              height: 54,
              child: AnimatedBuilder(
                animation: _fill,
                builder: (_, __) => Stack(
                  children: [
                    Positioned.fill(
                      child:
                          ColoredBox(color: Warm.warn.withValues(alpha: 0.1)),
                    ),
                    Positioned.fill(
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _fill.value,
                        child: const ColoredBox(color: Warm.warn),
                      ),
                    ),
                    Center(
                      child: widget.busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Warm.warn),
                            )
                          : Text(
                              'Delete account',
                              style: Warm.holdLabel.copyWith(
                                color: Color.lerp(Warm.warn, Warm.ground,
                                    (_fill.value * 2 - 0.6).clamp(0.0, 1.0)),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
