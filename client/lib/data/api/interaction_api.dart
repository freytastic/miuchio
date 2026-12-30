import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/e2ee/authority_records.dart';
import 'package:miuchio/e2ee/interaction_format.dart';

import 'api_client.dart';

// A live heart or comment as the server returns it, still sealed
class RemoteInteraction {
  final int seq;
  final String id;
  final int epoch;
  final String author;
  final int generation;
  final String mediaId;
  final String uploadId;
  final Uint8List payload;

  const RemoteInteraction({
    required this.seq,
    required this.id,
    required this.epoch,
    required this.author,
    required this.generation,
    required this.mediaId,
    required this.uploadId,
    required this.payload,
  });

  factory RemoteInteraction.fromJson(Map<String, dynamic> j) {
    if (j['format'] != kInteractionFormat) {
      throw const FormatException('unsupported interaction format');
    }
    return RemoteInteraction(
      seq: (j['seq'] as num).toInt(),
      id: j['interaction_id'] as String,
      epoch: (j['epoch'] as num).toInt(),
      author: j['author'] as String,
      generation: (j['author_generation'] as num).toInt(),
      mediaId: j['media_id'] as String,
      uploadId: j['upload_id'] as String,
      payload: base64.decode(j['payload'] as String),
    );
  }
}

class InteractionPage {
  final int floor;
  // Every page of one pass stops at the same change
  final int through;
  final int? next;
  final List<RemoteInteraction> live;
  final List<String> deleted;
  final List<SignedNote> notes;
  // Live, but in a form this version of the app cannot read
  final List<String> unread;
  final bool incomplete;

  const InteractionPage({
    required this.floor,
    required this.through,
    this.next,
    this.live = const [],
    this.deleted = const [],
    this.notes = const [],
    this.unread = const [],
    this.incomplete = false,
  });

  factory InteractionPage.fromJson(String albumId, Map<String, dynamic> j) {
    final album = uuidToBytes(albumId)!;
    final live = <RemoteInteraction>[];
    final deleted = <String>[];
    final unread = <String>[];
    for (final c in (j['changes'] as List).cast<Map<String, dynamic>>()) {
      if (c['deleted'] == true) {
        deleted.add(c['interaction_id'] as String);
        continue;
      }
      try {
        live.add(RemoteInteraction.fromJson(c));
      } catch (_) {
        final id = c['interaction_id'];
        unread.add(id is String ? id : '');
      }
    }
    // One bad note leaves only its own author unverified
    final notes = <SignedNote>[];
    for (final n in (j['notes'] as List? ?? const [])) {
      try {
        notes.add(SignedNote.fromJson(album, n as Map<String, dynamic>));
      } catch (_) {}
    }
    return InteractionPage(
      floor: (j['floor'] as num).toInt(),
      through: (j['through'] as num).toInt(),
      next: (j['next'] as num?)?.toInt(),
      live: live,
      deleted: deleted,
      notes: notes,
      unread: unread,
      incomplete: j['incomplete'] == true,
    );
  }
}

abstract class InteractionApi {
  // A snapshot without a cursor, otherwise the changes after it. Later pages
  // repeat through and pass the previous page's next as after
  Future<InteractionPage> page(String albumId,
      {int? cursor, int? through, int? after});

  // The sequence it was stored under, the same one for an identical retry
  Future<int> create(String albumId, Map<String, dynamic> request);

  Future<void> delete(String albumId, String id,
      {required int generation, int? adminTerm});

  Future<void> removeByAuthor(String albumId, String id,
      {required int generation, required int adminTerm});
}

class HttpInteractionApi implements InteractionApi {
  final ApiClient _api;
  HttpInteractionApi(this._api);

  @override
  Future<InteractionPage> page(String albumId,
      {int? cursor, int? through, int? after}) async {
    final query = [
      'mode=${cursor == null ? 'snapshot' : 'delta'}',
      if (cursor != null) 'cursor=$cursor',
      if (through != null) 'through=$through',
      if (after != null) 'after=$after',
    ].join('&');
    final resp = await _api.get('/albums/$albumId/interactions?$query');
    return InteractionPage.fromJson(
        albumId, jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<int> create(String albumId, Map<String, dynamic> request) async {
    final resp =
        await _api.post('/albums/$albumId/interactions', body: request);
    return ((jsonDecode(resp.body) as Map<String, dynamic>)['seq'] as num)
        .toInt();
  }

  @override
  Future<void> delete(String albumId, String id,
      {required int generation, int? adminTerm}) {
    final term = adminTerm == null ? '' : '&admin_term=$adminTerm';
    return _api.delete(
        '/albums/$albumId/interactions/$id?generation=$generation$term');
  }

  @override
  Future<void> removeByAuthor(String albumId, String id,
          {required int generation, required int adminTerm}) =>
      _api.post('/albums/$albumId/interactions/remove-by-author', body: {
        'interaction_id': id,
        'generation': generation,
        'admin_term': adminTerm,
      });
}
