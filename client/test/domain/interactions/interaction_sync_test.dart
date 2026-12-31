import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/domain/interactions/interaction_ledger.dart';
import 'package:miuchio/domain/interactions/interaction_reader.dart';
import 'package:miuchio/domain/interactions/interaction_trouble.dart';
import 'package:miuchio/e2ee/authority_records.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '_harness.dart';

void main() {
  setUpAll(prepare);

  late World w;
  setUp(() async => w = await World.open());
  tearDown(() => w.dispose());

  test(
      'the first sync is silent, later arrivals are news, both survive a '
      'restart', () async {
    final p = photo(1, by: w.me);
    final old = await w.post(w.ann, p, text: 'from before');
    w.server.pageSize = 1;
    final heart = await w.post(w.ann, p);
    expect(await w.sync.catchUp(album), isTrue);
    expect((await w.ledger()).entries.keys, {old, heart});
    expect((await w.ledger()).owed, isEmpty);

    final fresh = await w.post(w.ann, p, text: 'new');
    await w.remove(old);
    await w.sync.catchUp(album);

    await w.close();
    await w.restart();
    final back = await w.ledger();
    expect([for (final e in back.on(p.uploadId!)) e.id], [heart, fresh]);
    expect(back.owed, {fresh});
    expect(back.cursor, w.server.generation);
    final opened = await w.reader
        .open(back, back.on(p.uploadId!), InteractionTarget.of(p)!);
    expect(opened.bodies[fresh]!.text, 'new');
    expect(opened.bodies[heart]!.kind, InteractionKind.heart);
  });

  test('a cursor older than the server remembers starts a silent snapshot',
      () async {
    final p = photo(1, by: w.me);
    final kept = await w.post(w.ann, p);
    final lost = await w.post(w.ann, p, text: 'gone while away');
    await w.sync.catchUp(album);
    final seen = (await w.ledger()).entries[kept]!.seenAt;

    w.now = start.add(const Duration(days: 60));
    await w.remove(lost);
    await w.post(w.ann, p, text: 'also while away');
    w.server
      ..gone.clear()
      ..floor = w.server.generation;
    await w.sync.catchUp(album);

    final now = await w.ledger();
    expect(now.entries.containsKey(lost), isFalse);
    expect(now.entries, hasLength(2));
    expect(now.owed, isEmpty);
    expect(now.entries[kept]!.seenAt, seen);
    expect(w.server.snapshots, 2);
  });

  test('nothing of an album is stored once it was forgotten', () async {
    await w.post(w.ann, photo(1, by: w.me), text: 'hi');
    final reached = Completer<void>();
    final gate = Completer<void>();
    w.server.onPage = () {
      if (!reached.isCompleted) reached.complete();
      return gate.future;
    };
    final pass = w.sync.catchUp(album);
    await reached.future;
    await w.sync.forget(album);
    await w.store.forgetAlbum(album);
    w.scope = null;
    gate.complete();
    await pass;
    expect(await w.store.holdsAlbum(album), isFalse);
  });

  test('says why something is not shown, and never shows it elsewhere',
      () async {
    final p = photo(1, by: w.me);
    final fine = await w.post(w.ann, p, text: 'hi');
    final stranger = await Person.make(3);
    final unknown = await w.post(stranger, p, text: 'who');
    await w.keys.install(InteractionTarget.of(p)!.albumId, 4, bytes(0xB0));
    final early = await w.post(w.ann, p, text: 'next key', epoch: 4);
    await w.sync.catchUp(album);
    await w.keys.deleteAlbumMKs(InteractionTarget.of(p)!.albumId);
    await w.keys.install(InteractionTarget.of(p)!.albumId, 0, bytes(0xA0));

    final ledger = await w.ledger();
    final here = await w.reader
        .open(ledger, ledger.on(p.uploadId!), InteractionTarget.of(p)!);
    expect(here.bodies.keys, [fine]);
    expect(here.unopened,
        {unknown: Unopened.unverified, early: Unopened.missingKey});

    w.reader.clear();
    final replaced = InteractionTarget.named(
        albumId: album,
        mediaId: p.id,
        uploadId: p.uploadId!,
        blobSha256: bytes(0x77),
        thumbSha256: null)!;
    final there =
        await w.reader.open(ledger, [ledger.entries[fine]!], replaced);
    expect(there.bodies, isEmpty);
    expect(there.unopened, {fine: Unopened.damaged});

    w.known[stranger.token] = stranger;
    await w.sync.recheck(album);
    expect((await w.ledger()).notes, isEmpty);
  });

  test('only a request that never arrived is offline, and success clears it',
      () async {
    await w.post(w.ann, photo(1, by: w.me));
    for (final (error, trouble) in [
      (http.ClientException('gone'), SyncTrouble.offline),
      (refusal('E_INTERNAL', 500), SyncTrouble.server),
      (StateError('bug'), SyncTrouble.local),
    ]) {
      w.server.onPage = () async => throw error;
      expect(await w.sync.catchUp(album), isFalse);
      expect(w.sync.troubleWith(album), trouble);
    }
    w.server.onPage = null;
    w.sync.retryTroubled();
    await until(() async => w.sync.troubleWith(album) == null);
    expect(w.sync.isCurrent(album), isTrue);
  });

  test('a listing older than a live hint does not make old state current',
      () async {
    final p = photo(1, by: w.me);
    await w.post(w.ann, p);
    await w.sync.catchUp(album);
    final before = w.server.generation;
    await w.post(w.ann, p);
    w.server.onPage = () async => throw http.ClientException('gone');
    w.sync.hint(album, w.server.generation);
    await w.sync.checkAll({album: before});
    expect(w.sync.isCurrent(album), isFalse);
  });

  test('a rebuild keeps what is new since the last sync as news', () async {
    final p = photo(1, by: w.me);
    await w.post(w.ann, p);
    await w.sync.catchUp(album);
    final fresh = await w.post(w.ann, p, text: 'new');
    expect(await w.sync.rebuild(album), isTrue);
    expect((await w.ledger()).owed, {fresh});
  });

  test('a removal stays owed to Activity until it was swept', () async {
    final id = await w.post(w.ann, photo(1, by: w.me));
    await w.sync.catchUp(album);
    await w.sync.swept(await w.ledger());
    await w.remove(id);
    w.sync.onOwed = (_) async => throw StateError('disk full');
    await w.sync.checkAll({album: w.server.generation});
    await w.close();
    await w.restart();
    expect((await w.ledger()).sweep, isTrue);

    final asked = <InteractionLedger>[];
    w.sync.onOwed = (l) async {
      asked.add(l);
      await w.sync.swept(l);
    };
    await w.sync.checkAll({album: w.server.generation});
    await w.sync.checkAll({album: w.server.generation});
    expect(asked, hasLength(1));
  });

  test('settling Activity during a pass loses neither change', () async {
    final p = photo(1, by: w.me);
    await w.sync.catchUp(album);
    final first = await w.post(w.ann, p);
    await w.sync.catchUp(album);
    final second = await w.post(w.ann, p);
    final pass = w.sync.catchUp(album);
    await w.sync.settle(w.scope!, {first});
    await pass;
    await w.close();
    await w.restart();
    final now = await w.ledger();
    expect(now.entries.keys, {first, second});
    expect(now.owed, {second});
  });

  test('an unreadable record keeps the album partial until it is gone',
      () async {
    final p = photo(1, by: w.me);
    await w.post(w.ann, p);
    w.server.unread = ['x'];
    await w.sync.catchUp(album);
    w.server.unread = [];
    await w.post(w.ann, p);
    await w.sync.catchUp(album);
    expect((await w.ledger()).partial, isTrue);
    w.server.gone['x'] = ++w.server.generation;
    await w.sync.catchUp(album);
    expect((await w.ledger()).partial, isFalse);
  });

  test('one malformed note or record does not cost the page', () {
    final page = InteractionPage.fromJson(album, {
      'floor': 0,
      'through': 3,
      'changes': [
        {'interaction_id': 'odd', 'seq': 3},
      ],
      'notes': [
        {'member_token': 7},
      ],
    });
    expect(page.unread, ['odd']);
    expect(page.notes, isEmpty);
  });

  SignedNote note(Person by, int key) => SignedNote(
      MemberNote(
        albumId: uuidToBytes(album)!,
        memberToken: base64.decode(by.token),
        generation: 1,
        ikPub: bytes(key),
        lkPub: bytes(key),
        issuerTerm: 0,
      ),
      bytes(0));

  test('a note that arrives later is asked for and verifies the author',
      () async {
    final bob = await Person.make(5);
    await w.post(bob, photo(1, by: w.me), text: 'hi');
    w.resolve = (token, notes) => notes.isEmpty ? null : bob.keys.publicKey;
    await w.sync.catchUp(album);
    expect((await w.ledger()).signers, isEmpty);

    // Within ten minutes of asking it is not asked again
    await w.sync.recheck(album);
    w.server.notes = [note(bob, 5)];
    await w.sync.recheck(album);
    expect((await w.ledger()).signers, isEmpty);
    w.now = w.now.add(const Duration(minutes: 11));
    await w.sync.recheck(album);
    expect((await w.ledger()).signers.keys, ['${bob.token}:1']);
  });

  test('a verified author is held back once the evidence disagrees', () async {
    final p = photo(1, by: w.me);
    final target = InteractionTarget.of(p)!;
    final id = await w.post(w.ann, p, text: 'hi');
    await w.sync.catchUp(album);
    var ledger = await w.ledger();
    expect((await w.reader.open(ledger, ledger.on(p.uploadId!), target)).bodies,
        hasLength(1));

    w.disowned.add(w.ann.token);
    expect(
        (await w.reader.open(ledger, ledger.on(p.uploadId!), target)).unopened,
        {id: Unopened.unverified},
        reason: 'what was opened before is not shown either');
    w.disowned.clear();

    // A second key vouched for the same stay, and then for as long as it lasts
    w.server.notes = [note(w.ann, 2)];
    for (final key in [bytes(7), w.ann.keys.publicKey]) {
      w.resolve = (_, __) => key;
      await w.post(w.ann, p);
      await w.sync.catchUp(album);
      ledger = await w.ledger();
      final now = await w.reader.open(ledger, ledger.on(p.uploadId!), target);
      expect(now.bodies, isEmpty);
      expect(now.unopened.values.toSet(), {Unopened.unverified});
    }
  });

  test('what is opened while the app leaves is not kept', () async {
    final p = photo(1, by: w.me);
    final id = await w.post(w.ann, p, text: 'hi');
    await w.sync.catchUp(album);
    final ledger = await w.ledger();
    final target = InteractionTarget.of(p)!;
    final reading = w.reader.open(ledger, ledger.on(p.uploadId!), target);
    w.reader.clear();
    await reading;
    // Only the memory of it could still open it now
    await w.keys.deleteAlbumMKs(target.albumId);
    expect(
        (await w.reader.open(ledger, ledger.on(p.uploadId!), target)).unopened,
        {id: Unopened.missingKey});
  });

  test('a payload that is not here can be opened later', () async {
    final p = photo(1, by: w.me);
    final id = await w.post(w.ann, p, text: 'hi');
    await w.sync.catchUp(album);
    final ledger = await w.ledger();
    final db = await openDatabase('${w.dir.path}/interactions.db',
        singleInstance: false);
    await db.delete('payloads');
    await db.close();
    final opened = await w.reader
        .open(ledger, ledger.on(p.uploadId!), InteractionTarget.of(p)!);
    expect(opened.unopened, {id: Unopened.failed});
  });

  test('two albums may use the same id, also after an upgrade', () async {
    await w.close();
    final path = '${w.dir.path}/interactions.db';
    await deleteDatabase(path);
    final v1 = await openDatabase(path, version: 1, onCreate: (db, _) async {
      await db.execute('CREATE TABLE payloads (id TEXT PRIMARY KEY, '
          'album TEXT NOT NULL, payload BLOB NOT NULL)');
      await db.execute('CREATE INDEX idx_payloads_album ON payloads(album)');
      await db.execute('CREATE TABLE pages (album TEXT NOT NULL, '
          'page INTEGER NOT NULL, sealed BLOB NOT NULL, '
          'PRIMARY KEY (album, page))');
      await db.execute('CREATE TABLE states (album TEXT PRIMARY KEY, '
          'sealed BLOB NOT NULL)');
      await db.execute('CREATE TABLE pending (id TEXT PRIMARY KEY, '
          'album TEXT NOT NULL, sealed BLOB NOT NULL)');
    });
    await v1.close();
    await w.restart();

    const other = 'a1b2c3d4-0000-4000-8000-000000000002';
    Future<void> put(String albumId, int byte, {bool drop = false}) =>
        w.store.commit(
          InteractionLedger(
              scope: InteractionScope(
                  account: 'me', albumId: albumId, membership: 1, self: 's'),
              cursor: 1),
          dirty: {},
          replace: false,
          payloads: {if (!drop) 'same': bytes(byte)},
          deleted: {if (drop) 'same'},
        );
    await put(album, 1);
    await put(other, 2);
    expect(await w.store.payloads(album, ['same']), {'same': bytes(1)});
    await put(other, 2, drop: true);
    expect(await w.store.payloads(album, ['same']), {'same': bytes(1)});
    expect(await w.store.payloads(other, ['same']), isEmpty);
  });

  test('the file on disk names no album, author or photo', () async {
    final p = photo(1, by: w.me);
    await w.post(w.ann, p, text: 'secret words');
    await w.sync.catchUp(album);
    await w.close();
    final raw = String.fromCharCodes(
        File('${w.dir.path}/interactions.db').readAsBytesSync());
    for (final s in [album, w.ann.token, p.id, p.uploadId!, 'secret words']) {
      expect(raw.contains(s), isFalse, reason: s);
    }
    await w.restart();
  });
}
