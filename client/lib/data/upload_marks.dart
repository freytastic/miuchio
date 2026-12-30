// Uploads known to be gone. A media id can name a later upload, so a mark
// covers only the one that was deleted. One made without knowing the upload
// covers them all
class UploadMarks {
  final Map<String, Set<String>> _uploads = {};

  // False when this upload was already marked
  bool add(String mediaId, String? uploadId) {
    if (uploadId == null && _uploads.containsKey(mediaId)) return false;
    return (_uploads[mediaId] ??= {}).add(uploadId ?? '');
  }

  bool remove(String mediaId, String? uploadId) {
    final marks = _uploads[mediaId];
    if (marks == null || !marks.remove(uploadId ?? '')) return false;
    if (marks.isEmpty) _uploads.remove(mediaId);
    return true;
  }

  bool covers(String mediaId, String? uploadId) {
    final marks = _uploads[mediaId];
    if (marks == null) return false;
    return uploadId == null || marks.contains('') || marks.contains(uploadId);
  }
}
