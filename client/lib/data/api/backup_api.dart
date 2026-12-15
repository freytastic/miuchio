import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';

class HttpBackupApi implements BackupRemote, RestoreRemote {
  final ApiClient _client;
  HttpBackupApi(this._client);

  @override
  Future<({int version, Uint8List blob})?> fetch() async {
    try {
      final resp = await _client.get('/users/me/backup');
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      return (
        version: (body['version'] as num).toInt(),
        blob: base64Decode(body['blob'] as String),
      );
    } on ApiError catch (e) {
      if (e.httpStatus == 404) return null;
      rethrow;
    }
  }

  @override
  Future<int> put({required int expectedVersion, required Uint8List blob}) =>
      _guard(() async {
        final resp = await _client.put('/users/me/backup', body: {
          'expected_version': expectedVersion,
          'blob': base64Encode(blob),
        });
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        return (body['version'] as num).toInt();
      });

  @override
  Future<void> delete({required int expectedVersion}) => _guard(() => _client
      .delete('/users/me/backup', body: {'expected_version': expectedVersion}));

  @override
  Future<int> restored({required int version}) => _guard(() async {
        final resp = await _client
            .post('/users/me/backup/restored', body: {'version': version});
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        return (body['key_generation'] as num).toInt();
      });

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiError catch (e) {
      if (e.httpStatus == 409) throw const BackupConflict();
      if (e.httpStatus == 413) throw const BackupTooLarge();
      rethrow;
    }
  }
}
