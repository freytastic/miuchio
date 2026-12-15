import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/api/realtime_service.dart';
import 'package:miuchio/data/shelf_sync.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/diagnostics/fx.dart';
import 'package:miuchio/diagnostics/trace.dart';
import 'package:miuchio/e2ee/epoch_processor.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/data/api/session_refresher.dart';
import 'package:miuchio/app/app.dart' show rootNavigatorKey;
import 'package:miuchio/domain/account/account_deletion.dart' show TerminalWipe;
import 'package:miuchio/app/profile_recovery.dart';
import 'package:miuchio/domain/account/account_gate.dart';
import 'package:miuchio/domain/account/sign_in_gate.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/ui/backup/keys_lost_screen.dart';
import 'package:miuchio/ui/backup/moved_screen.dart';
import 'package:miuchio/ui/backup/welcome_back_screen.dart';
import 'package:miuchio/e2ee/rotation_recovery.dart';
import 'package:miuchio/ui/screens/account_conflict_screens.dart';
import 'package:miuchio/ui/screens/erase_installation_flow.dart';
import 'package:miuchio/ui/screens/onboarding_screen.dart';
import 'package:miuchio/ui/screens/main_shell.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/hello_wordmark.dart';
import 'package:miuchio/ui/widgets/polaroid_stage.dart';

class LandingPage extends StatefulWidget {
  const LandingPage({super.key});

  @override
  State<LandingPage> createState() => _LandingPageState();
}

// Reconcile outside the widget lifetime so refusals still discard credentials
Future<AccountGateOutcome> reconcileAccount({
  required SignInGate gate,
  required String? userId,
  required Future<void> Function() discardSession,
}) async {
  AccountGateOutcome outcome;
  if (userId == null) {
    outcome = AccountGateOutcome.connectionRequired;
  } else {
    try {
      outcome = await gate.resolve(userId);
    } catch (_) {
      outcome = AccountGateOutcome.connectionRequired;
    }
  }
  if (!AccountGate.admitsShelf(outcome) &&
      !AccountGate.retainsSession(outcome)) {
    await discardSession();
  }
  return outcome;
}

// /me omits email and display name, so the shelf starts from what was stored
Future<void> restoreCachedAccount(AppState appState) async {
  final storage = StorageService();
  final email = await storage.getEmail();
  final name = await storage.getName();
  final userId = await storage.getUserId();
  if (email != null) appState.setEmail(email);
  if (name != null) appState.setProfileName(name);
  if (userId != null) appState.setCachedUserId(userId);
}

// Brings a signed in session up to date. Completes once the shelf can show
// its albums, name and photo, the rest of the key upkeep carries on behind
Future<void> warmSession(BuildContext context) {
  final shelf = Completer<void>();
  unawaited(_warm(
    shelf: shelf,
    catalog: context.read<AlbumCatalog>(),
    appState: context.read<AppState>(),
    identity: context.read<IdentityService>(),
    epochProcessor: context.read<EpochProcessor>(),
    rotationRecovery: context.read<RotationRecoveryScheduler>(),
    gate: context.read<SignInGate>(),
    wipe: context.read<TerminalWipe>(),
    backup: context.read<BackupWriter>(),
    realtime: context.read<RealtimeService>(),
    profile: context.read<ProfileRecovery>(),
  ));
  return shelf.future;
}

Future<void> _warm({
  required Completer<void> shelf,
  required AlbumCatalog catalog,
  required AppState appState,
  required IdentityService identity,
  required EpochProcessor epochProcessor,
  required RotationRecoveryScheduler rotationRecovery,
  required SignInGate gate,
  required TerminalWipe wipe,
  required BackupWriter backup,
  required RealtimeService realtime,
  required ProfileRecovery profile,
}) async {
  try {
    try {
      await SessionRefresher().renewIfDue();
    } catch (_) {}

    final userData = await Trace.measure<Map<String, dynamic>?>(
      'coldstart.identity',
      UserService().getMe,
    );
    if (userData != null) appState.setUserData(userData);

    // Use the cached account ID when /users/me is unavailable
    final userId =
        userData?['id'] as String? ?? await StorageService().getUserId();
    final outcome = await reconcileAccount(
      gate: gate,
      userId: userId,
      discardSession: StorageService().deleteAuth,
    );
    if (!AccountGate.admitsShelf(outcome)) {
      _presentGateRefusal(outcome, wipe,
          restoreFor: userData?['has_backup'] == true ? userId : null);
      return;
    }
    backup.admit(userId!);
    // Not before the gate, so nothing live touches keys a restore may replace
    unawaited(realtime.connect());

    final listed = await loadShelf(
      catalog: catalog,
      fetch: AlbumService().getMyAlbums,
      restore: appState.setAlbums,
      apply: appState.applyListing,
    );

    final albumIds = <Uint8List>[];
    for (final a in appState.albums) {
      // Malformed album IDs are skipped
      final b = uuidToBytes(a.id);
      if (b != null) albumIds.add(b);
    }
    final caughtUp =
        await _settleKeys(identity, epochProcessor, appState, albumIds);
    try {
      await profile.recover(appState.albums);
    } catch (_) {/* tried again on the next launch */}
    if (!shelf.isCompleted) shelf.complete();

    // A restored phone settled nothing above. A cached or failed listing may
    // miss albums whose wraps still need a held prekey
    if (listed && caughtUp && await identity.albumKeysCaughtUp()) {
      try {
        await identity.settleSpkState();
      } catch (_) {/* diagnostics are logged inside */}
    }
    // Rotating needs a settled identity and caught up album keys
    await rotationRecovery.checkAll(albumIds);
  } finally {
    if (!shelf.isCompleted) shelf.complete();
  }
}

