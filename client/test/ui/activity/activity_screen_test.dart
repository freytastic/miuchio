import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/activity/activity_copy.dart';
import 'package:miuchio/ui/activity/activity_row.dart';
import 'package:miuchio/ui/activity/activity_screen.dart';
import 'package:miuchio/ui/album/talk_copy.dart';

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

final _photo = MediaRecord(
  id: 'm',
  albumId: 'a',
  uploaderToken: 'me',
  wrapNonce: Uint8List(12),
  wrapTagCT: Uint8List(48),
  epochTag: 0,
  blobSize: 1,
  blobSha256: Uint8List(32),
  mediaType: 'photo',
  mimeType: null,
  createdAt: DateTime.utc(2026),
  uploadId: 'u',
);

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

  testWidgets('nothing is called empty while more may still arrive',
      (tester) async {
    final arriving = Completer<void>();
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    await tester.pumpWidget(MaterialApp(
      home: ActivityScreen(
        store: store,
        names: names,
        shelf: (_) => false,
        catchUp: () => arriving.future,
        changes: changes.stream,
      ),
    ));
    await tester.pumpAndSettle();
    changes.add(null);
    await tester.pumpAndSettle();
    expect(find.text(ActivityCopy.empty), findsNothing);

    arriving.complete();
    await tester.pumpAndSettle();
    expect(find.text(ActivityCopy.empty), findsWidgets);
  });

  testWidgets('a quoted comment leaves the screen with the app',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: ActivityQuote(load: () async => 'only for us')));
    await tester.pumpAndSettle();
    expect(find.textContaining('only for us'), findsOneWidget);

    final binding = tester.binding;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    binding.scheduleForcedFrame();
    await tester.pump();
    expect(find.textContaining('only for us'), findsNothing);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('only for us'), findsOneWidget);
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

  testWidgets('one person adding photos all day is one row, others keep theirs',
      (tester) async {
    PhotosAdded photos(String id, String who, int count, int minutes) =>
        PhotosAdded(
            id: id,
            albumId: 'a',
            at: at.subtract(Duration(minutes: minutes)),
            count: count,
            uploaderToken: who);
    store
      ..add(photos('p1', 'noor', 2, 0))
      ..add(photos('p2', 'juno', 1, 1))
      ..add(photos('p3', 'noor', 5, 2))
      ..add(MemberJoined(
          id: 'j',
          albumId: 'a',
          at: at.subtract(const Duration(minutes: 3)),
          memberToken: 'juno'));
    await pump(tester);

    expect(find.text('Noor added 7 photos in Birthday'), findsOneWidget);
    expect(find.text('Juno added a photo in Birthday'), findsOneWidget);
    expect(find.text('Juno joined Birthday'), findsOneWidget);
  });

  testWidgets('a row says the time only when the other phone gave it',
      (tester) async {
    final when = DateTime.now();
    store
      ..add(MemberJoined(
          id: 'j', albumId: 'a', at: when, memberToken: 'juno', exact: true))
      ..add(MemberLeft(id: 'l', albumId: 'a', at: when, memberToken: 'noor'));
    await pump(tester);

    final clock = TalkCopy.clock(
        tester.element(find.byType(ActivityScreen)), when);
    expect(find.text('Juno joined Birthday ${clock.replaceAll(' ', '\u00A0')}'),
        findsOneWidget);
    expect(find.text('Noor left Birthday'), findsOneWidget);
  });

  testWidgets('an unopened album says who invited you and nothing else',
      (tester) async {
    store
      ..add(PhotosAdded(
          id: 'p', albumId: 'a', at: at, count: 2, uploaderToken: 'noor'))
      ..add(InvitedToAlbum(
          id: 'i', albumId: 'a', at: at.subtract(const Duration(minutes: 1))));
    await tester.pumpWidget(MaterialApp(
      home: ActivityScreen(
        store: store,
        names: ActivityNames(
          memberName: names.memberName,
          albumTitle: names.albumTitle,
          inviter: (_) => (token: 'noor', name: 'Noor'),
        ),
        shelf: (_) => true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Noor invited you to Birthday'), findsOneWidget);
    expect(find.text(ActivityCopy.review), findsWidgets);
    expect(find.textContaining('photos'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(store.rows.firstWhere((r) => r.event.id == 'p').seen, isFalse);
    expect(store.rows.firstWhere((r) => r.event.id == 'i').seen, isTrue);
  });

  testWidgets('hearts on one photo share a row, and a note gets its own',
      (tester) async {
    PhotoHearted heart(String id, String who) => PhotoHearted(
        interactionId: id,
        albumId: 'a',
        at: at,
        seq: int.parse(id),
        author: who,
        record: _photo);
    for (final (id, who) in [('1', 'noor'), ('2', 'old'), ('3', 'gone')]) {
      store.add(heart(id, who));
    }
    final opened = <String>[];
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    await tester.pumpWidget(MaterialApp(
      home: ActivityScreen(
        store: store,
        names: ActivityNames(
          memberName: names.memberName,
          albumTitle: names.albumTitle,
          author: (e) => e.author == 'noor'
              ? 'Noor'
              : e.author == 'juno'
                  ? 'Juno'
                  : TalkCopy.formerMember,
        ),
        shelf: (_) => false,
        quote: (_) async => 'what a day',
        changes: changes.stream,
        onOpenTalk: (e) => opened.add(e.interactionId),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Noor and 2 former members hearted your photo'),
        findsOneWidget);
    store.add(PhotoCommented(
        interactionId: '4',
        albumId: 'a',
        at: at,
        seq: 4,
        author: 'juno',
        record: _photo,
        onMine: true));
    changes.add(null);
    await tester.pumpAndSettle();

    expect(find.textContaining('hearted your photo'), findsOneWidget);
    expect(find.text('what a day'), findsOneWidget);
    await tester.tap(find.textContaining('Juno left a note on your photo'));
    expect(opened, ['4']);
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
