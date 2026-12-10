import 'package:miuchio/domain/backup/backup_restore.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';

abstract class BackupCopy {
  static const String title = 'Backup';
  static const String codeWarning =
      'This code is the only way to get your albums back on a new phone. Keep '
      'it somewhere other than this phone.';

  static String status(BackupStatus s) => switch (s) {
        BackupStatus.loading => '',
        BackupStatus.off => 'Off',
        BackupStatus.upToDate => 'On and up to date',
        BackupStatus.waiting => 'On, waiting to save the latest changes',
        BackupStatus.attention => 'Needs attention',
      };

  static String? rowValue(BackupStatus s) => switch (s) {
        BackupStatus.loading => null,
        BackupStatus.off => 'Off',
        BackupStatus.upToDate || BackupStatus.waiting => 'On',
        BackupStatus.attention => 'Needs attention',
      };

  static String attention(BackupAttention a) => switch (a) {
        BackupAttention.conflict =>
          'Another phone changed your backup. Replace it with this phone’s '
              'keys to keep backing up.',
        BackupAttention.tooLarge =>
          'Your backup is too large to save. Leave albums you no longer need, '
              'then try again.',
        BackupAttention.failing =>
          'Backup hasn’t saved in a while. Check your connection.',
      };

  static const String tryAgain = 'Try again';
  static String attentionAction(BackupAttention a) =>
      a == BackupAttention.conflict ? 'Replace' : tryAgain;

  static String phone({required bool on, required bool lost}) => lost
      ? on
          ? 'Sign in on a new phone and type your recovery code. Your albums '
              'come back.'
          : 'Without a backup, your albums can’t be brought back if you lose '
              'this phone.'
      : on
          ? 'Your albums open with the keys on this phone. Miuchio keeps a '
              'locked copy that only your code opens.'
          : 'Your albums open with the keys on this phone. Not even Miuchio '
              'has a copy.';

  static const String phoneHolds = 'Holds the keys';
  static const String phoneGone = 'Gone, with the keys';
  static String cloud({required bool on}) =>
      on ? 'A locked copy of the keys' : 'Locked photos, no keys';

  static const String turnOn = 'Turn on backup';
  static const String showCode = 'Show recovery code';
  static const String hideCode = 'Hide code';
  static const String turnOff = 'Turn off backup';
  static const String offTitle = 'Turn off backup?';
  static const String offBody =
      'Miuchio deletes the locked copy of your keys. If you lose this phone '
      'after that, your albums can’t be brought back.';
  static const String offConfirm = 'Turn off';
  static const String cancel = 'Cancel';
  static const String offFailed =
      'Couldn’t turn off backup. Check your connection and try again.';
  static const String retryFailed = 'That didn’t work. Try again later.';

  static const String introTitle = 'Back up your keys';
  static const String introLead =
      'If you lose this phone, a recovery code brings your albums back on a '
      'new one. Miuchio keeps a locked copy of your keys that only your code '
      'opens.';
  static const String make = 'Make my recovery code';
  static const String notNow = 'Not now';

  static const String codeTitle = 'Your recovery code';
  static const String copy = 'Copy';
  static const String copied = 'Copied';
  static const String saved = 'I saved it';

  static const String checkTitle = 'Check your code';
  static String checkLead(int a, int b) =>
      'Type group $a and group $b of your code.';
  static String group(int n) => 'Group $n';
  static const String mismatch = 'That doesn’t match your code. Look again.';
  static const String seeAgain = 'Show the code again';

  static const String doneTitle = 'Backup is on';
  static const String doneLead =
      'Your keys are saved, locked with your code. Miuchio keeps the copy up '
      'to date as your albums change.';
  static const String doneWaitingLead =
      'Your code is ready. Miuchio saves the locked copy of your keys as soon '
      'as you’re back online.';
  static const String done = 'Done';

  static const String newCode = 'Make a new recovery code';
  static const String newIntroTitle = 'Make a new recovery code';
  static const String newIntroLead =
      'Do this if someone may have seen your code, or if you lost it. Once '
      'the new code is saved, your old one stops opening your backup.';
  static const String makeNew = 'Make my new code';
  static const String newCodeTitle = 'Your new recovery code';
  static const String saveNew = 'Save new code';
  static const String newDoneTitle = 'New code saved';
  static const String newDoneLead =
      'Your backup now opens only with your new code. You can throw the old '
      'one away.';
  static const String newWaitingLead =
      'Your new code takes over as soon as your backup saves. Until Backup '
      'shows it is up to date, keep both your old and new codes.';
  static const String newCodeWaiting =
      'Your new code is waiting to be saved. Until then, keep both your old '
      'and new codes.';
  static const String newCodeFailed =
      'Couldn’t save a new code. Open Backup and try again.';

  static const String notReady =
      'This phone is still setting up. Try again in a moment.';
  static const String failed =
      'Couldn’t turn on backup. Check your connection and try again.';

  static const String restoreButton = 'Restore with recovery code';
  static const String lostWithBackup =
      'This account has a backup. Type your recovery code to bring your '
      'albums back on this phone.';
  static const String restoreTitle = 'Restore your albums';
  static const String restoreLead =
      'Type the recovery code you saved when you turned on backup.';
  static const String codeField = 'Recovery code';
  static const String restore = 'Restore';
  static const String restoreSignsOut =
      'Restoring signs Miuchio out on every other phone.';
  static String restoreProblem(RestoreProblem p) => switch (p) {
        RestoreProblem.notACode =>
          'That isn’t a recovery code. Check it and try again.',
        RestoreProblem.noBackup => 'This account has no backup.',
        RestoreProblem.wrongCode =>
          'That code doesn’t match this account’s backup.',
        RestoreProblem.keysDoNotMatch =>
          'This backup holds older keys that can’t open your albums.',
        RestoreProblem.offline =>
          'Couldn’t reach Miuchio. Check your connection and try again.',
        RestoreProblem.changed =>
          'Your backup changed while restoring. Try again.',
      };
  static const String restoreFailed = 'Something went wrong. Try again.';

  static const String noteOff = 'Keep your albums if you lose this phone';
  static const String noteAttention = 'Backup needs attention';
  static const String open = 'Open';
}