// Key setup runs after navigation while AppState tracks album sync. True when
// every album caught up
Future<bool> _settleKeys(
    IdentityService identity,
    EpochProcessor epochProcessor,
    AppState appState,
    List<Uint8List> albumIds) async {
  try {
    await identity.bootstrap();
  } catch (_) {/* logged via identity.cryptoReady error */}
  // Reconcile and rotate under the shared SPK transition lock
  try {
    await identity.settleSpkState();
  } catch (_) {/* diagnostics are logged inside */}
  try {
    // Bootstrap fills the OPK target while steady state refills on consumption
    await identity.replenishOpks(
      target: kTargetOpkPool,
      trigger: kTargetOpkPool,
    );
  } catch (_) {/* best effort */}
  // Key sync outlives this screen and must clear its app level state after unmount
  return syncAlbumKeys(
    appState: appState,
    albumIds: albumIds,
    catchUp: (ids) => epochProcessor.catchUp(ids.single),
  );
}

void _toSignIn(BuildContext ctx) => Navigator.of(ctx).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const OnboardingScreen()),
      (_) => false,
    );

// iOS ignores programmatic exits, so go back to sign in there
void _leaveForOldPhone(BuildContext ctx) =>
    Platform.isIOS ? _toSignIn(ctx) : SystemNavigator.pop();

// Use the root navigator after Landing has been replaced
void _presentGateRefusal(AccountGateOutcome outcome, TerminalWipe wipe,
    {String? restoreFor}) {
  if (outcome == AccountGateOutcome.moved) {
    unawaited(presentAccountMoved());
    return;
  }
  final Widget screen = switch (outcome) {
    AccountGateOutcome.lostDevice when restoreFor != null => WelcomeBackScreen(
        userId: restoreFor,
        onOldPhone: _leaveForOldPhone,
      ),
    AccountGateOutcome.lostDevice => const KeysLostScreen(onSignIn: _toSignIn),
    AccountGateOutcome.connectionRequired => const ConnectionRequiredScreen(),
    _ => AccountBelongsToAnotherScreen(
        onUseOwnerAccount: (ctx) => Navigator.of(ctx).pushAndRemoveUntil(
          MaterialPageRoute<void>(builder: (_) => const OnboardingScreen()),
          (_) => false,
        ),
        onEraseInstallation: (ctx) => confirmAndEraseInstallation(ctx, wipe),
      ),
  };
  rootNavigatorKey.currentState?.pushAndRemoveUntil(
    MaterialPageRoute<void>(builder: (_) => screen),
    (_) => false,
  );
}

class _LandingPageState extends State<LandingPage> {
  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    final appState = context.read<AppState>();
    final valid = await StorageService().isValid();

    if (valid) {
      await restoreCachedAccount(appState);
      if (mounted) unawaited(warmSession(context));
    }

    if (!mounted) return;

    // Preview builds show the first page without signing out
    final intro = !valid || Fx.intro;
    // Decode the photos and the pen behind the route fade
    if (intro) {
      PolaroidStage.prewarm();
      WordmarkPrep.prewarm(kWordmarkMiuchio);
    }
    final destination =
        intro ? OnboardingScreen(preview: valid) : const MainShell();

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, __, ___) => destination,
        transitionsBuilder: (_, a, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Warm.ground,
      body: Center(
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: Warm.cta,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [
              BoxShadow(
                color: Color(0x2E3B281E),
                blurRadius: 30,
                offset: Offset(0, 8),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: const HelloWordmark(
            glyphs: kWordmarkM,
            height: 22,
            color: Warm.ctaInk,
            duration: Duration(milliseconds: 900),
            semanticsLabel: 'Miuchio',
          ),
        ),
      ),
    );
  }
}

String uuidStringFromBytes(Uint8List b) {
  final s = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}'
      '-${s.substring(16, 20)}-${s.substring(20)}';
}

// True when every album caught up
Future<bool> syncAlbumKeys({
  required AppState appState,
  required List<Uint8List> albumIds,
  required Future<void> Function(List<Uint8List>) catchUp,
}) async {
  if (albumIds.isEmpty) return true;
  final ids = albumIds.map(uuidStringFromBytes).toList();
  final span = Trace.start('sync.albumKeys', fields: {'albums': ids.length});
  appState.markSyncing(ids);

  var cursor = 0;
  var all = true;
  Future<void> worker() async {
    while (true) {
      final i = cursor++;
      if (i >= albumIds.length) return;
      try {
        await catchUp([albumIds[i]]);
      } catch (_) {
        all = false;
      } finally {
        appState.clearSyncing(ids[i]);
      }
    }
  }

  const maxConcurrent = 2;
  final workers = <Future<void>>[
    for (var i = 0; i < maxConcurrent && i < albumIds.length; i++) worker(),
  ];

  try {
    await Future.wait(workers);
    // Installed keys may unlock previously unreadable titles
    appState.refreshAlbumNames();
    span.end();
  } catch (e) {
    all = false;
    span.fail(Trace.reasonOf(e));
  } finally {
    // Release sync state after unexpected worker failures
    for (final id in ids) {
      appState.clearSyncing(id);
    }
  }
  return all;
}
