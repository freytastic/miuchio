import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cg;
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/authority_records.dart';
import 'package:miuchio/e2ee/epoch_rotator.dart' show IdentityMismatchException;
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/invite.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/invite_api.dart';
import 'package:miuchio/e2ee/sealed_time.dart';
import 'package:miuchio/e2ee/prekey_api.dart';
import 'package:miuchio/e2ee/prekey_bundle.dart';
import 'package:miuchio/e2ee/x3dh_session.dart';
import 'package:miuchio/secure_store/key_handle_adapter.dart';

import '../_sodium_setup.dart';
import '_admin_test_helpers.dart';
import '_authority_test_helpers.dart';

class _ByHandlePrekeyApi implements PrekeyApi {
  final PrekeyBundle bundle;
  _ByHandlePrekeyApi(this.bundle);

  @override
  Future<PrekeyBundle> fetchPrekeyBundleByHandle(String handle) async => bundle;

  @override
  Future<PrekeyBundle> fetchPrekeyBundle(String userId) =>
      throw UnimplementedError();
  @override
  Future<int> opkCount() async => 0;

  @override
  Future<OwnKeys> fetchOwnKeys() async => OwnKeys(
      ikPub: Uint8List(0),
      lkPub: Uint8List(0),
      spkPub: Uint8List(0),
      spkTs: null);
  @override
  Future<void> replenishOpks(
      {required List<PrekeyOpk> opks, required Uint8List replenishSig}) async {}
  @override
  Future<void> rotateSpk(
      {required Uint8List spkPub,
      required Uint8List spkSig,
      required int spkTs,
      required Uint8List rotationSig}) async {}
  @override
  Future<void> upsertIdentity(
      {required Uint8List ikPub,
      required Uint8List lkPub,
      required Uint8List spkPub,
      required Uint8List spkSig,
      required int spkTs}) async {}
}

class _CaptureInviteApi implements InviteApi {
  String? albumId;
  String? targetMiuchioId;
  Uint8List? ekPub;
  int? opkIdx;
  List<DeliverEnvelope> envelopes = const [];
  final List<SignedNote> notes = [];
  final List<Uint8List?> times = [];
  List<SignedNote> extraNotes = const [];
  // Set to answer the first delivery the way the server does for a returning
  // member, with the token and generation it already holds
  MemberTokenMismatch? mismatch;

  @override
  Future<Uint8List> deliverExistingUser({
    required String albumId,
    required String targetMiuchioId,
    required Uint8List ekPub,
    int? opkIdx,
    required List<DeliverEnvelope> envelopes,
    required SignedNote note,
    List<SignedNote> extraNotes = const [],
    Uint8List? timeCt,
  }) async {
    this.albumId = albumId;
    this.targetMiuchioId = targetMiuchioId;
    this.ekPub = ekPub;
    this.opkIdx = opkIdx;
    this.envelopes = envelopes;
    times.add(timeCt);
    notes.add(note);
    this.extraNotes = extraNotes;
    final m = mismatch;
    if (m != null) {
      mismatch = null;
      throw m;
    }
    return note.note.memberToken;
  }

  @override
  Future<void> postJoinComplete(
      {required String albumId,
      required int epoch,
      required Uint8List ekPubAdmin,
      required Uint8List sig}) async {}
}

String _pinKey(Uint8List albumId, Uint8List token) =>
    '${base64Encode(albumId)}:${base64Encode(token)}';

Uint8List _aad(Uint8List albumId, int epoch) {
  final out = Uint8List(20);
  out.setRange(0, 16, albumId);
  ByteData.sublistView(out, 16).setUint32(0, epoch, Endian.big);
  return out;
}

Future<Uint8List> _senderMsg(
    Uint8List albumId, int epoch, Uint8List wrap) async {
  final buf = Uint8List(20 + wrap.length);
  buf.setRange(0, 16, albumId);
  ByteData.sublistView(buf, 16, 20).setUint32(0, epoch, Endian.big);
  buf.setRange(20, buf.length, wrap);
  final h = await cg.Sha256().hash(buf);
  return Uint8List.fromList(h.bytes);
}

final _aliceToken = Uint8List.fromList(List.filled(32, 0xA1));

