import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/domain/alerts/alerts.dart';

// Strings for the pages the profile rows open
class SettingsCopy {
  const SettingsCopy._();

  static const saveFailed = "Couldn't save that. Try again.";

  static const leavingTitle = 'When you leave';
  static const leavingLead = 'Choose what happens to what you added when you '
      'leave an album or someone removes you.';
  static String leavingRow(LeaveChoice gone) => switch (gone) {
        LeaveChoice(photos: true, interactions: true) => 'Delete all',
        LeaveChoice(photos: true) => 'Delete photos',
        LeaveChoice(interactions: true) => 'Delete comments',
        _ => 'Keep all',
      };
  static const yourPhotos = 'Your photos';
  static const leaveStayBody = 'Everyone in the album can still see them. '
      'They still count toward your storage.';
  static const leaveWithBody = 'Your photos and everything on them disappear '
      'for everyone. Copies people saved on their phones stay there.';
  static const yourTalk = 'Your comments and hearts';
  static const talkStayBody = 'They stay on every photo that remains, under '
      '“Former member”.';
  static const talkWithBody = 'They disappear for everyone, also from other '
      'people’s photos.';
  static const eachTime = 'Can I choose each time?';
  static const eachTimeBody = 'You can change this choice for one album when '
      'you leave. If someone removes you, your default applies '
      'automatically.';
  static const deleteAccount = 'What if I delete my account?';
  static const deleteAccountBody = 'You’re asked again then, for the albums '
      'you’re still in. Both start at Delete for all, whatever you chose '
      'here.';

  static String staying(int n) => n == 1
      ? '1 album stays without you'
      : '$n albums stay without you';
  static String going(int n) =>
      n == 1 ? '1 album will be deleted' : '$n albums will be deleted';
  static const deletionPhotosGo = 'Your photos and everything on them '
      'disappear for everyone.';
  static const deletionPhotosStay = 'Everyone in the album can still see them.';
  static const keptForGood = 'Anything you keep will remain in the album. Your '
      'comments and hearts will appear under “Former member”. You won’t be '
      'able to remove them yourself after deleting your account.';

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

  static const alertsTitle = 'Notifications';
  static const alertsLead = 'Get an alert when something happens in your '
      'albums while Miuchio is closed.';
  static const allowAlerts = 'Allow notifications';
  static const alertsNote = 'Alerts never include names, album titles or '
      'notes. Apple or Google delivers them and can see when they are sent '
      'and which type they are.';
  static const alertsRefused =
      'Notifications for Miuchio are off in your phone’s settings.';
  static const openSettings = 'Open settings';
  static const alertsUnavailable = 'Push notifications are unavailable on '
      'this device. Open Miuchio to see new activity.';
  static const alertMeAbout = 'Alert me about';
  static const alertSound = 'When do they make a sound?';
  static const alertSoundBody = 'The first alert of each type makes a sound. '
      'While it’s still showing, new ones of that type update it silently. '
      'Opening Miuchio clears them all.';

  static ({String title, String when, String example}) alert(AlertType type) =>
      switch (type) {
        AlertType.interactions => (
            title: 'Hearts and notes',
            when: 'On photos you added',
            example: 'New activity on your photo',
          ),
        AlertType.photos => (
            title: 'New photos',
            when: 'In albums you’re in',
            example: 'New photos in an album',
          ),
        AlertType.albums => (
            title: 'Added to an album',
            when: 'Or made the owner of one',
            example: 'You were added to an album',
          ),
        AlertType.requests => (
            title: 'Photo removal requests',
            when: 'In albums you own',
            example: 'Someone asked you to remove a photo',
          ),
        AlertType.members => (
            title: 'People joining or leaving',
            when: 'And when you’re removed',
            example: 'Someone joined or left an album',
          ),
      };
}
