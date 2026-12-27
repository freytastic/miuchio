import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/e2ee/invite.dart';
import 'package:miuchio/ui/album/add_people_sheet.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/member_avatars.dart';
import 'package:miuchio/ui/people/people_screen.dart';
import 'package:miuchio/ui/people/roster_tally.dart';
import 'package:miuchio/ui/people/security_code.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/member_face.dart';

// One person across albums, grouped by key on this phone only
class _Person {
  final Uint8List ik;
  final List<({String albumId, String token})> seen = [];
  TrustState trust = TrustState.verified;
  String? name;

  _Person(this.ik);
}

const _worse = {
  TrustState.verified: 0,
  TrustState.unverified: 1,
  TrustState.changed: 2,
};

// Loads rosters and runs the same reconcile an album runs on open, so a
// changed key alarms here too
class _Roster {
  final AppState state;
  final IdentityTrust trust;
  final IdentityService identity;
  final AlbumService svc;
  final List<AlbumModel> Function() albums;
  // Single album view also lists invites, which have no key yet
  final bool withInvites;

  Map<String, _Person> people = {};
  List<AvatarMember> avatars = [];

  _Roster(
    BuildContext context, {
    required this.albums,
    required this.withInvites,
    AlbumService? service,
  })  : state = context.read<AppState>(),
        trust = context.read<IdentityTrust>(),
        identity = context.read<IdentityService>(),
        svc = service ?? AlbumService();

  Future<List<PersonEntry>?> held() async {
    final tally = RosterTally.instance;
    if (albums().every((a) => tally.held(state, a.id) == null)) return null;
    return _entries((a) async => tally.held(state, a.id) ?? const []);
  }

  Future<List<PersonEntry>> load() =>
      _entries((a) => RosterTally.instance.load(state, a, svc));

  Future<List<PersonEntry>> _entries(
      Future<List<AlbumMember>> Function(AlbumModel) membersOf) async {
    // Swapped in at the end so rows on screen stay tappable meanwhile
    final people = <String, _Person>{};
    final avatars = <AvatarMember>[];
    final invites = <PersonEntry>[];
    final mine = base64.encode(await identity.currentIkPub());
    for (final a in albums()) {
      final albumBytes = uuidToBytes(a.id);
      if (albumBytes == null) continue;
      final roster = <PeerIdentity>[];
      final Map<String, TrustState> states;
      try {
        final members = await membersOf(a);
        for (final m in members) {
          if (m.revoked) continue;
          final self = m.memberToken == a.memberToken;
          final pending = m.profile.nameCt == null && !self;
          avatars.add(AvatarMember(
            token: m.memberToken,
            name: state.memberDisplayName(a.id, m.memberToken),
            pending: pending,
            self: self,
          ));
          if (self) continue;
          if (pending && withInvites) {
            invites.add(PersonEntry(
              id: 'invite-${m.memberToken}',
              name: AlbumCopy.invitedShort,
              face: const SizedBox(),
              invited: true,
              detail: "Hasn't opened it yet",
            ));
            continue;
          }
          final ik = m.profile.ikPub;
          if (ik == null || ik.isEmpty) continue;
          final bytes = base64.decode(base64.normalize(ik));
          if (bytes.length != 32) continue;
          roster.add(PeerIdentity(memberToken: m.memberToken, ikPub: bytes));
        }
        if (roster.isEmpty) continue;
        final settle = RosterTally.instance.isCurrent(state, a.id, members)
            ? trust.reconcile
            : trust.judge;
        states =
            await settle(albumBytes, roster, myMemberToken: a.memberToken);
      } catch (_) {
        if (withInvites) rethrow;
        continue;
      }
      for (final peer in roster) {
        final s = states[peer.memberToken] ?? TrustState.unverified;
        // A stranger's row carrying our key only matters as an alarm
        if (base64.encode(peer.ikPub) == mine && s != TrustState.changed) {
          continue;
        }
        final p = people.putIfAbsent(
            base64.encode(peer.ikPub), () => _Person(peer.ikPub));
        p.seen.add((albumId: a.id, token: peer.memberToken));
        p.name ??= state.memberDisplayName(a.id, peer.memberToken);
        if (_worse[s]! > _worse[p.trust]!) p.trust = s;
      }
    }
    this.people = people;
    this.avatars = avatars;
    return [
      for (final e in people.entries)
        PersonEntry(
          id: e.key,
          name: e.value.name ?? AlbumCopy.unknownMember,
          face: _face(e.value, 40),
          trust: e.value.trust,
          detail: withInvites
              ? null
              : '${e.value.seen.length} '
                  'album${e.value.seen.length == 1 ? '' : 's'}',
        ),
      ...invites,
    ];
  }

