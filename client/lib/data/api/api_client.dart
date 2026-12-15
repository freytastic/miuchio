import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:miuchio/data/constants.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/trace.dart';
import 'api_error.dart';
import 'session_refresher.dart';
import 'update_gate.dart';

class ApiClient {
  final StorageService _storage = StorageService();
  static Future<RefreshOutcome>? _refreshFuture;

  // Turns a missed realtime revocation into durable local cleanup
  static void Function(String albumId)? onMemberRevoked;

  // Turns a missed album deletion into durable local cleanup
  static void Function(String albumId)? onNotMember;

  // A restore on another phone took this account, so the phone clears itself
  static void Function()? onSessionMoved;

  static final RegExp _albumIdRe = RegExp(r'/albums/([0-9a-fA-F-]{36})');

  // Prevents the old service graph from reaching the server after a wipe
  static bool _terminated = false;
  static void terminate() => _terminated = true;

  Future<Map<String, String>> _headers() async {
    final token = await _storage.getToken();
    return {
      'Content-Type': 'application/json',
      ...UpdateGate.headers,
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  // Reuse the trace ID when retrying after token refresh
  Map<String, String> _withTraceHeader(Map<String, String> h, String traceId) =>
      {...h, 'X-Request-ID': traceId};

  // Replace identifier bearing path segments before logging
  static String _routeOf(String path) {
    final noQuery = path.split('?').first;
    return noQuery
        .replaceFirst(RegExp(r'^/invite/[^/]+'), '/invite/{code}')
        .replaceFirst(
            RegExp(r'^/users/by-handle/[^/]+'), '/users/by-handle/{handle}')
        .replaceAll(
            RegExp(r'/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}'
                r'-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
            '/{id}')
        .replaceAll(RegExp(r'/[A-Za-z0-9_-]{22,}'), '/{token}');
  }

  Future<RefreshOutcome> _handleRefresh() async {
    if (_refreshFuture != null) return await _refreshFuture!;
    _refreshFuture = SessionRefresher().refresh();
    final outcome = await _refreshFuture!;
    _refreshFuture = null;
    return outcome;
  }

  static bool _isMoved(http.Response response) =>
      response.statusCode == 401 &&
      (ApiError.tryParse(response)?.isSessionMoved ?? false);

  Future<http.Response> _sendWithRetry(String method, String path,
      String traceId, Future<http.Response> Function() requestAction) async {
    if (_terminated) throw StateError('api client terminated');
    final span = Trace.start('api.request', traceId: traceId, fields: {
      'method': method,
      'route': _routeOf(path),
    });
    try {
      var response = await requestAction();

      var refreshed = false;
      if (response.statusCode == 401 && !_isMoved(response)) {
        final outcome = await _handleRefresh();
        if (outcome == RefreshOutcome.renewed) {
          refreshed = true;
          response = await requestAction();
        } else if (outcome == RefreshOutcome.rejected) {
          // Clear credentials only when the server rejects the session
          await _storage.deleteAuth();
        } else if (outcome == RefreshOutcome.moved) {
          onSessionMoved?.call();
          // The plain 401 would send the user to sign in over the move
          throw const ApiError(
            code: 'E_SESSION_MOVED',
            message: 'account moved to another phone',
            httpStatus: 401,
          );
        }
      }
      // A restore can land before the refresh or between it and the retry,
      // and no refresh brings it back. The wipe owns the credentials
      if (_isMoved(response)) onSessionMoved?.call();

      if (response.statusCode >= 200 && response.statusCode < 300) {
        span.end(fields: {
          'status': response.statusCode,
          'bytes': response.bodyBytes.length,
          if (refreshed) 'refreshed': true,
        });
        return response;
      }
      span.fail('http_${response.statusCode}', fields: {
        'status': response.statusCode,
        'bytes': response.bodyBytes.length,
        if (refreshed) 'refreshed': true,
      });
      // 4xx answers are ordinary outcomes such as an unknown handle
      if (response.statusCode >= 500) {
        DebugLog.record(DebugEvent.requestFailed,
            reason: 'http_${response.statusCode}',
            stage: method.toLowerCase(),
            route: _routeOf(path));
      }
      final err = ApiError.fromResponse(response);
      UpdateGate.observe(err);
      final album = _albumIdRe.firstMatch(path)?.group(1);
      if (album != null) {
        if (err.code == 'E_MEMBER_REVOKED') onMemberRevoked?.call(album);
        if (err.code == 'E_NOT_MEMBER') onNotMember?.call(album);
      }
      throw err;
    } catch (error) {
      span.fail(Trace.reasonOf(error));
      if (error is! ApiError) {
        DebugLog.record(DebugEvent.requestFailed,
            reason: Trace.reasonOf(error),
            stage: method.toLowerCase(),
            route: _routeOf(path));
      }
      rethrow;
    }
  }

  Future<http.Response> get(String path) async {
    final tid = Trace.currentId ?? Trace.newTraceId();
    return _sendWithRetry('GET', path, tid, () async {
      final url = Uri.parse('${AppConstants.baseURL}$path');
      return await http.get(url,
          headers: _withTraceHeader(await _headers(), tid));
    });
  }

  Future<http.Response> post(String path, {Map<String, dynamic>? body}) async {
    final tid = Trace.currentId ?? Trace.newTraceId();
    return _sendWithRetry('POST', path, tid, () async {
      final url = Uri.parse('${AppConstants.baseURL}$path');
      return await http.post(
        url,
        headers: _withTraceHeader(await _headers(), tid),
        body: body != null ? jsonEncode(body) : null,
      );
    });
  }

  Future<http.Response> put(String path, {Map<String, dynamic>? body}) async {
    final tid = Trace.currentId ?? Trace.newTraceId();
    return _sendWithRetry('PUT', path, tid, () async {
      final url = Uri.parse('${AppConstants.baseURL}$path');
      return await http.put(
        url,
        headers: _withTraceHeader(await _headers(), tid),
        body: body != null ? jsonEncode(body) : null,
      );
    });
  }

  Future<http.Response> delete(String path,
      {Map<String, dynamic>? body}) async {
    final tid = Trace.currentId ?? Trace.newTraceId();
    return _sendWithRetry('DELETE', path, tid, () async {
      final url = Uri.parse('${AppConstants.baseURL}$path');
      return await http.delete(
        url,
        headers: _withTraceHeader(await _headers(), tid),
        body: body != null ? jsonEncode(body) : null,
      );
    });
  }

  Future<http.Response> patch(String path, {Map<String, dynamic>? body}) async {
    final tid = Trace.currentId ?? Trace.newTraceId();
    return _sendWithRetry('PATCH', path, tid, () async {
      final url = Uri.parse('${AppConstants.baseURL}$path');
      return await http.patch(
        url,
        headers: _withTraceHeader(await _headers(), tid),
        body: body != null ? jsonEncode(body) : null,
      );
    });
  }
}
