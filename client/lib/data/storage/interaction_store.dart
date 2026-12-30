import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cg;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/crypto/wire_format.dart';
import 'package:miuchio/domain/interactions/interaction_ledger.dart';
import 'package:miuchio/domain/interactions/pending_interaction.dart';
import 'package:miuchio/e2ee/authority_records.dart';

// Hearts and comments stay under their own encryption, keyed by opaque id. Who
// wrote what on which photo is sealed under the device key, and albums appear
// only as a hash

const String _stateLabel = 'miuchio.interaction-state-v1';
const String _pageLabel = 'miuchio.interaction-index-v1';
const String _pendingLabel = 'miuchio.interaction-pending-v1';

// An id is only unique inside its album
const String _payloads = 'CREATE TABLE payloads (album TEXT NOT NULL, '
    'id TEXT NOT NULL, payload BLOB NOT NULL, PRIMARY KEY (album, id))';

const List<String> _tables = ['payloads', 'pages', 'states', 'pending'];

class InteractionStore {
  final Database _db;
  final Uint8List _key;

  InteractionStore._(this._db, this._key);

  static Future<InteractionStore> open({
    required Uint8List cacheRootKey,
    Directory? dir,
  }) async {
    final root = dir ??
        Directory(p.join(
            (await getApplicationSupportDirectory()).path, 'miuchio_vault'));
    if (!root.existsSync()) root.createSync(recursive: true);
    final db = await openDatabase(
      p.join(root.path, 'interactions.db'),
      version: 2,
      onUpgrade: (db, _, __) async {
        await db.execute('ALTER TABLE payloads RENAME TO payloads_v1');
        await db.execute(_payloads);
        await db.execute('INSERT INTO payloads (album, id, payload) '
            'SELECT album, id, payload FROM payloads_v1');
        await db.execute('DROP TABLE payloads_v1');
      },
      onCreate: (db, _) async {
        await db.execute(_payloads);
        await db.execute('CREATE TABLE pages (album TEXT NOT NULL, '
            'page INTEGER NOT NULL, sealed BLOB NOT NULL, '
            'PRIMARY KEY (album, page))');
        await db.execute('CREATE TABLE states (album TEXT PRIMARY KEY, '
            'sealed BLOB NOT NULL)');
        await db.execute('CREATE TABLE pending (id TEXT PRIMARY KEY, '
            'album TEXT NOT NULL, sealed BLOB NOT NULL)');
      },
    );
    return InteractionStore._(db, cacheRootKey);
  }

  Future<void> close() => _db.close();

  // Null when nothing usable is held for this membership, a damaged ledger is
  // rebuilt by the next sync
  Future<InteractionLedger?> load(InteractionScope scope) async {
    final album = await _ref(scope.albumId);
    final states =
        await _db.query('states', where: 'album = ?', whereArgs: [album]);
    if (states.isEmpty) return null;
    final rows =
        await _db.query('pages', where: 'album = ?', whereArgs: [album]);
    try {
      final state = await _open(
              states.first['sealed'] as Uint8List, _scoped(_stateLabel, scope))
          as Map<String, dynamic>;
      final entries = <String, InteractionEntry>{};
      final pages = <int, List<String>>{};
      for (final row in rows) {
        final page = row['page'] as int;
        final list = await _open(
                row['sealed'] as Uint8List, _scoped(_pageLabel, scope, page))
            as List;
        final ids = pages[page] = <String>[];
        for (final j in list) {
          final e = InteractionEntry.fromJson(j as List);
          entries[e.id] = e;
          ids.add(e.id);
        }
      }
      if (entries.length != state['count']) return null;
      final id = uuidToBytes(scope.albumId)!;
      final notes = <String, List<SignedNote>>{};
      for (final j in state['notes'] as List) {
        final n = SignedNote.fromJson(id, j as Map<String, dynamic>);
        final stay = InteractionEntry.stayOf(
            base64.encode(n.note.memberToken), n.note.generation);
        (notes[stay] ??= []).add(n);
      }
      return InteractionLedger(
        scope: scope,
        cursor: state['cursor'] as int,
        incomplete: state['incomplete'] == true,
        entries: entries,
        pages: pages,
        owed: {...(state['owed'] as List).cast<String>()},
        sweep: state['sweep'] == true,
        unread: {...(state['unread'] as List? ?? const []).cast<String>()},
        reads: state['reads'] as int? ?? 0,
        signers: (state['signers'] as Map).cast<String, String>(),
        notes: notes,
      );
    } catch (_) {
      return null;
    }
  }

