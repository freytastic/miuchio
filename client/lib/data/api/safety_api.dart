import 'dart:convert';

import 'package:miuchio/data/last_answer.dart';

import 'api_client.dart';

class BlockRecord {
  final String id;
  final DateTime createdAt;

  const BlockRecord({required this.id, required this.createdAt});

  static BlockRecord? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final at = DateTime.tryParse(json['created_at'] as String? ?? '');
    if (id is! String || at == null) return null;
    return BlockRecord(id: id, createdAt: at);
  }
}

class SafetyApi {
  final ApiClient _api;
  final _held = LastAnswer<List<BlockRecord>>();

  SafetyApi(this._api);

  Future<BlockRecord> block(String albumId, String memberToken) async {
    final resp = await _api
        .post('/albums/$albumId/blocks', body: {'member_token': memberToken});
    final b = BlockRecord.tryFromJson(jsonDecode(resp.body));
    if (b == null) throw const FormatException('bad block response');
    _held.edit((all) => all.any((x) => x.id == b.id) ? all : [b, ...all]);
    return b;
  }

  List<BlockRecord>? heldBlocks(String? user) => _held.peek(user);

  Future<List<BlockRecord>> blocks(String? user) =>
      _held.ask(user, null, _fetchBlocks);

  Future<List<BlockRecord>> _fetchBlocks() async {
    final resp = await _api.get('/blocks');
    final raw = (jsonDecode(resp.body) as Map<String, dynamic>)['blocks'];
    if (raw is! List) return const [];
    return raw.map(BlockRecord.tryFromJson).nonNulls.toList();
  }

  Future<void> unblock(String id) async {
    await _api.delete('/blocks/$id');
    _held.edit((all) => [
          for (final b in all)
            if (b.id != id) b
        ]);
  }
}
