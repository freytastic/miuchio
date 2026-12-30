import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';

abstract class BackupCopy {
  static const String title = 'Backup';

  static String? rowValue(BackupStatus s) => switch (s) {
        BackupStatus.loading => null,
        BackupStatus.off => 'Off',
        BackupStatus.upToDate || BackupStatus.waiting => 'On',
        BackupStatus.attention => 'Needs you',
      };

  static String status(BackupStatus s, {required bool newCodeWaiting}) =>
      switch (s) {
        BackupStatus.loading => '',
        BackupStatus.off => 'Off',
        BackupStatus.attention => 'Needs attention',
        _ when newCodeWaiting => 'New code saving · keep your old one',
        BackupStatus.waiting => 'On · saving',
        BackupStatus.upToDate => 'On · up to date',
      };

  static String attention(BackupAttention a) => switch (a) {
        BackupAttention.conflict => 'Another phone changed your backup',
        BackupAttention.tooLarge =>
          'Too large to save. Leave albums you don’t need',
        BackupAttention.failing => 'Hasn’t saved in a while',
      };
  static String attentionAction(BackupAttention a) =>
      a == BackupAttention.conflict ? 'Replace with this phone' : tryAgain;
  static const String tryAgain = 'Try again';
  static const String retryFailed = 'That didn’t work. Try again later';

  static const String offLead =
      'Lose this phone, lose your albums. A recovery code brings them back.';
  static const String thisPhone = 'This phone';
  static const String hasKeys = 'Has your keys';
  static const String miuchio = 'Miuchio';
  static const String noKeys = 'Photos only, no keys';
  static const String turnOn = 'Turn on backup';

  static const String holdToShow = 'Hold to show';
  static const String letGo = 'Let go to hide';
  static const String saveKit = 'Save recovery kit';
  static const String newCode = 'Make a new code';
  static const String turnOff = 'Turn off backup';
  static const String offTitle = 'Turn off backup?';
  static const String offBody =
      'Your locked copy is deleted. Lose this phone after that and your '
      'albums are gone.';
  static const String offConfirm = 'Turn off';
  static const String keepOn = 'Keep it on';
  static const String offFailed = 'Couldn’t turn off backup. Try again';

  static const String codeLabel = 'Recovery code';
  static const String kit = 'Save kit';
  static const String copy = 'Copy';
  static const String copied = 'Copied';
  static const String kitSaved = 'Kit saved';
  static const String kitFailed = 'Couldn’t save the kit';

  static const String introTitle = 'Make a recovery code';
  static const String introLead =
      'If you lose this phone, it brings your albums back.';
  static const String factOnlyYou = 'Only you hold it';
  static const String factPrivate = 'Miuchio can’t open your backup';
  static const String factQuick = 'Takes a minute';
  static const String make = 'Make my code';
  static const String notNow = 'Not now';

  static const String newIntroTitle = 'Make a new code';
  static const String newIntroLead =
      'Your old code stops working once this one saves.';
  static const String makeNew = 'Make my new code';

  static const String codeTitle = 'Your recovery code';
  static const String newCodeTitle = 'Your new code';
  static const String codeLead = 'Keep it somewhere other than this phone.';
  static const String saved = 'I’ve saved it';

  static const String doneTitle = 'Backup is on';
  static const String doneLead = 'Locked with your code, kept up to date.';
  static const String doneWaitingLead = 'It saves once you’re back online.';
  static const String newDoneTitle = 'New code saved';
  static const String newDoneLead = 'Your old code no longer works.';
  static const String newWaitingLead =
      'Keep your old code until Backup says up to date.';
  static const String done = 'Done';

  static const String notReady = 'This phone is still setting up. Try again';
  static const String failed = 'Couldn’t turn on backup. Try again';
  static const String newCodeFailed = 'Couldn’t save a new code. Try again';

  static const String noteOff = 'Back up your albums';
  static const String noteAttention = 'Backup needs attention';

