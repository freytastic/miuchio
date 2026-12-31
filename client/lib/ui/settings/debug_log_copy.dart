import 'package:miuchio/diagnostics/debug_log.dart';

abstract class DebugLogCopy {
  static const String title = 'Debug log';
  static const String lead = 'Only on this phone unless you share it.';
  static const String entriesLabel = 'Log entries';
  static const String problems = 'Problems';
  static const String empty = 'No log entries.';
  static const String problemsEmpty = 'No problems recorded.';
  static const String options = 'Log options';
  static const String optionsTitle = 'Log options';
  static const String limits = 'Up to 500 entries from the last 7 days.';
  static const String shareLog = 'Share log';
  static const String shareProblems = 'Share problems';
  static const String clearAll = 'Clear entire log';
  static const String reviewTitle = 'Review before sharing';
  static String reviewBody(int n, bool problems) =>
      'All $n ${problems ? 'problems' : 'entries'} across every page.';
  static const String shareFailed = 'Couldn’t share the log. Try again.';
  static const String share = 'Share';
  static const String shareSubject = 'Miuchio debug log';
  static const String clearTitle = 'Clear the entire log?';
  static String clearBody(int n) => 'All $n entries on this phone will be '
      'removed, including those outside the current view.';
  static const String cancel = 'Cancel';
  static const String clear = 'Clear log';
  static const String newer = 'Newer';
  static const String older = 'Older';
  static const String jumpLabel = 'Jump to page';
  static const String jumpTitle = 'Jump to page';
  static String span(int from, int to) => '$from–$to';
  static String range(int from, int to, int n) => '$from–$to of $n';
  static String pageOf(int page, int pages) => 'Page $page of $pages';
  static String goTo(int page) => 'Go to page $page';

  static String headline(DebugEntry e) => switch (e.event) {
        DebugEvent.appStart => 'App started',
        DebugEvent.appError => 'App error',
        DebugEvent.uploadQueued => 'Photo queued',
        DebugEvent.uploadRetrying => 'Upload retried',
        DebugEvent.uploadPaused => 'Uploads paused for a key update',
        DebugEvent.uploadRecovered => 'Upload succeeded after retry',
        DebugEvent.uploadFailed => 'Upload failed',
        DebugEvent.downloadFailed => e.stage == 'thumb'
            ? 'Preview failed to load'
            : 'Photo failed to load',
        DebugEvent.requestFailed => 'Server request failed',
        DebugEvent.liveConnected => 'Live updates connected',
        DebugEvent.liveDropped => 'Live updates disconnected',
        DebugEvent.keystoreFailed => 'Secure storage error',
        DebugEvent.albumBlocked => 'Album update blocked by a security check',
        DebugEvent.interactionsFailed => 'Hearts and comments error',
        DebugEvent.activityFailed => 'Activity error',
        DebugEvent.backupFailed => 'Backup didn’t save',
      };

  // Names a cause only when the recorded reason actually establishes it
  static String? cause(DebugEntry e) {
    final r = e.reason;
    if (r == null) return null;
    bool has(String w) => r == w || r.endsWith('_$w');
    if (['peerreset', 'halfopen', 'abort', 'brokenpipe'].any(has)) {
      return 'Connection dropped';
    }
    if (['dns', 'unreachable', 'noroute'].any(has)) {
      return 'No internet connection';
    }
    if (has('refused')) return 'Server refused the connection';
    // Deadline can be a local timeout, so the server is not named
    if (['conntimeout', 'optimeout', 'deadline'].any(has)) return 'Timed out';
    final status = RegExp(r'^http_(5\d{2})$').firstMatch(r)?.group(1);
    if (status != null) return 'Server error $status';
    return switch (r) {
      'aead_auth_failed' ||
      'sha256_mismatch' ||
      'wrap_auth_failed' =>
        'Integrity check failed',
      'no_mk' => 'Missing album key',
      'wrong_size' => 'Incomplete download',
      'rotation_pending' => 'Album key update in progress',
      'epoch_replay' => 'Album key changed during upload',
      'localKeyMissing' => 'Key missing on this phone',
      'E_KEY_TAMPER' => 'Stored key failed tamper check',
      _ => null,
    };
  }

  static String times(int n) => '$n times';
}