// Alice made the album, so her own note at term 0 is all the server holds
Future<({AlbumAuthority authority, FakeAuthorityApi api})> _creator(
    IdentityService alice, Uint8List albumId) async {
  final api = FakeAuthorityApi()
    ..notes = [
      await noteFor(alice,
          albumId: albumId, memberToken: _aliceToken, member: alice),
    ];
  final authority = memoryAuthority(api).authority;
  await authority.anchorCreator(
    albumId: albumId,
    selfToken: _aliceToken,
    ikPub: await alice.currentIkPub(),
    lkPub: await alice.currentLkPub(),
  );
  return (authority: authority, api: api);
}

void main() {
  setUpAll(ensureSodium);

  final fixed = DateTime.utc(2026, 5, 4, 12);
  final spkTs = fixed.millisecondsSinceEpoch ~/ 1000;
  final albumId = Uint8List.fromList(List.generate(16, (i) => i + 1));

  late Object
      aliceSvcRaw; // IdentityService, kept loosely typed for pub helpers

  test('inviteExistingUser wraps every epoch under one X3DH; invitee decrypts',
      () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    aliceSvcRaw = alice.svc;

    final aliceAks = AlbumKeyStore(alice.store);
    final mks = <int, Uint8List>{
      for (var e = 0; e < 3; e++)
        e: Uint8List.fromList(List.filled(32, 0x10 + e)),
    };
    for (final e in mks.keys) {
      await aliceAks.install(albumId, e, mks[e]!);
    }

    final aliceIkPub = await alice.svc.useIk<Uint8List>(
        (seed) async => (await KeyHandleAdapter.toEd25519(seed)).publicKey);
    final aliceLkPub = await alice.svc.useLk<Uint8List>(
        (priv) async => (await KeyHandleAdapter.toX25519(priv)).publicKey);

    // 3-DH bundle (no OPK): keeps the responder derive free of OPK plumbing
    final bobBundle =
        await buildResponderBundle(responder: bob.svc, spkTs: spkTs);

    final capture = _CaptureInviteApi();
    final initiator = InviteInitiator(
      prekeys: _ByHandlePrekeyApi(bobBundle),
      invites: capture,
      identity: alice.svc,
      aks: aliceAks,
      authority: (await _creator(alice.svc, albumId)).authority,
      selfToken: (_) => _aliceToken,
      now: () => fixed,
    );

    final token = await initiator.inviteExistingUser(
        miuchioId: 'K7F29QXM', albumId: albumId);
    expect(token.length, 32);
    expect(capture.targetMiuchioId, 'K7F29QXM');
    expect(capture.envelopes.length, 3);

    // The note vouches for the bundle's keys under the token proposed
    final note = capture.notes.single;
    expect(note.note.memberToken, equals(token));
    expect(note.note.generation, 1);
    expect(note.note.issuerTerm, 0);
    expect(note.note.ikPub, equals(bobBundle.ikPub));
    expect(note.note.lkPub, equals(bobBundle.lkPub));
    expect(await Sign.verify(aliceIkPub, note.note.signedBytes(), note.sig),
        isTrue);
    expect(capture.extraNotes, isEmpty);
    expect(
        await SealedTime.member(token)
            .open(aliceAks, albumId, capture.times.single!),
        InteractionBody.minuteOf(fixed));

    for (var i = 0; i < 3; i++) {
      final env = capture.envelopes[i];
      expect(env.epoch, i);
      expect(env.wrapNonce.length, 12);
      expect(env.wrapTagCt.length, 48);
      expect(env.senderSig.length, 64);

      // Reconstruct the 61B wire the server would hand back, then unwrap on Bob's side
      final wrap = Uint8List(1 + 12 + 48)
        ..[0] = 0x01
        ..setRange(1, 13, env.wrapNonce)
        ..setRange(13, 61, env.wrapTagCt);

      final bobSk = await X3dhSession.derive(
        identity: bob.svc,
        ekPub: capture.ekPub!,
        peerLkPub: aliceLkPub,
        opkIdx: capture.opkIdx,
        albumId: albumId,
      );
      final mk =
          await Aead.decrypt(wire: wrap, key: bobSk, aad: _aad(albumId, i));
      expect(mk, equals(mks[i]), reason: 'epoch $i MK must round-trip');

      // sender_sig verifies against Alice's IK
      final ok = await Sign.verify(
          aliceIkPub, await _senderMsg(albumId, i, wrap), env.senderSig);
      expect(ok, isTrue, reason: 'epoch $i sender_sig must verify');

      bobSk.fillRange(0, bobSk.length, 0);
    }

    expect(aliceSvcRaw, isNotNull);
  });

  test('pins the invite bundle IK under the returned member_token', () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final aliceAks = AlbumKeyStore(alice.store);
    await aliceAks.install(
        albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));

    final bobBundle =
        await buildResponderBundle(responder: bob.svc, spkTs: spkTs);

    final pins = <String, Uint8List>{};
    final pinner = InviteIdentityPinner(
      pinnedIk: (a, t) => pins[_pinKey(a, t)],
      pin: (a, t, ik) async => pins[_pinKey(a, t)] = ik,
    );

    final token = await InviteInitiator(
      prekeys: _ByHandlePrekeyApi(bobBundle),
      invites: _CaptureInviteApi(),
      identity: alice.svc,
      aks: aliceAks,
      authority: (await _creator(alice.svc, albumId)).authority,
      selfToken: (_) => _aliceToken,
      pinner: pinner,
      now: () => fixed,
    ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId);

    // pinned under the SAME token the roster will later show, to the exact IK
    // the MK wraps went to
    expect(pins[_pinKey(albumId, token)], equals(bobBundle.ikPub));
  });

  test('a returning member showing another identity key is refused', () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final aliceAks = AlbumKeyStore(alice.store);
    await aliceAks.install(
        albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));

    final bobBundle =
        await buildResponderBundle(responder: bob.svc, spkTs: spkTs);

    // A kicked member comes back on the token they held, pinned to a key
    // that is not the one in this bundle
    final reusedToken = Uint8List.fromList(List.filled(32, 0xAB));
    final priorIk = Uint8List.fromList(List.filled(32, 0x77));
    final pins = <String, Uint8List>{_pinKey(albumId, reusedToken): priorIk};
    final pinner = InviteIdentityPinner(
      pinnedIk: (a, t) => pins[_pinKey(a, t)],
      pin: (a, t, ik) async => pins[_pinKey(a, t)] = ik,
    );
    final capture = _CaptureInviteApi()
      ..mismatch = MemberTokenMismatch(memberToken: reusedToken, generation: 2);

    await expectLater(
      InviteInitiator(
        prekeys: _ByHandlePrekeyApi(bobBundle),
        invites: capture,
        identity: alice.svc,
        aks: aliceAks,
        authority: (await _creator(alice.svc, albumId)).authority,
        selfToken: (_) => _aliceToken,
        pinner: pinner,
        now: () => fixed,
      ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId),
      throwsA(isA<IdentityMismatchException>()),
    );

    // Nothing was vouched for the returning token, and the pin stands
    expect(capture.notes, hasLength(1));
    expect(pins[_pinKey(albumId, reusedToken)], equals(priorIk));
  });

  test('a returning member is vouched for on the token the server holds',
      () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final aliceAks = AlbumKeyStore(alice.store);
    await aliceAks.install(
        albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));
    final bobBundle =
        await buildResponderBundle(responder: bob.svc, spkTs: spkTs);

    final reusedToken = Uint8List.fromList(List.filled(32, 0xAB));
    final pins = <String, Uint8List>{
      _pinKey(albumId, reusedToken): bobBundle.ikPub,
    };
    final capture = _CaptureInviteApi()
      ..mismatch = MemberTokenMismatch(memberToken: reusedToken, generation: 3);

    final token = await InviteInitiator(
      prekeys: _ByHandlePrekeyApi(bobBundle),
      invites: capture,
      identity: alice.svc,
      aks: aliceAks,
      authority: (await _creator(alice.svc, albumId)).authority,
      selfToken: (_) => _aliceToken,
      pinner: InviteIdentityPinner(
        pinnedIk: (a, t) => pins[_pinKey(a, t)],
        pin: (a, t, ik) async => pins[_pinKey(a, t)] = ik,
      ),
      now: () => fixed,
    ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId);

    expect(token, equals(reusedToken));
    expect(capture.notes, hasLength(2));
    final retry = capture.notes.last;
    expect(retry.note.memberToken, equals(reusedToken));
    expect(retry.note.generation, 3);
    expect(
        await SealedTime.member(reusedToken)
            .open(aliceAks, albumId, capture.times.last!),
        InteractionBody.minuteOf(fixed));
    expect(
        await Sign.verify(await alice.svc.currentIkPub(),
            retry.note.signedBytes(), retry.sig),
        isTrue);
  });

  test('after a handover every member is vouched for again under the new term',
      () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final carol = await newResponderIdentity(now: fixed);
    final bobToken = Uint8List.fromList(List.filled(32, 0xB2));
    final bobAks = AlbumKeyStore(bob.store);
    await bobAks.install(albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));

    final aliceNote = await noteFor(alice.svc,
        albumId: albumId, memberToken: _aliceToken, member: alice.svc);
    final api = FakeAuthorityApi()
      ..adminTerm = 1
      ..notes = [
        aliceNote,
        await noteFor(alice.svc,
            albumId: albumId, memberToken: bobToken, member: bob.svc),
      ];
    api.handovers = [
      await nextHandover(alice.svc,
          albumId: albumId,
          chain: const [],
          oldToken: _aliceToken,
          newToken: bobToken,
          newAdmin: bob.svc),
    ];
    // Alice invited Bob, then handed the album to him
    final authority = memoryAuthority(api).authority;
    await authority.adoptAnchor(albumId, aliceNote);

    final capture = _CaptureInviteApi();
    await InviteInitiator(
      prekeys: _ByHandlePrekeyApi(
          await buildResponderBundle(responder: carol.svc, spkTs: spkTs)),
      invites: capture,
      identity: bob.svc,
      aks: bobAks,
      authority: authority,
      selfToken: (_) => bobToken,
      now: () => fixed,
    ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId);

    expect(capture.notes.single.note.issuerTerm, 1);
    final bobIk = await bob.svc.currentIkPub();
    final reissued = {
      for (final n in capture.extraNotes)
        AlbumAuthority.tokenHex(n.note.memberToken): n,
    };
    expect(reissued.keys, {
      AlbumAuthority.tokenHex(_aliceToken),
      AlbumAuthority.tokenHex(bobToken),
    });
    for (final n in capture.extraNotes) {
      expect(n.note.issuerTerm, 1);
      expect(await Sign.verify(bobIk, n.note.signedBytes(), n.sig), isTrue);
    }
    expect(reissued[AlbumAuthority.tokenHex(_aliceToken)]!.note.ikPub,
        await alice.svc.currentIkPub());
  });

  test('a member no trusted admin vouched for stops the invite', () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final mallory = await newResponderIdentity(now: fixed);
    final aliceAks = AlbumKeyStore(alice.store);
    await aliceAks.install(
        albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));
    final creator = await _creator(alice.svc, albumId);
    creator.api.notes.add(await noteFor(mallory.svc,
        albumId: albumId,
        memberToken: Uint8List.fromList(List.filled(32, 0x99)),
        member: mallory.svc));
    final capture = _CaptureInviteApi();

    await expectLater(
      InviteInitiator(
        prekeys: _ByHandlePrekeyApi(
            await buildResponderBundle(responder: bob.svc, spkTs: spkTs)),
        invites: capture,
        identity: alice.svc,
        aks: aliceAks,
        authority: creator.authority,
        selfToken: (_) => _aliceToken,
        now: () => fixed,
      ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId),
      throwsA(isA<IdentityMismatchException>()),
    );
    expect(capture.notes, isEmpty);
  });

  test('tampered AAD (wrong epoch) fails authentication', () async {
    final alice = await newResponderIdentity(now: fixed);
    final bob = await newResponderIdentity(now: fixed);
    final aliceAks = AlbumKeyStore(alice.store);
    await aliceAks.install(
        albumId, 0, Uint8List.fromList(List.filled(32, 0x55)));

    final bobBundle =
        await buildResponderBundle(responder: bob.svc, spkTs: spkTs);
    final capture = _CaptureInviteApi();
    await InviteInitiator(
      prekeys: _ByHandlePrekeyApi(bobBundle),
      invites: capture,
      identity: alice.svc,
      aks: aliceAks,
      authority: (await _creator(alice.svc, albumId)).authority,
      selfToken: (_) => _aliceToken,
      now: () => fixed,
    ).inviteExistingUser(miuchioId: 'K7F29QXM', albumId: albumId);

    final env = capture.envelopes.single;
    final wrap = Uint8List(61)
      ..[0] = 0x01
      ..setRange(1, 13, env.wrapNonce)
      ..setRange(13, 61, env.wrapTagCt);
    final bobSk = await X3dhSession.derive(
      identity: bob.svc,
      ekPub: capture.ekPub!,
      peerLkPub: await alice.svc.useLk<Uint8List>(
          (priv) async => (await KeyHandleAdapter.toX25519(priv)).publicKey),
      opkIdx: capture.opkIdx,
      albumId: albumId,
    );
    // Decrypt with the wrong epoch in the AAD → tag mismatch
    expect(
      () => Aead.decrypt(wire: wrap, key: bobSk, aad: _aad(albumId, 99)),
      throwsA(isA<AeadAuthFailed>()),
    );
  });
}
