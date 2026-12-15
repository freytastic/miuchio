import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/people/security_code.dart';

const _digits = '12345 67890 12345 67890 12345 67890';

Future<void> _open(
  WidgetTester tester, {
  required TrustState state,
  VoidCallback? onVerify,
  String digits = _digits,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () => showSecurityCode(context,
            name: 'Sami',
            digits: digits,
            state: state,
            onVerify: onVerify ?? () {}),
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows all thirty digits in three rows', (tester) async {
    await _open(tester, state: TrustState.unverified);

    expect(find.bySemanticsLabel(_digits.replaceAll(' ', '')), findsOneWidget);
    expect(find.text('12345'), findsNWidgets(3));
    expect(find.text('67890'), findsNWidgets(3));
  });

  // TOFU cannot rule out a MITM who was present at first sight, so an
  // uncompared key must never be dressed up as safe
  testWidgets('unverified never claims the connection is safe or verified',
      (tester) async {
    await _open(tester, state: TrustState.unverified);

    expect(find.text('Verified'), findsNothing);
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => (t.data ?? '').toLowerCase())
        .join(' ');
    expect(
        texts, isNot(matches(RegExp(r'\b(safe|secure|encrypted|private)\b'))));
  });

  // Verification has no undo and may unblock key installs, so a reflex tap
  // while viewing substituted digits must not grant it
  testWidgets('one tap asks again before verifying', (tester) async {
    var verified = false;
    await _open(tester,
        state: TrustState.unverified, onVerify: () => verified = true);

    await tester.tap(find.text('All digits match'));
    await tester.pumpAndSettle();
    expect(verified, isFalse);
    expect(find.text('Did every digit match?'), findsOneWidget);

    await tester.tap(find.text('Yes, verify'));
    await tester.pumpAndSettle();
    expect(verified, isTrue);
  });

  testWidgets('going back or saying no match never verifies', (tester) async {
    var verified = false;
    await _open(tester,
        state: TrustState.unverified, onVerify: () => verified = true);

    await tester.tap(find.text('All digits match'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('They don’t match'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(verified, isFalse);
  });

  testWidgets('a malformed code cannot be verified', (tester) async {
    var verified = false;
    await _open(tester,
        state: TrustState.unverified,
        digits: '1234',
        onVerify: () => verified = true);

    expect(find.text('Code unavailable'), findsOneWidget);
    await tester.tap(find.text('All digits match'));
    await tester.pumpAndSettle();
    expect(find.text('Did every digit match?'), findsNothing);
    expect(verified, isFalse);
  });
}