  // Items, index and cursor land together or not at all
  Future<void> commit(
    InteractionLedger ledger, {
    required Set<int> dirty,
    required bool replace,
    Map<String, Uint8List> payloads = const {},
    Set<String> deleted = const {},
  }) async {
    final album = await _ref(ledger.scope.albumId);
    final state = await _sealState(ledger);
    final pages = {
      for (final page in dirty)
        page: ledger.pages[page] == null
            ? null
            : await _seal([
                for (final id in ledger.pages[page]!)
                  ledger.entries[id]!.toJson(),
              ], _scoped(_pageLabel, ledger.scope, page)),
    };
    await _db.transaction((txn) async {
      final batch = txn.batch();
      if (replace) {
        batch.delete('payloads', where: 'album = ?', whereArgs: [album]);
        batch.delete('pages', where: 'album = ?', whereArgs: [album]);
      }
      for (final id in deleted) {
        batch.delete('payloads',
            where: 'album = ? AND id = ?', whereArgs: [album, id]);
      }
      for (final e in payloads.entries) {
        batch.insert(
            'payloads', {'id': e.key, 'album': album, 'payload': e.value},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final e in pages.entries) {
        final sealed = e.value;
        if (sealed == null) {
          batch.delete('pages',
              where: 'album = ? AND page = ?', whereArgs: [album, e.key]);
        } else {
          batch.insert(
              'pages', {'album': album, 'page': e.key, 'sealed': sealed},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      batch.insert('states', {'album': album, 'sealed': state},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await batch.commit(noResult: true);
    });
  }

  Future<void> saveState(InteractionLedger ledger) async {
    final album = await _ref(ledger.scope.albumId);
    await _db.insert(
        'states', {'album': album, 'sealed': await _sealState(ledger)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, Uint8List>> payloads(
      String albumId, List<String> ids) async {
    final album = await _ref(albumId);
    final out = <String, Uint8List>{};
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, math.min(i + 500, ids.length));
      final marks = List.filled(chunk.length, '?').join(', ');
      for (final r in await _db.query('payloads',
          columns: ['id', 'payload'],
          where: 'album = ? AND id IN ($marks)',
          whereArgs: [album, ...chunk])) {
        out[r['id'] as String] = r['payload'] as Uint8List;
      }
    }
    return out;
  }

  Future<List<PendingInteraction>> pending() async {
    final out = <PendingInteraction>[];
    for (final r in await _db.query('pending')) {
      try {
        out.add(PendingInteraction.fromJson(
            await _open(r['sealed'] as Uint8List, '$_pendingLabel|${r['id']}')
                as Map<String, dynamic>));
      } catch (_) {
        await dropPending(r['id'] as String);
      }
    }
    return out;
  }

  Future<void> savePending(PendingInteraction request) async {
    await _db.insert(
        'pending',
        {
          'id': request.id,
          'album': await _ref(request.scope.albumId),
          'sealed':
              await _seal(request.toJson(), '$_pendingLabel|${request.id}'),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> dropPending(String id) =>
      _db.delete('pending', where: 'id = ?', whereArgs: [id]);

  Future<void> forgetAlbum(String albumId) async {
    final album = await _ref(albumId);
    await _db.transaction((txn) async {
      for (final t in _tables) {
        await txn.delete(t, where: 'album = ?', whereArgs: [album]);
      }
    });
  }

  Future<bool> holdsAlbum(String albumId) async {
    final album = await _ref(albumId);
    for (final t in _tables) {
      final rows = await _db.query(t,
          columns: ['album'], where: 'album = ?', whereArgs: [album], limit: 1);
      if (rows.isNotEmpty) return true;
    }
    return false;
  }

  Future<void> clearAll() async {
    for (final t in _tables) {
      await _db.delete(t);
    }
  }

  Future<Uint8List> _sealState(InteractionLedger l) => _seal({
        'cursor': l.cursor,
        'count': l.entries.length,
        'incomplete': l.incomplete,
        'owed': l.owed.toList(),
        'sweep': l.sweep,
        'unread': l.unread.toList(),
        'reads': l.reads,
        'signers': l.signers,
        'notes': [
          for (final list in l.notes.values)
            for (final n in list) n.toJson(),
        ],
      }, _scoped(_stateLabel, l.scope));

  static String _scoped(String label, InteractionScope s, [int? page]) => [
        label,
        s.account,
        s.albumId,
        s.membership,
        if (page != null) page,
      ].join('|');

  static Future<String> _ref(String albumId) async {
    final h = await cg.Sha256().hash(utf8.encode('$_stateLabel:$albumId'));
    return base64Url.encode(h.bytes);
  }

  Future<Uint8List> _seal(Object json, String aad) => Aead.encrypt(
        version: kVerAesGcm,
        key: _key,
        plaintext: Uint8List.fromList(utf8.encode(jsonEncode(json))),
        aad: Uint8List.fromList(utf8.encode(aad)),
      );

  Future<Object?> _open(Uint8List wire, String aad) async =>
      jsonDecode(utf8.decode(await Aead.decrypt(
        wire: wire,
        key: _key,
        aad: Uint8List.fromList(utf8.encode(aad)),
      )));
}
