import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/backup/recovery_kit.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';

void main() {
  final code = RecoveryCode.generate();
  final canonical = code.canonical;

  test('reads the code back out of its own kit', () {
    final kit = recoveryKitText(code.groups, account: 'abcd@efgh.ijkl');
    expect(recoveryCodeIn(kit), canonical);
  });

  test('reads a pasted code in any of its written forms', () {
    expect(recoveryCodeIn(code.display), canonical);
    expect(recoveryCodeIn(code.groups.join(' ').toLowerCase()), canonical);
    expect(
        recoveryCodeIn('my code: ${code.groups.join(' ')} thanks'), canonical);
    expect(recoveryCodeIn(canonical), canonical);
  });

  test('folds the look alikes the way typing does', () {
    final typed = canonical.replaceAll('0', 'o').replaceAll('1', 'l');
    expect(recoveryCodeIn(typed), canonical);
  });

  test('finds nothing in text without a whole code', () {
    expect(recoveryCodeIn('Miuchio recovery kit'), isNull);
    expect(recoveryCodeIn(code.groups.take(12).join(' ')), isNull);
  });

  // Picking one of two would restore with a code the user never meant
  test('refuses text holding two different codes', () {
    final other = RecoveryCode.generate();
    expect(recoveryCodeIn('${code.display}\n\n${other.display}'), isNull);
  });
}
