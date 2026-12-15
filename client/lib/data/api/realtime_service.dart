import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/constants.dart';
import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/trace.dart';

class RealtimeEvent {
  final String type;
  final Map<String, dynamic> payload;
  const RealtimeEvent({required this.type, required this.payload});
}

class RealtimeService {
  final ApiClient _api;
  final _controller = StreamController<RealtimeEvent>.broadcast();
  final _connectedController = StreamController<void>.broadcast();

  WebSocketChannel? _channel;
  bool _active = false;
  bool _terminated = false;
  // Bumped by every connect and disconnect, so a loop from an earlier run
  // whose ticket arrives late opens nothing
  int _run = 0;
  Completer<void>? _backoff;

  RealtimeService(this._api);

  Stream<RealtimeEvent> get stream => _controller.stream;

  // May fire before an upgrade failure, so catch up consumers must be idempotent
  Stream<void> get connected => _connectedController.stream;

  Future<void> connect() async {
    if (_active || _terminated) return;
    _active = true;
    _connectLoop(++_run);
  }

  bool _current(int run) => _active && run == _run;

  // A refused build cannot reconnect until it updates
  static Duration _retryAfter(Object error) =>
      error is ApiError && error.isUpdateRequired
          ? const Duration(minutes: 1)
          : const Duration(seconds: 3);

  Future<void> _connectLoop(int run) async {
    while (_current(run)) {
      try {
        await _connectOnce(run);
        if (_current(run)) {
          DebugLog.record(DebugEvent.liveDropped, reason: 'closed');
        }
      } catch (e) {
        if (!_current(run)) return;
        DebugLog.record(DebugEvent.liveDropped, reason: Trace.reasonOf(e));
        // Back off before retrying after a connection failure
        final backoff = _backoff = Completer<void>();
        await Future.any(
            [Future<void>.delayed(_retryAfter(e)), backoff.future]);
      }
    }
  }

  Future<void> _connectOnce(int run) async {
    // The bearer token buys a short lived ticket and never enters the WS URL
    final resp = await _api.post('/ws-ticket');
    if (!_current(run)) return;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final ticket = data['ticket'] as String;

    final channel = _channel =
        WebSocketChannel.connect(buildWsUri(AppConstants.baseURL, ticket));
    _connectedController.add(null);
    // Connected fires before the upgrade settles, so log only a real handshake
    unawaited(channel.ready.then(
      (_) => DebugLog.record(DebugEvent.liveConnected),
      onError: (_) {},
    ));

    await for (final raw in channel.stream) {
      if (!_current(run)) break;
      if (raw is! String) continue;
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _controller.add(RealtimeEvent(
          type: map['type'] as String,
          payload: (map['payload'] as Map<String, dynamic>?) ?? {},
        ));
      } catch (_) {
        // Malformed frame, skip
      }
    }
  }

  // Static so tests can check the bearer token never reaches the URL
  static Uri buildWsUri(String apiBase, String ticket) {
    final wsBase = apiBase
        .replaceFirst('http://', 'ws://')
        .replaceFirst('https://', 'wss://');
    return Uri.parse('$wsBase/ws?ticket=$ticket');
  }

  // Once this returns no socket opens and no event or connected fires until
  // the next connect
  Future<void> disconnect() async {
    _active = false;
    _run++;
    final backoff = _backoff;
    if (backoff != null && !backoff.isCompleted) backoff.complete();
    final channel = _channel;
    _channel = null;
    await channel?.sink.close();
  }

  // Prevents later connect calls from reopening the wiped service graph
  Future<void> terminate() async {
    _terminated = true;
    await disconnect();
  }

  void dispose() {
    disconnect();
    _controller.close();
    _connectedController.close();
  }
}
