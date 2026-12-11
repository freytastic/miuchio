import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:miuchio/domain/backup/recovery_kit.dart';

class KitUnreadable implements Exception {
  const KitUnreadable();
}

// The system save dialog, so the kit lands in Files, Drive or a password
// manager rather than anywhere the app owns. False when backed out of
Future<bool> saveRecoveryKit(List<String> groups, {String? account}) async {
  final text = recoveryKitText(groups, account: account);
  final path = await FilePicker.saveFile(
    fileName: kRecoveryKitName,
    type: FileType.custom,
    allowedExtensions: const ['txt'],
    bytes: Uint8List.fromList(utf8.encode(text)),
  );
  return path != null;
}

// The picked file's text, null when nothing was picked
Future<String?> pickRecoveryKit() async {
  final result = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['txt'],
    withData: true,
  );
  final file = result?.files.singleOrNull;
  if (file == null) return null;
  final bytes = file.bytes;
  if (bytes == null || bytes.length > kRecoveryKitMaxBytes) {
    throw const KitUnreadable();
  }
  return utf8.decode(bytes, allowMalformed: true);
}
