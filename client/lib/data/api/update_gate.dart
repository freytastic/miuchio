import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/constants.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const kMinBuildMarkerName = 'miuchio_min_build';

const _appStoreUrl = 'https://apps.apple.com/app/id6836493568';
const _playUrl =
    'https://play.google.com/store/apps/details?id=com.freytastic.miuchio';
const _githubUrl = 'https://github.com/freytastic/miuchio/releases/latest';

// Tells the server which build is asking and remembers when it refuses one
// The minimum is kept on disk so the app stays blocked offline, and an
// updated build passes it without asking
abstract class UpdateGate {
  static final ValueNotifier<bool> required = ValueNotifier(false);

  static int _build = 0;
  static String? _installer;
  static File? _marker;

  static Map<String, String> headers = const {};

  static Future<void> load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      _build = int.tryParse(info.buildNumber) ?? 0;
      _installer = info.installerStore;
      headers = {'X-Miuchio-Client': '${Platform.operatingSystem}/$_build'};
      final marker = _marker = File(p.join(
          (await getApplicationSupportDirectory()).path, kMinBuildMarkerName));
      if (await marker.exists()) {
        final min = int.tryParse(await marker.readAsString()) ?? 0;
        required.value = _build < min;
      }
    } catch (_) {
      // The server still decides on the next request
    }
  }

  static void observe(ApiError? error) {
    if (error == null || !error.isUpdateRequired) return;
    required.value = true;
    final min = error.detail['min_build'];
    if (min is int) _remember(min);
  }

  // Asked at launch and on resume. Only its answer lifts a block, since
  // deletion receipts are served to every build
  static Future<void> check({http.Client? client}) async {
    if (headers.isEmpty) return;
    final c = client ?? http.Client();
    try {
      final res = await c
          .get(Uri.parse('${AppConstants.baseURL}/client-check'),
              headers: headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 204) {
        required.value = false;
        _remember(0);
      } else {
        observe(ApiError.tryParse(res));
      }
    } catch (_) {
      // Offline proves nothing either way
    } finally {
      if (client == null) c.close();
    }
  }

  // Synchronous so a block and its lift land in order
  static void _remember(int min) {
    try {
      final marker = _marker;
      if (marker == null) return;
      if (min > 0) {
        marker.writeAsStringSync('$min', flush: true);
      } else if (marker.existsSync()) {
        marker.deleteSync();
      }
    } catch (_) {}
  }

  // The GitHub and Play builds share a signing key, but Play only updates
  // its own testers, so each install goes back to where it came from
  static String get url =>
      linkFor(isIOS: Platform.isIOS, installer: _installer);

  @visibleForTesting
  static String linkFor({required bool isIOS, String? installer}) {
    if (isIOS) return _appStoreUrl;
    return installer == 'com.android.vending' ? _playUrl : _githubUrl;
  }
}
