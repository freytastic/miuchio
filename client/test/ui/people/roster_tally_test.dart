import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/ui/people/roster_tally.dart';
import 'package:miuchio/ui/providers/app_state.dart';

AlbumModel _album(String id, {int members = 2, int joins = 1}) => AlbumModel(
      id: id,
      nameCt: null,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      activeMemberCount: members,
      joins: joins,
    );

AlbumMember _member(String token) => AlbumMember.fromJson({
      'member_token': token,
      'role': 'member',
      'joined_at': '2026-01-01T00:00:00Z',
      'profile': <String, dynamic>{},
    });

class _Api extends AlbumService {
  final asked = <String>[];
  Completer<void>? gate;
  List<AlbumMember> members = [_member('me'), _member('ana')];

  @override
  Future<List<AlbumMember>> listMembers(String albumId) async {
    asked.add(albumId);
    final now = members;
    await gate?.future;
    return now;
  }
}

void main() {
  final tally = RosterTally.instance;
  final a = _album('a'), b = _album('b');
  late AppState state;
  late _Api api;

  setUp(() async {
    state = AppState()..setAlbums([a, b]);
    // The tally outlives a test, so each one is its own account
    state.setUserData({'id': '${identityHashCode(state)}'});
    api = _Api();
    await tally.load(state, a, api);
    await tally.load(state, b, api);
    api.asked.clear();
  });

  test('only the album whose members changed is asked again', () async {
    state.notifyMemberChanged('a');
    await tally.load(state, a, api);
    await tally.load(state, b, api);
    expect(api.asked, ['a']);
  });

  test('a moved count is noticed without an event', () async {
    state.setAlbums([a, _album('b', members: 3)]);
    await tally.load(state, a, api);
    await tally.load(state, b, api);
    expect(api.asked, ['b']);
  });

  test('a failed listing keeps the last one', () async {
    api.members = const [];
    tally.expire('a');
    final got = await tally.load(state, a, api);
    expect(got.map((m) => m.memberToken), ['me', 'ana']);
  });

  test('a list an open album fetched is reused', () async {
    api.members = [_member('me')];
    await tally.refresh(state, a, api);
    api.asked.clear();
    expect(await tally.load(state, a, api), hasLength(1));
    expect(api.asked, isEmpty);
  });

  test('coming back to an album asks again even with the same count', () async {
    state.setAlbums([_album('a', joins: 2), b]);
    expect(tally.isCurrent(state, 'a', tally.held(state, 'a')!), isFalse);
    await tally.load(state, a, api);
    expect(api.asked, ['a']);
  });

  test('a wiped album leaves nothing behind', () {
    tally.forgetAlbum('a');
    expect(tally.held(state, 'a'), isNull);
    expect(tally.held(state, 'b'), isNotNull);
  });

  test('a slow older list is never taken for the current one', () async {
    final gate = api.gate = Completer<void>();
    state.notifyMemberChanged('a');
    final older = tally.load(state, a, api);

    api
      ..gate = null
      ..members = [_member('me'), _member('bea')];
    state.notifyMemberChanged('a');
    final newer = await tally.load(state, a, api);
    gate.complete();

    expect(tally.isCurrent(state, 'a', await older), isFalse);
    expect(tally.isCurrent(state, 'a', newer), isTrue);
  });
}
