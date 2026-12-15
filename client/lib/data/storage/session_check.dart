import 'package:miuchio/domain/account/sign_in_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Absent means unchecked, so a wipe or an install from before the check
// needs the server once
class SessionCheckPrefs implements SessionCheckStore {
  static const String _key = 'miuchio.session.checked';

  @override
  Future<bool> checked() async =>
      (await SharedPreferences.getInstance()).getBool(_key) ?? false;

  @override
  Future<void> forget() async =>
      (await SharedPreferences.getInstance()).remove(_key);

  @override
  Future<void> confirm() async =>
      (await SharedPreferences.getInstance()).setBool(_key, true);
}
