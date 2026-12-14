import 'package:miuchio/domain/upload/upload_snapshot.dart';

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  if (bytes < 1024 * 1024 * 1024) {
    final mb = bytes / (1024 * 1024);
    return mb < 10 ? '${mb.toStringAsFixed(1)} MB' : '${mb.round()} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

String panelTitle(UploadBatchSnapshot b) {
  if (b.settled && b.doneCount == b.totalCount) return 'Photos added';
  if (b.paused != null || b.settled) return 'Upload paused';
  return 'Adding photos';
}

String addedOf(UploadBatchSnapshot b) =>
    '${b.doneCount} of ${b.totalCount} added';

String retryLabel(int n) => 'Retry $n photo${n == 1 ? '' : 's'}';

String pillRetry(int n) => '$n to retry';

String? pauseNote(UploadBatchSnapshot b) {
  if (b.paused == null) return null;
  return 'Waiting to send. Your photos are safe on this phone.';
}

// The same undecodable bytes would fail every retry
String unprocessableHeadline(int count) =>
    '$count photo${count == 1 ? '' : 's'} couldn’t be opened.';

String unprocessableBody(int count) => count == 1
    ? 'It wasn’t added. Try a different one.'
    : 'They weren’t added. Try different ones.';

String storageFullHeadline({required bool server}) => server
    ? 'Miuchio can’t take new photos right now.'
    : 'Your storage is full.';

String storageFullBody(int count, {required bool server}) {
  final what = count == 1 ? 'This photo wasn’t' : '$count photos weren’t';
  return server
      ? '$what added. Try again later.'
      : '$what added. Delete some photos you added to make room, then try '
          'again.';
}
