import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/interaction_api.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/domain/interactions/interaction_ledger.dart';
import 'package:miuchio/domain/interactions/interaction_reader.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/interaction_sync.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/authority_records.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../_sodium_setup.dart';
import '../../secure_store/mock_secure_key_store.dart';

const String album = 'a1b2c3d4-0000-4000-8000-000000000001';
final DateTime start = DateTime.utc(2026, 12, 29, 12);

Uint8List bytes(int b) => Uint8List(32)..fillRange(0, 32, b);

ApiError refusal(String code, [int status = 409]) =>
    ApiError(code: code, message: '', httpStatus: status);

// Stored by the server, and then the answer is lost
class LostAnswer implements Exception {
  const LostAnswer();
}

class Person {
  final Ed25519KeyPair keys;
  final String token;
  int generation = 1;
  Person(this.keys, this.token);

  static Future<Person> make(int b) async =>
      Person(await Sign.fromSeed(bytes(b)), base64.encode(bytes(b)));
}

MediaRecord photo(int n, {required Person by}) => MediaRecord(
      id: 'b0000000-0000-4000-8000-00000000000$n',
      albumId: album,
      uploaderToken: by.token,
      wrapNonce: Uint8List(12),
      wrapTagCT: Uint8List(48),
      epochTag: 0,
      blobSize: 1,
      blobSha256: bytes(0x40 + n),
      mediaType: 'photo',
      mimeType: null,
      createdAt: start,
      uploadId: 'c0000000-0000-4000-8000-00000000000$n',
    );

class FakeServer implements InteractionApi {
  int generation = 0;
  int floor = 0;
  int pageSize = 100;
  int snapshots = 0;
  final Map<String, RemoteInteraction> live = {};
  final Map<String, int> gone = {};
  final List<Map<String, dynamic>> requests = [];
  final List<Object> answers = [];
  Future<void> Function()? onPage;
  // Runs after a creation or removal is stored and before its answer
  Future<void> Function()? onStored;
  Future<void> Function()? onDelete;
  // Sent beside every page, as the server does for the authors on it
  List<SignedNote> notes = [];
  List<String> unread = [];

  @override
  Future<InteractionPage> page(String albumId,
      {int? cursor, int? through, int? after}) async {
    if (cursor == null && after == null) snapshots++;
    if (cursor != null && cursor < floor) throw refusal('E_CURSOR_STALE');
    await onPage?.call();
    final from = after ?? cursor ?? 0;
    final changes = [
      for (final r in live.values) (seq: r.seq, item: r, id: r.id),
      if (cursor != null)
        for (final g in gone.entries) (seq: g.value, item: null, id: g.key),
    ]..sort((a, b) => a.seq.compareTo(b.seq));
    final rest = [
      for (final c in changes)
        if (c.seq > from && c.seq <= (through ?? generation)) c,
    ];
    final now = rest.take(pageSize).toList();
    return InteractionPage(
      floor: floor,
      through: through ?? generation,
      next: rest.length > now.length ? now.last.seq : null,
      live: [
        for (final c in now)
          if (c.item != null) c.item!,
      ],
      deleted: [
        for (final c in now)
          if (c.item == null) c.id,
      ],
      notes: notes,
      unread: unread,
    );
  }

  @override
  Future<int> create(String albumId, Map<String, dynamic> request) async {
    requests.add(request);
    final answer = answers.isEmpty ? null : answers.removeAt(0);
    if (answer != null && answer is! LostAnswer) throw answer;
    final id = request['interaction_id'] as String;
    if (gone.containsKey(id)) throw refusal('E_INTERACTION_DELETED');
    final held = live[id] ??= RemoteInteraction(
      seq: ++generation,
      id: id,
      epoch: request['epoch'] as int,
      author: _caller,
      generation: request['generation'] as int,
      mediaId: request['media_id'] as String,
      uploadId: request['upload_id'] as String,
      payload: base64.decode(request['payload'] as String),
    );
    await onStored?.call();
    if (answer != null) throw answer;
    return held.seq;
  }

  late String _caller;

  @override
  Future<void> delete(String albumId, String id,
      {required int generation, int? adminTerm}) async {
    await onDelete?.call();
    if (live.remove(id) != null) gone[id] = ++this.generation;
  }

  @override
  Future<void> removeByAuthor(String albumId, String id,
      {required int generation, required int adminTerm}) async {
    final author = live[id]!.author;
    for (final r in live.values.where((r) => r.author == author).toList()) {
      await delete(albumId, r.id, generation: generation);
    }
  }
}