  static const String welcomeTitle = 'Welcome back.';
  static const String welcomeLead =
      'Your albums are locked. Your recovery code opens them.';
  static const String useCode = 'Use my recovery code';
  static const String oldPhone = 'I still have my old phone';
  static const String lostCode = 'I lost my code';
  static const String oldPhoneTitle = 'Use your old phone';
  static const String oldPhoneBody =
      'Open Miuchio there. Your albums never left it.';
  static const String gotIt = 'Got it';
  static const String back = 'Back';
  static const String lostTitle = 'Without the code';
  static const String lostBody =
      'Only your code opens your albums. Check Files or your password '
      'manager for your kit. If it’s gone, you can start over without them.';
  static const String startOver = 'Start over';
  static const String keepLooking = 'I’ll look for it';

  // No backup, so the albums only open on the old phone
  static const String lockedTitle = 'They stayed behind.';
  static const String lockedLead = 'Your albums only open on your old phone.';
  static const String haveIt = 'I still have that phone';
  static const String dontHaveIt = 'I don’t have it';
  static const String bringTitle = 'Bring them here';
  static const String bringLead =
      'Turn on backup on your old phone. Then this one can open your albums '
      'too.';
  static const List<String> bringSteps = [
    'Open Miuchio on that phone',
    'Profile › Backup › Turn on',
    'Sign in here with your code',
  ];
  static const String backToSignIn = 'Back to sign in';

  static const String startOverTitle = 'Start over?';
  static const String startOverLead =
      'Then you sign up fresh. This can’t be undone.';
  static const String startOverChanged =
      'Your albums changed. Check them again.';
  static const String deletedForGood = 'DELETED FOR GOOD';
  static const String lostAlbums = 'Albums you own and their photos';
  static String lostShared(int n) => n == 1
      ? '1 shared album, for everyone in it'
      : '$n shared albums, for everyone in them';
  static const String lostAccount = 'This account';
  static const String deleteAndStartOver = 'Delete and start over';
  static const String deleteForEveryone = 'Delete for everyone';
  static const String keepAccount = 'Keep my account';
  static const String planFailed = 'Couldn’t reach Miuchio.';
  static const String notDeleted = 'Your account was not deleted. Try again.';

  // Restored on another phone, so this one clears itself
  static const String movedTitle = 'Your account moved.';
  static const String movedClearing =
      'It’s on your other phone now. Clearing this one.';
  static const String movedClose =
      'This phone is clear. Close Miuchio and open it again to sign in here.';
  static const String movedSwipe =
      'This phone is clear. Swipe Miuchio away and open it again to sign in '
      'here.';
  static const String movedStuckTitle = 'Couldn’t clear this phone';
  static const String movedStuck = 'Some of its data is still here.';
  static const String closeMiuchio = 'Close Miuchio';

  static const String enterTitle = 'Enter your recovery code';
  static const String enterLead = 'Small letters are fine.';
  static const String paste = 'Paste';
  static const String openKit = 'Open kit file';
  static String groupsDone(int n, int of) => '$n of $of groups';
  static String notInCodes(String ch) => 'There’s no $ch in codes';
  static const String noCodeFound = 'No recovery code found there';
  static const String kitUnreadable = 'Couldn’t open that file';
  static const String restore = 'Restore my albums';
  static const String signsOut = 'Signs out your other phones.';
  static String restoreProblem(RestoreProblem p) => switch (p) {
        RestoreProblem.notACode => 'That isn’t a whole recovery code',
        RestoreProblem.noBackup => 'This account has no backup',
        RestoreProblem.wrongCode => 'Wrong code. Tap a group to fix it',
        RestoreProblem.keysDoNotMatch =>
          'This backup is too old to open your albums',
        RestoreProblem.offline => 'Can’t reach Miuchio. Check your connection',
        RestoreProblem.changed => 'Your backup changed. Try again',
      };
  static const String restoreFailed = 'Something went wrong. Try again';

  static const List<String> restoredSteps = [
    'Unlocked your backup',
    'Brought back your keys',
    'Opened your albums',
  ];
  static const String restoredTitle = 'You’re back.';
  static const String openAlbums = 'Open my albums';
}
