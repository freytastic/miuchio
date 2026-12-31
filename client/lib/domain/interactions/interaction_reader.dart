import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/data/storage/interaction_store.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/interaction_format.dart';

import 'interaction_ledger.dart';
import 'interaction_sender.dart' show OwnHearts, RefusalReason;
import 'interaction_trouble.dart';

// Why an entry is not shown. Only a damaged one can never open, failed means
// this phone could not try
enum Unopened { unverified, missingKey, failed, damaged }

class OpenedInteractions {
  final Map<String, InteractionBody> bodies = {};
  final Map<String, Unopened> unopened = {};
}

typedef AdmitSigner = Future<bool> Function(
    Uint8List albumId, Uint8List token, Uint8List ik);

typedef _Opened = ({String target, String signer, InteractionBody body});

// Opens entries against the exact upload they are shown beside. What opened is
// remembered only in memory, with the key that vouched for it
class InteractionReader {
  final InteractionStore _store;
  final AlbumKeyStore _keys;
  final AdmitSigner _admits;
  final Map<(String album, String id), _Opened> _open = {};
  int _cleared = 0;

  InteractionReader(this._store, this._keys, {required AdmitSigner admits})
      : _admits = admits;

  // Whatever is being opened meanwhile is not remembered either
  void clear() {
    _cleared++;
    _open.clear();
  }

  Future<OpenedInteractions> open(InteractionLedger ledger,
      Iterable<InteractionEntry> entries, InteractionTarget target) async {
    final out = OpenedInteractions();
    final cleared = _cleared;
    final album = ledger.scope.albumId;
    final signers = await _signers(ledger, entries, target.albumId);
    final sealed = <int, List<InteractionEntry>>{};
    for (final e in entries) {
      final signer = signers[e.stay];
      final held = _open[(album, e.id)];
      if (signer == null) {
        out.unopened[e.id] = Unopened.unverified;
      } else if (held != null &&
          held.target == target.key &&
          held.signer == signer) {
        out.bodies[e.id] = held.body;
      } else {
        (sealed[e.epoch] ??= []).add(e);
      }
    }
    if (sealed.isEmpty) return out;
    final payloads = await _store.payloads(album, [
      for (final group in sealed.values)
        for (final e in group) e.id,
    ]);
    for (final MapEntry(key: epoch, value: group) in sealed.entries) {
      Uint8List? key;
      try {
        key = await _keyFor(target.albumId, epoch);
        for (final e in group) {
          if (key == null) {
            out.unopened[e.id] = Unopened.missingKey;
            continue;
          }
          final signer = signers[e.stay]!;
          final payload = payloads[e.id];
          if (payload == null) {
            out.unopened[e.id] = Unopened.failed;
            continue;
          }
          try {
            final body = await _openOne(key, e, target, signer, payload);
            out.bodies[e.id] = body;
            if (cleared == _cleared) {
              _open[(album, e.id)] =
                  (target: target.key, signer: signer, body: body);
            }
          } on InteractionDamaged {
            out.unopened[e.id] = Unopened.damaged;
          } catch (err) {
            noteInteractionFailure(InteractionStage.open, err);
            out.unopened[e.id] = Unopened.failed;
          }
        }
      } catch (e) {
        noteInteractionFailure(InteractionStage.open, e);
        for (final e in group) {
          if (!out.bodies.containsKey(e.id)) {
            out.unopened[e.id] ??= Unopened.failed;
          }
        }
      } finally {
        key?.fillRange(0, key.length, 0);
      }
    }
    return out;
  }

  // An own item of this stay that cannot be opened yet could be a heart already
  // there. One that never will be, or from an earlier stay, holds nothing up
  Future<OwnHearts> ownHearts(
      InteractionLedger ledger, InteractionTarget target) async {
    final own = [
      for (final e in ledger.on(uuidFromBytes(target.uploadId)))
        if (e.author == ledger.scope.self) e,
    ];
    final opened = await open(ledger, own, target);
    final why = {
      for (final e in own)
        if (e.generation == ledger.scope.membership) opened.unopened[e.id],
    }..removeAll(const [null, Unopened.damaged]);
    return (
      ids: [
        for (final e in opened.bodies.entries)
          if (e.value.kind == InteractionKind.heart) e.key,
      ],
      blocked: why.isEmpty
          ? null
          : why.contains(Unopened.missingKey)
              ? RefusalReason.updatingKeys
              : RefusalReason.other,
    );
  }

  // The verified key of each stay, without those this phone disagrees with now
  Future<Map<String, String>> _signers(InteractionLedger ledger,
      Iterable<InteractionEntry> entries, Uint8List albumId) async {
    final out = <String, String>{};
    for (final author in {for (final e in entries) e.stay: e.author}.entries) {
      final signer = ledger.signers[author.key];
      if (signer != null &&
          signer != CheckedStays.disputed &&
          await _admits(
              albumId, base64.decode(author.value), base64.decode(signer))) {
        out[author.key] = signer;
      }
    }
    return out;
  }

  Future<Uint8List?> _keyFor(Uint8List albumId, int epoch) async {
    if (!(await _keys.presentEpochs(albumId)).contains(epoch)) return null;
    return _keys.useMk(
        albumId, epoch, (mk) => InteractionCodec.deriveKey(mk, albumId, epoch));
  }

  static Future<InteractionBody> _openOne(Uint8List key, InteractionEntry e,
      InteractionTarget target, String signer, Uint8List payload) {
    final id = uuidToBytes(e.id);
    if (id == null) throw const InteractionDamaged('id');
    return InteractionCodec.open(
      key: key,
      context: InteractionContext(
        target: target,
        interactionId: id,
        epoch: e.epoch,
        author: base64.decode(e.author),
        generation: e.generation,
      ),
      payload: payload,
      authorIk: base64.decode(signer),
    );
  }
}
