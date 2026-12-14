// Strings for the pages the profile rows open
class SettingsCopy {
  const SettingsCopy._();

  static const saveFailed = "Couldn't save that. Try again.";

  static const leavingTitle = 'When you leave';
  static const leavingLead = 'Choose what happens to your photos when you '
      'leave an album or someone removes you.';
  static const leaveStay = 'Your photos stay in the album';
  static const leaveStayBody = 'Everyone in the album can still see them. '
      'They still count toward your storage.';
  static const leaveWith = 'Your photos leave with you';
  static const leaveWithBody = 'Your photos disappear for everyone. Copies '
      'people saved on their phones stay there.';
  static const eachTime = 'Can I choose each time?';
  static const eachTimeBody = 'You can change this choice for one album when '
      'you leave. If someone removes you, your default applies '
      'automatically.';
  static const deleteAccount = 'What if I delete my account?';
  static const deleteAccountBody = 'Deleting your account deletes your photos '
      'from albums you’re still in, whichever option you chose here.';

  static const storageTitle = 'Storage';
  static String inAlbum(String title) => 'in $title';
  static String ofQuota(String quota) => 'of $quota used';
  static const onlyYours = 'Only photos you add use your space.';
  static const yourUploads = 'Your uploads';
  static const other = 'Other';
  static const otherNote = 'Kept after leaving, profile photos, covers';
  static String photos(int n) => '$n photo${n == 1 ? '' : 's'}';
  static const onThisPhone = 'On this phone';
  static const previews = 'Photo previews';
  static String storedLocally(String size) => '$size stored locally';
  static const cleared = 'Cleared';
  static String freeUp(String size) => 'Free up $size';
  static String freeUpAsk(String size) => 'Free up $size?';
  static const freeUpBody = 'This clears older previews on this phone. Your '
      'photos stay in their albums. Previews load again when you open them.';
  static const cancel = 'Cancel';
  static const clearPreviews = 'Clear previews';
}
