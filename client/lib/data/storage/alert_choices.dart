import 'package:miuchio/domain/alerts/alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AlertChoicesPrefs implements AlertChoices {
  static const String _onKey = 'miuchio.alerts_on';
  static const String _typesKey = 'miuchio.alert_types';
  static const String _registeredKey = 'miuchio.alerts_registered';

  final SharedPreferences _prefs;

  AlertChoicesPrefs(this._prefs);

  @override
  bool get on => _prefs.getBool(_onKey) ?? false;

  @override
  List<AlertType> get types => [
        for (final name in _prefs.getStringList(_typesKey) ?? const <String>[])
          ...AlertType.values.where((t) => t.name == name),
      ];

  @override
  bool get registered => _prefs.getBool(_registeredKey) ?? false;

  @override
  Future<void> save({required bool on, required List<AlertType> types}) async {
    await _prefs.setBool(_onKey, on);
    await _prefs.setStringList(_typesKey, [for (final t in types) t.name]);
  }

  @override
  Future<void> saveRegistered(bool registered) =>
      _prefs.setBool(_registeredKey, registered);
}
