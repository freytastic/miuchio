import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/primitives.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/crypto/wire_format.dart';
import 'package:miuchio/e2ee/media_record.dart';

// Heart and comment format v1, frozen and pinned by
// test_vectors/interaction_kat.json

const int kInteractionFormat = 0x01;
const int kInteractionPayloadLen = 1053;
const int kCommentMaxBytes = 900;

const int _bodyLen = 960;
const int _textAt = 11;
const int _sigLen = 64;

final Uint8List _keyInfo =
    Uint8List.fromList('miuchio.interaction-key-v1'.codeUnits);
final Uint8List _aadLabel =
    Uint8List.fromList('miuchio.interaction-aad-v1'.codeUnits);
final Uint8List _signLabel =
    Uint8List.fromList('miuchio.interaction-sign-v1'.codeUnits);

enum InteractionKind { heart, comment }

// Authenticated bytes that break the format, or a signature by someone else
class InteractionDamaged implements Exception {
  final String reason;
  const InteractionDamaged(this.reason);
  @override
  String toString() => 'InteractionDamaged($reason)';
}

// The exact upload an interaction belongs to
class InteractionTarget {
  final Uint8List albumId;
  final Uint8List mediaId;
  final Uint8List uploadId;
  final Uint8List blobSha256;
  final Uint8List? thumbSha256;

  InteractionTarget._(this.albumId, this.mediaId, this.uploadId,
      this.blobSha256, this.thumbSha256);

  // Null for a record that does not name one complete upload
  static InteractionTarget? of(MediaRecord r) =>
      r.uploadId == null || r.hasThumb != (r.thumbSha256 != null)
          ? null
          : named(
              albumId: r.albumId,
              mediaId: r.id,
              uploadId: r.uploadId!,
              blobSha256: r.blobSha256,
              thumbSha256: r.thumbSha256,
            );

  static InteractionTarget? named({
    required String albumId,
    required String mediaId,
    required String uploadId,
    required Uint8List blobSha256,
    required Uint8List? thumbSha256,
  }) {
    final album = uuidToBytes(albumId);
    final media = uuidToBytes(mediaId);
    final upload = uuidToBytes(uploadId);
    if (album == null || media == null || upload == null) return null;
    if (!_isDigest(blobSha256)) return null;
    if (thumbSha256 != null && !_isDigest(thumbSha256)) return null;
    return InteractionTarget._(album, media, upload, blobSha256, thumbSha256);
  }

  // One exact upload with one exact pair of files
  late final String key = base64.encode([
    ...uploadId,
    ...blobSha256,
    ...?thumbSha256,
  ]);

  static bool _isDigest(Uint8List d) => d.length == 32 && d.any((b) => b != 0);
}

class InteractionContext {
  final InteractionTarget target;
  final Uint8List interactionId;
  final int epoch;
  final Uint8List author;
  final int generation;

  const InteractionContext({
    required this.target,
    required this.interactionId,
    required this.epoch,
    required this.author,
    required this.generation,
  });

  // format(1) ‖ album(16) ‖ media(16) ‖ upload(16) ‖ interaction(16) ‖
  // u32_be(epoch) ‖ author(32) ‖ u32_be(generation) ‖ blob_sha256(32) ‖
  // thumb_sha256(32), zeros when the upload has no thumbnail
  Uint8List encode() => (BytesBuilder(copy: false)
        ..addByte(kInteractionFormat)
        ..add(target.albumId)
        ..add(target.mediaId)
        ..add(target.uploadId)
        ..add(_fixed(interactionId, 16))
        ..add(_u32(epoch))
        ..add(_fixed(author, 32))
        ..add(_u32(generation))
        ..add(target.blobSha256)
        ..add(target.thumbSha256 ?? Uint8List(32)))
      .toBytes();
}

class InteractionBody {
  final InteractionKind kind;
  final String text;
  // Unix seconds by the sender's clock, a claim and never an ordering
  final int sentAt;

  const InteractionBody.heart({required this.sentAt})
      : kind = InteractionKind.heart,
        text = '';

  const InteractionBody.comment(this.text, {required this.sentAt})
      : kind = InteractionKind.comment;

  static int minuteOf(DateTime at) {
    final s = at.millisecondsSinceEpoch ~/ 1000;
    return s - s % 60;
  }

