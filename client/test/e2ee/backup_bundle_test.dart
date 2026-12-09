import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/storage/identity_pin_store.dart';
import 'package:miuchio/e2ee/album_authority.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/backup_bundle.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/backup_snapshot.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_label_map.dart';

import '../secure_store/mock_secure_key_store.dart';
import 'identity_label_map_test_helpers.dart';

const _userId = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0';
const _album = '000102030405060708090a0b0c0d0e0f';
const _creating = '8f1e2d3c-4b5a-4978-8796-a5b4c3d2e1f0';
const _member = '$_album:dG9rZW4=';

Uint8List _k(int b) => Uint8List.fromList(List<int>.filled(32, b));

final _chain = AdminChain(anchorTerm: 0, admins: {
  0: AdminKey(token: _k(12), ikPub: _k(10), lkPub: _k(13), generation: 0),
}).encode();

Uint8List _hex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16),
    ]);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('backup'));
  tearDown(() => dir.deleteSync(recursive: true));

  // A phone with every kind of state the bundle carries
  Future<BackupBundle> snapshotOfPopulatedPhone() async {
    final store = MockSecureKeyStore();
    await store.initialize();
    final labels = makeInMemoryLabelMap();
    await labels.load();
    Future<void> put(String label, int b) async =>
        labels.set(label, (await store.put(label, _k(b))).id);
    await put(kLabelIK, 1);
    await put(kLabelLK, 2);
    await put(kLabelSpkCurrent, 3);
    await put(kLabelSpkPrevious, 4);
    await put(kLabelSpkArchived, 5);
    await put('${kLabelOpkPrefix}0', 6);
    await put('${kLabelOpkPrefix}41', 7);
    await labels.setSpkTs(1765238400);
    await labels.setSpkConflictTs(1765238500);
    await labels.markIdentityPublished();
    await labels.markInitialOpksPublished();

    final albums = AlbumKeyStore(store);
    final albumId = Uint8List.fromList(List.generate(16, (i) => i));
    await albums.install(albumId, 0, _k(8));
    await albums.install(albumId, 3, _k(9));

    final pins = await IdentityPinStore.open(
        file: File('${dir.path}/pins.kec'), cacheRootKey: _k(0x55));
    pins.pin(_album, 'dG9rZW4=', _k(10));
    pins.pinSigner(_album, 'dG9rZW4=', _k(10));
    pins.markVerified(myIkPub: _k(11), peerIkPub: _k(10));
    await pins.markCreating(_creating);
    await pins.saveAuthority(_album, _chain);

    return readBackupBundle(
        userId: _userId,
        store: store,
        labels: labels,
        albumKeys: albums,
        pins: pins);
  }

  test('a snapshot survives sealing and strict reading byte for byte',
      () async {
    final original = await snapshotOfPopulatedPhone();
    final code = RecoveryCode.generate();
    final key = await code.backupKey();
    final userBytes = uuidToBytes(_userId)!;

    final sealed = await sealBackup(
        key: key, userId: userBytes, plaintext: original.encode());
    final back = BackupBundle.decode(
        await openBackup(key: key, userId: userBytes, wire: sealed),
        userId: _userId);

    expect(back.encode(), original.encode());
    expect(back.ik, _k(1));
    expect(back.lk, _k(2));
    expect(back.spks.keys,
        unorderedEquals([SpkSlot.current, SpkSlot.previous, SpkSlot.archived]));
    expect(back.spks[SpkSlot.archived], _k(5));
    expect(back.spkTs, 1765238400);
    expect(back.spkConflictTs, 1765238500);
    expect(back.opks.keys, unorderedEquals([0, 41]));
    expect(back.opks[41], _k(7));
    expect(back.identityPublished && back.initialOpksPublished, isTrue);
    expect(
        {for (final a in back.albumKeys) a.epoch: a.mk}, {0: _k(8), 3: _k(9)});
    expect(back.trust.pins.values.single, base64Encode(_k(10)));
    expect(back.trust.signers.values.single, base64Encode(_k(10)));
    expect(back.trust.verified, hasLength(1));
    expect(back.trust.creating, [_creating]);
    expect(back.trust.authority, {_album: _chain});
  });

  test('a missing timestamp stays missing', () async {
    final b = await snapshotOfPopulatedPhone();
    final without = BackupBundle(
      userId: b.userId,
      ik: b.ik,
      lk: b.lk,
      spks: b.spks,
      spkTs: b.spkTs,
      spkConflictTs: null,
      opks: b.opks,
      identityPublished: b.identityPublished,
      initialOpksPublished: b.initialOpksPublished,
      albumKeys: b.albumKeys,
      trust: b.trust,
    );
    final back = BackupBundle.decode(without.encode(), userId: _userId);
    expect(back.spkConflictTs, isNull);
    expect(utf8.decode(without.encode()), isNot(contains('spk_conflict_ts')));
  });

  test('the frozen sample bundle opens and reads back exactly', () async {
    final kat =
        jsonDecode(File('../test_vectors/backup_kat.json').readAsStringSync())
            as Map;
    final tv = (kat['sealed_bundle'] as List).cast<Map>().single;
    final code = RecoveryCode.fromBytes(_hex(tv['code_bytes_hex'] as String));
    final userId = tv['user_id'] as String;

    final plain = await openBackup(
        key: await code.backupKey(),
        userId: uuidToBytes(userId)!,
        wire: _hex(tv['file_hex'] as String));
    expect(utf8.decode(plain), tv['bundle_json']);
    final b = BackupBundle.decode(plain, userId: userId);
    expect(b.spks.keys, unorderedEquals([SpkSlot.current, SpkSlot.previous]));
    expect(b.spkConflictTs, isNull);
    expect(b.opks.keys, unorderedEquals([0, 7]));
    expect(b.albumKeys.map((a) => a.epoch), [0, 2]);
  });

  group('strict reading refuses', () {
    late Map<String, dynamic> valid;
    setUp(() async => valid =
        jsonDecode(utf8.decode((await snapshotOfPopulatedPhone()).encode()))
            as Map<String, dynamic>);

    void refuses(String name, void Function(Map<String, dynamic> m) edit,
        {String userId = _userId}) {
      test(name, () {
        final m = jsonDecode(jsonEncode(valid)) as Map<String, dynamic>;
        edit(m);
        final bytes = Uint8List.fromList(utf8.encode(jsonEncode(m)));
        expect(() => BackupBundle.decode(bytes, userId: userId),
            throwsA(isA<BackupBundleInvalid>()));
      });
    }

    test('nothing in the valid bundle', () {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(valid)));
      expect(BackupBundle.decode(bytes, userId: _userId).opks, hasLength(2));
    });
    refuses('another account', (_) {},
        userId: '11111111-2222-4333-8444-555555555555');
    refuses('an unknown version', (m) => m['v'] = 2);
    refuses('an unexpected field', (m) => m['extra'] = 1);
    refuses('a missing field', (m) => m.remove('lk'));
    refuses(
        'a missing current prekey', (m) => (m['spk'] as Map).remove('current'));
    refuses(
        'an unknown prekey slot', (m) => (m['spk'] as Map)['old'] = m['ik']);
    refuses('a key of the wrong length',
        (m) => m['ik'] = base64Encode(Uint8List(31)));
    refuses('one time prekey index twice',
        (m) => (m['opks'] as List).add((m['opks'] as List).first));
    refuses('an album epoch twice',
        (m) => (m['albums'] as List).add((m['albums'] as List).first));
    refuses('a negative timestamp', (m) => m['spk_ts'] = -1);
    refuses('a flag that is not a boolean',
        (m) => (m['flags'] as Map)['identity_published'] = 'true');
    Map trust(Map<String, dynamic> m, String field) =>
        (m['trust'] as Map)[field] as Map;
    refuses('a pin of the wrong length',
        (m) => trust(m, 'p')[_member] = base64Encode(Uint8List(8)));
    refuses('a pin not keyed by album and member',
        (m) => trust(m, 'p')['album:dG9rZW4='] = base64Encode(_k(1)));
    refuses('a verification not keyed by two identity keys',
        (m) => trust(m, 'v')[base64Encode(_k(1))] = 1);
    refuses('a creating marker that is not an album id',
        (m) => (m['trust'] as Map)['c'] = ['album-2']);
    refuses('an authority record that is not a chain',
        (m) => trust(m, 'a')[_album] = 'not-json');
    refuses(
        'an authority chain with a short head hash',
        (m) => trust(m, 'a')[_album] = AdminChain(
                anchorTerm: 0,
                admins: AdminChain.decode(_chain).admins,
                headHash: Uint8List(1))
            .encode());
    refuses(
        'an authority chain with a short identity key',
        (m) => trust(m, 'a')[_album] = AdminChain(anchorTerm: 0, admins: {
              0: AdminKey(
                  token: _k(1),
                  ikPub: Uint8List(31),
                  lkPub: _k(2),
                  generation: 0),
            }).encode());
    refuses('reordered entries',
        (m) => m['opks'] = (m['opks'] as List).reversed.toList());

    test('a duplicated JSON key', () {
      final dup = jsonEncode(valid).replaceFirst('{', '{"v":1,');
      expect(
          () => BackupBundle.decode(Uint8List.fromList(utf8.encode(dup)),
              userId: _userId),
          throwsA(isA<BackupBundleInvalid>()));
    });

    test('whitespace', () {
      final spaced = const JsonEncoder.withIndent(' ').convert(valid);
      expect(
          () => BackupBundle.decode(Uint8List.fromList(utf8.encode(spaced)),
              userId: _userId),
          throwsA(isA<BackupBundleInvalid>()));
    });
  });
}
