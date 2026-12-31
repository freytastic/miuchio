import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:test/test.dart';

import '../_sodium_setup.dart';

const String _katFile = '../test_vectors/interaction_kat.json';

Uint8List _hex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16),
    ]);

String _toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  setUpAll(ensureSodium);

  final kat = jsonDecode(File(_katFile).readAsStringSync()) as Map;
  final ikPub = _hex(kat['ik_pub'] as String);
  final album = uuidToBytes(kat['album_id'] as String)!;

  MediaRecord record({String? thumb, String? upload, Uint8List? blob}) =>
      MediaRecord(
        id: kat['media_id'] as String,
        albumId: kat['album_id'] as String,
        uploaderToken: '',
        wrapNonce: Uint8List(12),
        wrapTagCT: Uint8List(48),
        epochTag: 0,
        blobSize: 1,
        blobSha256: blob ?? _hex(kat['blob_sha256'] as String),
        mediaType: 'photo',
        mimeType: null,
        createdAt: DateTime.utc(2026),
        thumbWrapNonce: thumb == null ? null : Uint8List(12),
        thumbWrapTagCT: thumb == null ? null : Uint8List(48),
        thumbSize: thumb == null ? null : 1,
        thumbSha256: thumb == null ? null : _hex(thumb),
        uploadId: upload ?? kat['upload_id'] as String,
      );

  InteractionContext contextOf(Map tv, {int? epoch, int? generation}) =>
      InteractionContext(
        target:
            InteractionTarget.of(record(thumb: tv['thumb_sha256'] as String?))!,
        interactionId: uuidToBytes(tv['interaction_id'] as String)!,
        epoch: epoch ?? tv['epoch'] as int,
        author: _hex(kat['author'] as String),
        generation: generation ?? tv['generation'] as int,
      );

  for (final tv in (kat['valid'] as List).cast<Map>()) {
    test(tv['name'], () async {
      final context = contextOf(tv);
      final body = tv['kind'] == 'heart'
          ? InteractionBody.heart(sentAt: tv['sent_at'] as int)
          : InteractionBody.comment(tv['text'] as String,
              sentAt: tv['sent_at'] as int);
      final key = await InteractionCodec.deriveKey(
          _hex(tv['mk'] as String), album, tv['epoch'] as int);
      final pair = await Sign.fromSeed(_hex(kat['ik_seed'] as String));

      expect(_toHex(context.encode()), tv['context']);
      expect(_toHex(key), tv['key']);
      expect(_toHex(body.encode()), tv['body']);

      Uint8List? signature;
      final sealed = await InteractionCodec.seal(
        key: key,
        context: context,
        body: body,
        sign: (m) async => signature = await Sign.sign(pair, m),
      );
      expect(_toHex(signature!), tv['signature']);
      expect(sealed.length, kInteractionPayloadLen);

      for (final payload in [_hex(tv['payload'] as String), sealed]) {
        final opened = await InteractionCodec.open(
            key: key, context: context, payload: payload, authorIk: ikPub);
        expect(opened.kind, body.kind);
        expect(opened.text, tv['text']);
        expect(opened.sentAt, tv['sent_at']);
      }
    });
  }

  for (final tv in (kat['rejected'] as List).cast<Map>()) {
    test('refuses ${tv['name']}', () async {
      final at = kat['rejected_context'] as Map;
      await expectLater(
        InteractionCodec.open(
          key: await InteractionCodec.deriveKey(
              _hex(at['mk'] as String), album, at['epoch'] as int),
          context: contextOf(at),
          payload: _hex(tv['payload'] as String),
          authorIk: ikPub,
        ),
        throwsA(isA<InteractionDamaged>()),
      );
    });
  }

  test('a payload opens only under the exact context it was made for',
      () async {
    final tv = (kat['valid'] as List).cast<Map>()[1];
    final key = await InteractionCodec.deriveKey(
        _hex(tv['mk'] as String), album, tv['epoch'] as int);
    final payload = _hex(tv['payload'] as String);
    final good = contextOf(tv);
    InteractionContext on(MediaRecord r) => InteractionContext(
          target: InteractionTarget.of(r)!,
          interactionId: good.interactionId,
          epoch: good.epoch,
          author: good.author,
          generation: good.generation,
        );
    final thumb = tv['thumb_sha256'] as String;
    for (final wrong in [
      contextOf(tv, generation: 9),
      contextOf(tv, epoch: 4),
      on(record()),
      on(record(thumb: 'ff' * 32)),
      on(record(thumb: thumb, blob: Uint8List(32)..[0] = 9)),
      on(record(thumb: thumb, upload: '66666666-7777-4888-9999-aaaaaaaaaaab')),
    ]) {
      await expectLater(
        InteractionCodec.open(
            key: key, context: wrong, payload: payload, authorIk: ikPub),
        throwsA(isA<InteractionDamaged>()),
      );
    }
  });

  test('a target needs one complete upload', () {
    final thumb = 'aa' * 32;
    expect(InteractionTarget.of(record(thumb: thumb)), isNotNull);
    expect(InteractionTarget.of(record(thumb: '00' * 32)), isNull);
    expect(InteractionTarget.of(record(blob: Uint8List(32))), isNull);
    final json = record().toJson()..remove('upload_id');
    expect(InteractionTarget.of(MediaRecord.fromJson(json)), isNull);
  });
}