  Future<void> open(BuildContext context, PersonEntry entry) async {
    final p = people[entry.id];
    if (p == null) return;
    // Numbers are per album, so both phones must compare the same one
    final first = p.seen.first;
    final albumBytes = uuidToBytes(first.albumId);
    if (albumBytes == null) return;
    final digits =
        await trust.safetyNumber(albumId: albumBytes, peerIkPub: p.ik);
    if (!context.mounted) return;
    final title = state.albumDisplayName(first.albumId) ?? 'an album';
    Future<void>? verifying;
    await showSecurityCode(
      context,
      name: entry.name,
      digits: digits,
      state: entry.trust,
      subtitle: withInvites ? title : 'Code for $title',
      face: _face(p, 46),
      onVerify: () {
        verifying = () async {
          try {
            await trust.markVerified(
                albumId: albumBytes, memberToken: first.token, peerIkPub: p.ik);
          } on VerificationNotSaved {
            // Session trust survives, but a restart restores the alarm
          }
        }();
      },
    );
    await verifying?.catchError((_) {});
  }
}

Future<void> openEveryone(BuildContext context, {AlbumService? service}) {
  final state = context.read<AppState>();
  final roster = _Roster(context,
      albums: () => state.albums, withInvites: false, service: service);
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => PeopleScreen(
      title: 'Security codes',
      subtitle: 'Everyone you share an album with',
      load: roster.load,
      held: roster.held,
      onOpen: (e) => roster.open(context, e),
    ),
  ));
}

// The album's roster without opening the album, as the shelf menu offers it
Future<void> openAlbumPeople(BuildContext context, AlbumModel album,
    {AlbumService? service}) async {
  final state = context.read<AppState>();
  final roster = _Roster(context,
      albums: () => [album], withInvites: true, service: service);
  final title = state.albumDisplayName(album.id) ?? 'This album';
  // No event says that an invited person finished joining
  RosterTally.instance.expire(album.id);

  Future<void> add() async {
    final albumBytes = uuidToBytes(album.id);
    if (albumBytes == null) return;
    final initiator = context.read<InviteInitiator>();
    final added = await AddPeopleSheet.show(
      context,
      albumId: album.id,
      albumTitle: title,
      members: [
        for (final a in roster.avatars)
          if (!a.pending) a
      ],
      myMiuchioId: state.miuchioId,
      onInvite: (miuchioId) =>
          initiator.inviteExistingUser(miuchioId: miuchioId, albumId: albumBytes),
    );
    if (added) RosterTally.instance.expire(album.id);
  }

  final admin = state.isAdminOf(album.id);
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => PeopleScreen(
      title: AlbumCopy.people,
      subtitle: title,
      load: roster.load,
      held: roster.held,
      onOpen: (e) => roster.open(context, e),
      onAdd: admin ? add : null,
      note: admin ? null : 'Only the owner can add people.',
      myFace: MemberFace(
        albumId: album.id,
        token: album.memberToken ?? '',
        name: state.memberDisplayName(album.id, album.memberToken ?? ''),
        size: 40,
        style: Warm.acFace.copyWith(fontSize: 40 * 0.36),
      ),
      iOwn: admin,
    ),
  ));
}

Widget _face(_Person p, double size) => MemberFace(
      albumId: p.seen.first.albumId,
      token: p.seen.first.token,
      name: p.name,
      size: size,
      style: Warm.acFace.copyWith(fontSize: size * 0.36),
    );
