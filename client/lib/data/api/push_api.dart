import 'package:miuchio/domain/alerts/alerts.dart';

import 'api_client.dart';

class PushApi implements AlertServer {
  final ApiClient _api;

  PushApi(this._api);

  @override
  Future<void> register(String address, List<AlertType> types) =>
      _api.put('/users/me/push-registration', body: {
        'platform': 'android',
        'address': address,
        'types': [for (final t in types) t.name],
      });

  @override
  Future<void> unregister() => _api.delete('/users/me/push-registration');

  Future<void> acceptAlbum(String albumId, int joins) => _api
      .put('/albums/$albumId/members/me/accepted', body: {'generation': joins});
}
