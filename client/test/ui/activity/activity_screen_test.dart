import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/ui/activity/activity_copy.dart';
import 'package:miuchio/ui/activity/activity_screen.dart';

// Widget tests use an in memory feed because sqflite needs real file I/O
class FakeFeed implements ActivityFeed {
  final List<StoredActivity> rows = [];

  void add(ActivityEvent e, {bool seen = false, bool dismissed = false}) =>
      rows.add(StoredActivity(event: e, seen: seen, dismissed: dismissed));

  @override
  Future<void> resolveVerified(SafetyNumberChanged e) async {
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].event.id == e.id) {
        rows[i] =
            StoredActivity(event: e.asVerified(), seen: true, dismissed: true);
      }
    }
  }

  @override
  Future<List<StoredActivity>> read({ActivityLane? lane}) async {
    final xs =
        lane == null ? rows : rows.where((r) => r.event.lane == lane).toList();
    return [...xs]..sort((a, b) => b.event.at.compareTo(a.event.at));
  }

  @override
  Future<void> markSeen(Iterable<String> ids) async {
    for (var i = 0; i < rows.length; i++) {
      if (ids.contains(rows[i].event.id)) {
        rows[i] = StoredActivity(
            event: rows[i].event, seen: true, dismissed: rows[i].dismissed);
      }
    }
  }

  @override
  Future<int> unseenCount(ActivityLane lane) async =>
      rows.where((r) => r.event.lane == lane && !r.seen).length;
}

void main() {
  late FakeFeed store;
  final at = DateTime.now().subtract(const Duration(hours: 2));

  final names = ActivityNames(
    memberName: (_, t) => {'noor': 'Noor', 'juno': 'Juno'}[t] ?? 'Someone',
    albumTitle: (id) => 'Birthday',
  );

  setUp(() => store = FakeFeed());

  Future<void> pump(WidgetTester tester,
      {Future<void> Function(SafetyNumberChanged)? onCompare,
      void Function(bool)? onUnread}) async {
    await tester.pumpWidget(MaterialApp(
      home: ActivityScreen(
        store: store,
        names: names,
        shelf: (_) => false,
        onCompare: onCompare,
        onUnreadChanged: onUnread,
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> toSecurity(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Security'));
    await tester.pumpAndSettle();
  }

  testWidgets('a changed code raises an alarm on the Security switch',
      (tester) async {
    store.add(
        SafetyNumberChanged(id: 't', albumId: 'a', at: at, peerToken: 'noor'));
    await pump(tester);

    expect(find.byKey(const ValueKey('security-alarm')), findsOneWidget);
    await toSecurity(tester);
    expect(find.text("Noor's security code changed"), findsOneWidget);
    expect(find.text('Compare codes'), findsOneWidget);
  });

  testWidgets('comparing without a match leaves the alarm up', (tester) async {
    store.add(
        SafetyNumberChanged(id: 't', albumId: 'a', at: at, peerToken: 'noor'));
    await pump(tester, onCompare: (_) async {});
    await toSecurity(tester);

    await tester.tap(find.text('Compare codes'));
    await tester.pumpAndSettle();

    expect(find.text('Compare codes'), findsOneWidget);
  });

  testWidgets('a match during Compare turns the alarm into a settled row',
      (tester) async {
    final e =
        SafetyNumberChanged(id: 't', albumId: 'a', at: at, peerToken: 'noor');
    store.add(e);
    // What the code sheet does once every digit matched
    await pump(tester, onCompare: (_) async {
      store.rows[0] =
          StoredActivity(event: e.asVerified(), seen: true, dismissed: true);
    });
    await toSecurity(tester);

    await tester.tap(find.text('Compare codes'));
    await tester.pumpAndSettle();

    expect(find.text('Compare codes'), findsNothing);
    expect(find.byKey(const ValueKey('security-alarm')), findsNothing);
    expect(find.textContaining('matched'), findsOneWidget);
  });

  testWidgets('one row per album gathers what happened there', (tester) async {
    store.add(PhotosAdded(
        id: 'p', albumId: 'a', at: at, count: 2, uploaderToken: 'noor'));
    store.add(MemberJoined(
        id: 'j',
        albumId: 'a',
        at: at.subtract(const Duration(minutes: 1)),
        memberToken: 'juno'));
    await pump(tester);

    expect(find.text('Noor added 2 photos · Juno joined'), findsOneWidget);
  });

  testWidgets('only the pane on screen marks what it shows as read',
      (tester) async {
    store.add(
        SafetyNumberChanged(id: 't', albumId: 'a', at: at, peerToken: 'noor'));
    store.add(PhotosAdded(
        id: 'p', albumId: 'a', at: at, count: 1, uploaderToken: 'noor'));
    final unread = <bool>[];
    await pump(tester, onUnread: unread.add);
    await tester.pump(const Duration(seconds: 1));

    expect(store.rows.firstWhere((r) => r.event.id == 'p').seen, isTrue);
    expect(store.rows.firstWhere((r) => r.event.id == 't').seen, isFalse);
    expect(unread.last, isTrue);

    await toSecurity(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(store.rows.every((r) => r.seen), isTrue);
    expect(unread.last, isFalse);
  });
}
