import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/native/alert_phone.dart';
import 'package:miuchio/data/storage/alert_choices.dart';
import 'package:miuchio/domain/alerts/alerts.dart';
import 'package:miuchio/ui/settings/alerts_page.dart';
import 'package:miuchio/ui/settings/settings_copy.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server implements AlertServer {
  bool offline = false;
  List<AlertType>? holds;

  @override
  Future<void> register(String address, List<AlertType> types) async {
    if (offline) throw StateError('offline');
    holds = types;
  }

  @override
  Future<void> unregister() async => holds = null;
}

void main() {
  late _Server server;
  var supported = true;
  var permitted = true;

  Future<void> open(WidgetTester tester) async {
    server = _Server();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('miuchio/push'),
      (call) async => switch (call.method) {
        'supported' => supported,
        'permitted' || 'ask' => permitted,
        'register' => 'addr',
        _ => null,
      },
    );
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final alerts = Alerts(
      phone: const NativeAlertPhone(),
      server: server,
      choices: AlertChoicesPrefs(await SharedPreferences.getInstance()),
    );
    await tester.pumpWidget(Provider<Alerts>.value(
      value: alerts,
      child: const MaterialApp(home: AlertsPage()),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() => supported = permitted = true);

  testWidgets('turns on, then each row sets its own type', (tester) async {
    await open(tester);
    expect(find.text(SettingsCopy.alertMeAbout), findsNothing);

    await tester.tap(find.text(SettingsCopy.allowAlerts));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoSwitch), findsNWidgets(6));

    await tester.tap(find.text(SettingsCopy.alert(AlertType.members).title));
    await tester.tap(find.text(SettingsCopy.alert(AlertType.photos).title));
    await tester.pumpAndSettle();
    expect(server.holds, contains(AlertType.members));
    expect(server.holds, isNot(contains(AlertType.photos)));
  });

  testWidgets('says so when it could not be saved', (tester) async {
    await open(tester);
    server.offline = true;
    await tester.tap(find.text(SettingsCopy.allowAlerts));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(SettingsCopy.saveFailed), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text(SettingsCopy.alertMeAbout), findsNothing);
  });

  testWidgets('explains a refusal and a phone without the service',
      (tester) async {
    permitted = false;
    await open(tester);
    await tester.tap(find.text(SettingsCopy.allowAlerts));
    await tester.pumpAndSettle();
    expect(find.text(SettingsCopy.openSettings), findsOneWidget);

    supported = false;
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text(SettingsCopy.alertsUnavailable), findsOneWidget);
    expect(
        tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).onChanged,
        isNull);
  });
}
