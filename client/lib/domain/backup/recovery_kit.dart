import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/handle.dart';

// Plain text, so any phone or computer opens it and a restore can read the
// code straight back out of it

const String kRecoveryKitName = 'Miuchio recovery kit.txt';
const int kRecoveryKitMaxBytes = 64 * 1024;

String recoveryKitText(List<String> groups, {String? account}) {
  final sb = StringBuffer('Miuchio recovery kit\n');
  if (account != null && account.isNotEmpty) sb.writeln(account);
  sb.writeln();
  for (var i = 0; i < groups.length; i += 3) {
    sb.writeln(groups.skip(i).take(3).join(' '));
  }
  sb
    ..writeln()
    ..writeln('Keep this anywhere but your phone. On a new phone, sign in, '
        'choose Use my recovery code, then open this file or type the code');
  return sb.toString();
}

final RegExp _token = RegExp(r'[0-9A-Za-z]+');
// Groups may sit on separate lines, but a blank line or any other mark ends
// the code
final RegExp _joins = RegExp(r'^[ \t-]*(\r?\n)?[ \t-]*$');

// The canonical code in [text], or null when there is none or more than one
// reading of it
String? recoveryCodeIn(String text) {
  final runs = <List<String>>[];
  var run = <String>[];
  var end = 0;
  for (final m in _token.allMatches(text)) {
    final word = m[0]!;
    final joined = _joins.hasMatch(text.substring(end, m.start));
    end = m.end;
    if (word.length == kRecoveryCodeChars) {
      runs.add([word]);
      run = [];
      continue;
    }
    if (word.length != kRecoveryCodeGroup || !_isGroup(word)) {
      run = [];
      continue;
    }
    if (!joined || run.isEmpty) {
      run = [word];
      runs.add(run);
    } else {
      run.add(word);
    }
  }
  final found = <String>{};
  const span = kRecoveryCodeChars ~/ kRecoveryCodeGroup;
  for (final r in runs) {
    final windows = r.length == 1 ? 1 : r.length - span + 1;
    for (var i = 0; i < windows; i++) {
      final code =
          _parse(r.length == 1 ? r.first : r.sublist(i, i + span).join());
      if (code != null) found.add(code);
    }
  }
  return found.length == 1 ? found.first : null;
}

bool _isGroup(String word) {
  try {
    foldCrockford(word, kRecoveryCodeGroup, '');
    return true;
  } on FormatException {
    return false;
  }
}

String? _parse(String chars) {
  try {
    final code = RecoveryCode.parse(chars);
    final canonical = code.canonical;
    code.zero();
    return canonical;
  } on InvalidRecoveryCode {
    return null;
  }
}
