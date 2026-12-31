import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/s3_transport.dart';
import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/trace.dart';

// Why an album's hearts and comments are not up to date. Only a request that
// never reached the server may be called offline
enum SyncTrouble {
  offline,
  server,
  local;

  static SyncTrouble of(Object error) => error is ApiError
      ? server
      : S3Transport.isTransportFailure(error)
          ? offline
          : local;
}

enum InteractionStage {
  load('interaction_load'),
  fetch('interaction_fetch'),
  verify('interaction_verify'),
  commit('interaction_commit'),
  open('interaction_open'),
  send('interaction_send'),
  activity('interaction_activity');

  final String code;
  const InteractionStage(this.code);
}

// Says which step failed and how, never for whom or in which album
void noteInteractionFailure(InteractionStage stage, Object error) =>
    DebugLog.record(DebugEvent.interactionsFailed,
        stage: stage.code,
        reason: error is ApiError ? error.code : Trace.reasonOf(error));
