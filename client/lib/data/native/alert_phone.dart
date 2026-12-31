import 'package:flutter/services.dart';
import 'package:miuchio/domain/alerts/alerts.dart';

// PushBridge.kt. iPhone has no such channel yet and counts as unsupported
class NativeAlertPhone implements AlertPhone {
  static const MethodChannel _channel = MethodChannel('miuchio/push');

  const NativeAlertPhone();

  static Future<bool> _yes(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> supported() => _yes('supported');

  @override
  Future<bool> permitted() => _yes('permitted');

  @override
  Future<bool> ask() => _yes('ask');

  // True once for an alert that was tapped
  static Future<bool> takeTap() => _yes('takeTap');

  @override
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  @override
  Future<void> allow(List<AlertType> types) =>
      _channel.invokeMethod<void>('allow', [for (final t in types) t.name]);

  @override
  Future<String> register() async =>
      (await _channel.invokeMethod<String>('register'))!;

  @override
  Future<void> unregister() => _channel.invokeMethod<void>('unregister');
}
