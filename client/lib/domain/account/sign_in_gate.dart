import 'dart:typed_data';

import 'package:miuchio/data/storage/account_owner.dart';

import 'account_gate.dart';

typedef IdentityPair = ({Uint8List? ik, Uint8List? lk});
typedef LocalIdentityReader = Future<IdentityPair> Function();
typedef LocalGenerationReader = Future<int> Function();
typedef ServerIdentityReader = Future<ServerIdentity> Function();
// Detects vault material beyond the identity pair
typedef ResidualVaultProbe = Future<bool> Function();
typedef RestorePendingProbe = Future<bool> Function();

// Whether this phone's session has met the server's key generation. Until it
// has, the gate needs the server, or keys a restore replaced could sign in
// while that one request fails
abstract class SessionCheckStore {
  Future<bool> checked();
  Future<void> forget();
  Future<void> confirm();
}

// Refuses foreign owners before persistence, then resolves authenticated state
class SignInGate {
  final AccountOwnerStore _owner;
  final LocalIdentityReader _readLocalIdentity;
  final LocalGenerationReader _readLocalGeneration;
  final ServerIdentityReader _readServerIdentity;
  final ResidualVaultProbe _hasResidualVault;
  final RestorePendingProbe _restorePending;
  final SessionCheckStore _sessionCheck;

  SignInGate({
    required AccountOwnerStore owner,
    required LocalIdentityReader readLocalIdentity,
    required LocalGenerationReader readLocalGeneration,
    required ServerIdentityReader readServerIdentity,
    required ResidualVaultProbe hasResidualVault,
    required RestorePendingProbe restorePending,
    required SessionCheckStore sessionCheck,
  })  : _owner = owner,
        _readLocalIdentity = readLocalIdentity,
        _readLocalGeneration = readLocalGeneration,
        _readServerIdentity = readServerIdentity,
        _hasResidualVault = hasResidualVault,
        _restorePending = restorePending,
        _sessionCheck = sessionCheck;

  // False means this installation belongs to another account
  Future<bool> admits(String authenticatedUserId) async {
    final bound = await _owner.read();
    return bound == null || bound == authenticatedUserId;
  }

  // Before a new session is stored, so a crash before its check cannot leave
  // it marked as checked
  Future<void> beginSession() => _sessionCheck.forget();

  Future<AccountGateOutcome> resolve(String authenticatedUserId) async {
    // Keys from a half done restore may match the server yet are about to be
    // deleted, so the phone stays locked until a restore finishes or cleans up
    if (await _restorePending()) return AccountGateOutcome.lostDevice;
    final bound = await _owner.read();
    final local = await _readLocalIdentity();
    final residual = await _hasResidualVault();
    final server = await _readServerIdentity();

    final outcome = AccountGate.classify(
      boundOwner: bound,
      authenticatedUserId: authenticatedUserId,
      localIk: local.ik,
      localLk: local.lk,
      localGeneration: await _readLocalGeneration(),
      hasResidualVault: residual,
      server: server,
      sessionChecked: await _sessionCheck.checked(),
    );
    if (server.state != ServerIdentityState.unavailable &&
        outcome != AccountGateOutcome.moved) {
      await _sessionCheck.confirm();
    }

    // Bind only when the vault is provably attributable to this account
    switch (outcome) {
      case AccountGateOutcome.newAccount:
      case AccountGateOutcome.adoptUnbound:
        await _owner.bind(authenticatedUserId);
      case AccountGateOutcome.proceed:
      case AccountGateOutcome.lostDevice:
      case AccountGateOutcome.blockedDifferentAccount:
      case AccountGateOutcome.unclaimedVault:
      case AccountGateOutcome.connectionRequired:
      case AccountGateOutcome.moved:
        break;
    }
    return outcome;
  }
}
