import 'dart:convert';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/domain/albums/album_cleanup.dart';

class AlbumService {
  final ApiClient _client = ApiClient();

  // Null distinguishes a failed refresh from an empty shelf
  Future<List<AlbumModel>?> getMyAlbums() async {
    try {
      final response = await _client.get('/albums');
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((json) => AlbumModel.fromJson(json)).toList();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // Only a typed refusal counts as gone: anything else may be transient
  Future<AlbumPresence> probeAlbum(String id) async {
    try {
      final response = await _client.get('/albums/$id');
      return response.statusCode == 200
          ? AlbumPresence.member
          : AlbumPresence.unknown;
    } on ApiError catch (e) {
      return switch (e.code) {
        'E_NOT_MEMBER' || 'E_MEMBER_REVOKED' => AlbumPresence.gone,
        _ => AlbumPresence.unknown,
      };
    } catch (_) {
      return AlbumPresence.unknown;
    }
  }

  Future<AlbumModel?> getAlbum(String id) async {
    try {
      final response = await _client.get('/albums/$id');
      if (response.statusCode == 200) {
        return AlbumModel.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // Epoch 0 must install before the real encrypted title can be written
  // This invalid ciphertext safely falls back to Untitled Album
  static const _placeholderNameCt = '////'; // base64 of 0xFF 0xFF 0xFF

  Future<AlbumModel?> createAlbum() async {
    try {
      final response = await _client.post(
        '/albums',
        body: {'name_ct': _placeholderNameCt},
      );
      if (response.statusCode == 201) {
        return AlbumModel.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> updateAlbumNameCt(String albumId, String nameCtB64) async {
    try {
      final response = await _client.patch(
        '/albums/$albumId',
        body: {'name_ct': nameCtB64},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  // The server resolves the caller's member_token itself
  Future<bool> putProfileCt(String albumId, String nameCtB64) async {
    try {
      final response = await _client.put(
        '/albums/$albumId/members/me/profile-ct',
        body: {'name_ct': nameCtB64},
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteAlbum(String id) async {
    try {
      final response = await _client.delete('/albums/$id');
      return response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<List<AlbumMember>> listMembers(String albumId) async {
    try {
      final response = await _client.get('/albums/$albumId/members');
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((j) => AlbumMember.fromJson(j)).toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  // The older removal route cannot carry both choices, so a refusal or a lost
  // answer never falls back to it
  Future<bool> leave(String albumId, String memberToken,
          {required int generation, required LeaveChoice choice}) =>
      _depart(albumId, {
        'action': 'leave',
        'member_token': memberToken,
        'member_generation': generation,
        'generation': generation,
        'delete_media': choice.photos,
        'delete_interactions': choice.interactions,
      });

  // What the member wants kept is their setting, the owner can only add to it
  Future<bool> removeMember(String albumId, String memberToken,
          {required int memberGeneration,
          required int generation,
          required int adminTerm,
          bool removeInteractions = false}) =>
      _depart(albumId, {
        'action': 'remove',
        'member_token': memberToken,
        'member_generation': memberGeneration,
        'generation': generation,
        'admin_term': adminTerm,
        if (removeInteractions) 'remove_all_interactions': true,
      });

  Future<bool> _depart(String albumId, Map<String, dynamic> body) async {
    try {
      final response =
          await _client.post('/albums/$albumId/member-departures', body: body);
      return response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }
}
