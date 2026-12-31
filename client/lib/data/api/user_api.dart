import 'dart:convert';
import 'package:miuchio/data/api/api_client.dart';

class UserService {
  final ApiClient _client = ApiClient();

  Future<Map<String, dynamic>?> getMe() async {
    try {
      final response = await _client.get('/users/me');
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // quota is 0 when the server sets no limit
  Future<({int used, int quota})?> getStorage() async {
    try {
      final response = await _client.get('/users/me/storage');
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (
        used: (data['used_bytes'] as num).toInt(),
        quota: (data['quota_bytes'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  // Sends only what changed, the other half may not have loaded yet
  Future<bool> setLeaveChoice({bool? photos, bool? interactions}) async {
    try {
      final response = await _client.put('/users/me/preferences', body: {
        if (photos != null) 'delete_media_on_leave': photos,
        if (interactions != null) 'delete_interactions_on_leave': interactions,
      });
      return response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }
}
