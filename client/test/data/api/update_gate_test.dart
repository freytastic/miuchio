import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/session_refresher.dart';
import 'package:miuchio/data/api/update_gate.dart';
import 'package:miuchio/data/storage/storage_service.dart';
import 'package:miuchio/ui/screens/update_screen.dart';

const _paths = MethodChannel('plugins.flutter.io/path_provider');

http.Response _refusal(int min) => http.Response(
    jsonEncode({
      'code': 'E_UPDATE_REQUIRED',
      'message': 'old',
      'detail': {'min_build': min},
    }),
    426);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  Future<void> launch(String build) {
    PackageInfo.setMockInitialValues(
        appName: 'Miuchio',
        packageName: 'p',
        version: '2.0.0',
        buildNumber: build,
        buildSignature: '');
    UpdateGate.required.value = false;
    return UpdateGate.load();
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('update_gate');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_paths, (_) async => dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await launch('2');
  });

  tearDown(() {
    UpdateGate.required.value = false;
    UpdateGate.headers = const {};
    dir.deleteSync(recursive: true);
  });

  test('a refused request blocks the app and keeps the session', () async {
    await StorageService().saveAuth('tok', 'tok', '2030-01-01T00:00:00Z');
    late Map<String, String> sent;
    Object? error;
    await http.runWithClient(() async {
      try {
        await ApiClient().get('/users/me');
      } catch (e) {
        error = e;
      }
    },
        () => MockClient((req) async {
              sent = req.headers;
              return _refusal(3);
            }));

    expect(sent['X-Miuchio-Client'], endsWith('/2'));
    expect((error as ApiError).isUpdateRequired, isTrue);
    expect(UpdateGate.required.value, isTrue);
    expect(await StorageService().getToken(), 'tok');
  });

  test('a refused refresh blocks without rejecting the session', () async {
    await StorageService().saveAuth('tok', 'tok', '2030-01-01T00:00:00Z');
    final outcome =
        await SessionRefresher(post: (_) async => _refusal(3)).refresh();
    expect(outcome, RefreshOutcome.unavailable);
    expect(UpdateGate.required.value, isTrue);
  });

  test('a block survives an offline relaunch and ends with the update',
      () async {
    await UpdateGate.check(client: MockClient((_) async => _refusal(3)));

    await launch('2');
    expect(UpdateGate.required.value, isTrue);
    await UpdateGate.check(
        client: MockClient((_) async => throw const SocketException('off')));
    expect(UpdateGate.required.value, isTrue);

    await launch('3');
    expect(UpdateGate.required.value, isFalse);
  });

  test('only an accepted check lifts a block', () async {
    await UpdateGate.check(client: MockClient((_) async => _refusal(3)));
    // A server from before the check exists
    await UpdateGate.check(
        client: MockClient((_) async => http.Response('', 404)));
    expect(UpdateGate.required.value, isTrue);

    await UpdateGate.check(
        client: MockClient((_) async => http.Response('', 204)));
    expect(UpdateGate.required.value, isFalse);
    await launch('2');
    expect(UpdateGate.required.value, isFalse);
  });

  test('each install updates from where it came', () {
    expect(UpdateGate.linkFor(isIOS: true), contains('apps.apple.com'));
    expect(
        UpdateGate.linkFor(isIOS: false, installer: 'com.android.vending'),
        contains('play.google.com'));
    expect(UpdateGate.linkFor(isIOS: false), contains('github.com'));
  });

  testWidgets('the cover blocks taps and keeps the app mounted',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => UpdateCover(child: child!),
      home: Scaffold(
        body: Center(
          child: TextButton(onPressed: () => taps++, child: const Text('app')),
        ),
      ),
    ));
    await tester.tap(find.text('app'));
    expect(taps, 1);

    UpdateGate.required.value = true;
    await tester.pump();
    expect(find.text('Update Miuchio'), findsOneWidget);
    await tester.tap(find.text('app'), warnIfMissed: false);
    expect(taps, 1);
    expect(tester.takeException(), isNull);

    UpdateGate.required.value = false;
    await tester.pump();
    expect(find.text('Update Miuchio'), findsNothing);
    await tester.tap(find.text('app'));
    expect(taps, 2);
  });

  testWidgets('the button stays reachable on a small phone with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    UpdateGate.required.value = true;
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 1.6,
        maxScaleFactor: 1.6,
        child: UpdateCover(child: child!),
      ),
      home: const SizedBox(),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Update Miuchio'));
    await tester.pumpAndSettle();
    expect(find.text('Update Miuchio').hitTestable(), findsOneWidget);
  });
}
