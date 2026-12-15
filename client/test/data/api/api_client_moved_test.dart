import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/storage/storage_service.dart';

http.Response _refused(String code) =>
    http.Response(jsonEncode({'code': code, 'message': code}), 401);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int moved;
  late List<String> paths;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await StorageService().saveAuth('tok', 'tok', '2030-01-01T00:00:00Z');
    moved = 0;
    paths = [];
    ApiClient.onSessionMoved = () => moved++;
  });

  tearDown(() => ApiClient.onSessionMoved = null);

  Future<Object?> request(http.Response Function(String path) answer) =>
      http.runWithClient(
        () async {
          try {
            await ApiClient().get('/users/me');
            return null;
          } catch (e) {
            return e;
          }
        },
        () => MockClient((req) async {
          paths.add(req.url.path);
          return answer(req.url.path);
        }),
      );

  // No refresh can bring it back, so none is tried
  test('a moved answer reports the move without refreshing', () async {
    final error = await request((_) => _refused('E_SESSION_MOVED'));

    expect((error as ApiError).isSessionMoved, isTrue);
    expect(moved, 1);
    expect(paths.where((p) => p.endsWith('/auth/otp/refresh')), isEmpty);
  });

  // The request's own 401 is plain, so the error must still say moved or the
  // global handler sends the user to sign in over the move
  test('a refresh that finds the move reports it as moved', () async {
    final error = await request((path) => path.endsWith('/auth/otp/refresh')
        ? _refused('E_SESSION_MOVED')
        : _refused('E_AUTH'));

    expect((error as ApiError).isSessionMoved, isTrue);
    expect(moved, 1);
  });

  // The restore lands between the refresh and the retry
  test('a moved answer to the retry still reports the move', () async {
    var asked = 0;
    final error = await request((path) {
      if (path.endsWith('/auth/otp/refresh')) {
        return http.Response(
            jsonEncode({
              'token': 'fresh',
              'refreshToken': 'fresh',
              'expiresAt': '2031-01-01T00:00:00Z',
            }),
            200);
      }
      return _refused(asked++ == 0 ? 'E_AUTH' : 'E_SESSION_MOVED');
    });

    expect((error as ApiError).isSessionMoved, isTrue);
    expect(moved, 1);
  });

  test('a plain sign out stays a sign out', () async {
    final error = await request((_) => _refused('E_AUTH'));

    expect((error as ApiError).isAuth, isTrue);
    expect(moved, 0);
    expect(await StorageService().getToken(), isNull);
  });
}