Future<void> prepare() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await ensureSodium();
}

// One phone in one album, against a server that only knows sealed items
class World {
  final Directory dir;
  final AlbumKeyStore keys;
  final Person me;
  final Person ann;
  final server = FakeServer();
  DateTime now = start;
  InteractionScope? scope;
  // Whose signing keys this phone can verify
  final Map<String, Person> known = {};
  // Members whose verified key this phone no longer agrees with
  final Set<String> disowned = {};
  // Decides instead of known when set
  Uint8List? Function(String token, List<SignedNote> notes)? resolve;
  late InteractionStore store;
  late InteractionSync sync;
  late InteractionReader reader;
  late InteractionSender sender;
  Future<void> Function() refreshKeys = () async {};

  World._(this.dir, this.keys, this.me, this.ann);

  static Future<World> open() async {
    final secure = MockSecureKeyStore();
    await secure.initialize();
    final keys = AlbumKeyStore(secure);
    await keys.initialize();
    await keys.install(uuidToBytes(album)!, 0, bytes(0xA0));
    final w = World._(await Directory.systemTemp.createTemp('interactions'),
        keys, await Person.make(1), await Person.make(2));
    w.known.addAll({w.me.token: w.me, w.ann.token: w.ann});
    w.scope = InteractionScope(
        account: 'me', albumId: album, membership: 1, self: w.me.token);
    w.server._caller = w.me.token;
    await w.restart();
    return w;
  }

  // The app starting again over the same files
  Future<void> restart() async {
    store = await InteractionStore.open(cacheRootKey: bytes(9), dir: dir);
    reader = InteractionReader(store, keys,
        admits: (_, token, __) async =>
            !disowned.contains(base64.encode(token)));
    sync = InteractionSync(
      api: server,
      store: store,
      scopeOf: (_) => scope,
      resolveSigner: (_, token, __, notes) async => resolve == null
          ? known[base64.encode(token)]?.keys.publicKey
          : resolve!(base64.encode(token), notes),
      now: () => now,
    );
    sender = InteractionSender(
      api: server,
      store: store,
      sync: sync,
      keys: keys,
      sign: (m) => Sign.sign(me.keys, m),
      scopeOf: (_) => scope,
      refreshKeys: (_) => refreshKeys(),
      ownerTerm: (_, {refresh = false}) async => 0,
      ownHearts: reader.ownHearts,
      now: () => now,
      backoff: const [Duration(milliseconds: 5)],
      keyWait: const Duration(milliseconds: 50),
    );
  }

  Future<void> close() async {
    await sender.stop();
    await sync.stop();
    await store.close();
  }

  Future<void> dispose() async {
    await close();
    await dir.delete(recursive: true);
  }

  // Someone writes from their own phone
  Future<String> post(Person by, MediaRecord on,
      {String? text, int epoch = 0, DateTime? at}) async {
    final id = const Uuid().v4();
    final target = InteractionTarget.of(on)!;
    final sentAt = InteractionBody.minuteOf(at ?? now);
    final payload = await keys.useMk(
        target.albumId,
        epoch,
        (mk) async => InteractionCodec.seal(
              key: await InteractionCodec.deriveKey(mk, target.albumId, epoch),
              context: InteractionContext(
                target: target,
                interactionId: uuidToBytes(id)!,
                epoch: epoch,
                author: base64.decode(by.token),
                generation: by.generation,
              ),
              body: text == null
                  ? InteractionBody.heart(sentAt: sentAt)
                  : InteractionBody.comment(text, sentAt: sentAt),
              sign: (m) => Sign.sign(by.keys, m),
            ));
    server.live[id] = RemoteInteraction(
      seq: ++server.generation,
      id: id,
      epoch: epoch,
      author: by.token,
      generation: by.generation,
      mediaId: on.id,
      uploadId: on.uploadId!,
      payload: payload,
    );
    return id;
  }

  Future<void> remove(String id) => server.delete(album, id, generation: 1);

  Future<InteractionLedger> ledger() async => (await sync.ledger(album))!;
}

// Until something the sender or sync does in the background shows up
Future<void> until(Future<bool> Function() done) async {
  final give = DateTime.now().add(const Duration(seconds: 5));
  while (!await done()) {
    if (DateTime.now().isAfter(give)) throw StateError('never happened');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