  // kind(1) ‖ u16_be(text length) ‖ u64_be(sent at) ‖ text, zero padded
  Uint8List encode() {
    final bytes = utf8.encode(text);
    if (kind == InteractionKind.heart
        ? bytes.isNotEmpty
        : bytes.isEmpty || bytes.length > kCommentMaxBytes) {
      throw ArgumentError('text does not fit the format');
    }
    final out = Uint8List(_bodyLen);
    ByteData.sublistView(out)
      ..setUint8(0, kind.index + 1)
      ..setUint16(1, bytes.length)
      ..setUint64(3, sentAt);
    out.setRange(_textAt, _textAt + bytes.length, bytes);
    return out;
  }

  static InteractionBody decode(Uint8List b) {
    if (b.length != _bodyLen) throw const InteractionDamaged('length');
    final view = ByteData.sublistView(b);
    final length = view.getUint16(1);
    final sentAt = view.getUint64(3);
    if (length > kCommentMaxBytes) throw const InteractionDamaged('text');
    for (var i = _textAt + length; i < _bodyLen; i++) {
      if (b[i] != 0) throw const InteractionDamaged('padding');
    }
    switch (view.getUint8(0)) {
      case 1:
        if (length != 0) throw const InteractionDamaged('heart text');
        return InteractionBody.heart(sentAt: sentAt);
      case 2:
        if (length == 0) throw const InteractionDamaged('empty comment');
        try {
          return InteractionBody.comment(
              const Utf8Decoder()
                  .convert(Uint8List.sublistView(b, _textAt, _textAt + length)),
              sentAt: sentAt);
        } on FormatException {
          throw const InteractionDamaged('utf-8');
        }
      default:
        throw const InteractionDamaged('kind');
    }
  }
}

abstract class InteractionCodec {
  static Future<Uint8List> deriveKey(
          Uint8List mk, Uint8List albumId, int epoch) =>
      Hkdf.derive(
        ikm: mk,
        salt: Uint8List(0),
        info: Uint8List.fromList([..._keyInfo, ...albumId, ..._u32(epoch)]),
        length: 32,
      );

  static Uint8List signedBytes(Uint8List context, Uint8List body) =>
      Uint8List.fromList([..._signLabel, ...context, ...body]);

  static Future<Uint8List> seal({
    required Uint8List key,
    required InteractionContext context,
    required InteractionBody body,
    required Future<Uint8List> Function(Uint8List message) sign,
  }) async {
    final c = context.encode();
    final b = body.encode();
    final sig = await sign(signedBytes(c, b));
    final plain = Uint8List.fromList([...b, ...sig]);
    try {
      return await Aead.encrypt(
        version: kVerAesGcm,
        key: key,
        plaintext: plain,
        aad: Uint8List.fromList([..._aadLabel, ...c]),
      );
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }

  static Future<InteractionBody> open({
    required Uint8List key,
    required InteractionContext context,
    required Uint8List payload,
    required Uint8List authorIk,
  }) async {
    if (payload.length != kInteractionPayloadLen || payload[0] != kVerAesGcm) {
      throw const InteractionDamaged('payload');
    }
    final c = context.encode();
    final Uint8List plain;
    try {
      plain = await Aead.decrypt(
        wire: payload,
        key: key,
        aad: Uint8List.fromList([..._aadLabel, ...c]),
      );
    } on AeadAuthFailed {
      throw const InteractionDamaged('tag');
    }
    try {
      final b = Uint8List.sublistView(plain, 0, _bodyLen);
      final sig = Uint8List.sublistView(plain, _bodyLen, _bodyLen + _sigLen);
      if (!await Sign.verify(authorIk, signedBytes(c, b), sig)) {
        throw const InteractionDamaged('signature');
      }
      return InteractionBody.decode(b);
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }
}

Uint8List _u32(int v) {
  if (v < 0 || v > 0xFFFFFFFF) throw ArgumentError.value(v);
  return Uint8List(4)..buffer.asByteData().setUint32(0, v);
}

Uint8List _fixed(Uint8List b, int n) {
  if (b.length != n) throw ArgumentError('expected $n bytes, got ${b.length}');
  return b;
}
