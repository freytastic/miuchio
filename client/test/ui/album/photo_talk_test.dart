import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/domain/interactions/interaction_time.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/album/comments_panel.dart';
import 'package:miuchio/ui/album/peek_dock.dart';
import 'package:miuchio/ui/album/photo_peek.dart';
import 'package:miuchio/ui/album/photo_talk.dart';
import 'package:miuchio/ui/album/talk_copy.dart';
import 'package:miuchio/ui/screens/photo_viewer_screen.dart';

MediaRecord _shot(String id) => MediaRecord(
      id: id,
      albumId: 'a',
      uploaderToken: 'ann',
      wrapNonce: Uint8List(12),
      wrapTagCT: Uint8List(48),
      epochTag: 0,
      blobSize: 1,
      blobSha256: Uint8List(32),
      mediaType: 'photo',
      mimeType: null,
      createdAt: DateTime.utc(2026),
      uploadId: 'u$id',
    );

final _record = _shot('m');

final _time = InteractionTime.of(
    sentAt: DateTime.utc(2026, 12, 29).millisecondsSinceEpoch ~/ 1000,
    seenAt: DateTime.utc(2026, 12, 29),
    albumCreatedAt: DateTime.utc(2026));

ThreadItem _item(String id, String author, {String text = ''}) => ThreadItem(
    ids: [id],
    seq: 1,
    author: author,
    text: text,
    mine: author == 'me',
    time: _time);

class _Thread extends ChangeNotifier implements PhotoThread {
  @override
  List<ThreadItem> hearts = [];
  @override
  List<ThreadItem> comments = [];
  @override
  List<String> damaged = [];
  @override
  int unverified = 0;
  @override
  int waiting = 0;
  @override
  bool hearted = false;
  @override
  bool heartSending = false;
  @override
  bool current = true;
  @override
  bool incomplete = false;
  @override
  bool offline = false;
  @override
  bool failed = false;
  @override
  bool closed = false;
  @override
  bool canAct = true;
  @override
  bool commentSending = false;
  @override
  MediaRecord get record => _record;

  final sent = <String>[];
  final removed = <(List<String>, bool)>[];
  final removedAllBy = <String>[];
  (String, RefusalReason)? returned;
  RefusalReason? refusal;

  void moved() => notifyListeners();

  @override
  void Function()? onDispose;
  @override
  void dispose() {
    onDispose?.call();
    super.dispose();
  }

  void Function()? onRefresh;
  @override
  Future<void> refresh() async => onRefresh?.call();
  @override
  void toggleHeart() {
    hearted = !hearted;
    hearts = [if (hearted) _item('h', 'me')];
    moved();
  }

  @override
  Future<void> send(String text) async => sent.add(text);
  @override
  Future<void> remove(List<String> ids, {required bool asOwner}) async =>
      removed.add((ids, asOwner));
  @override
  Future<void> removeAllBy(String id) async => removedAllBy.add(id);
  @override
  (String, RefusalReason)? takeReturned() {
    final r = returned;
    returned = null;
    return r;
  }

  @override
  RefusalReason? takeHeartRefusal() {
    final r = refusal;
    refusal = null;
    return r;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _NoCache implements MediaCacheManager {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Interactions implements Interactions {
  final _Thread? first;
  final open = <String>[];
  _Interactions([this.first]);

  @override
  PhotoThread thread(MediaRecord record) {
    open.add(record.id);
    final thread = first ?? _Thread();
    return thread..onDispose = () => open.remove(record.id);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late _Thread thread;
  setUp(() => thread = _Thread());

  PhotoTalk talkOf({bool owner = false, Set<String> left = const {}}) =>
      PhotoTalk(
        interactions: _Interactions(thread),
        albumTitle: 'Picnic',
        isOwner: () => owner,
        hasLeft: (i) => left.contains(i.author),
        knownName: (i) => left.contains(i.author) ? null : i.author,
        nameOf: (i) => i.mine
            ? 'You'
            : left.contains(i.author)
                ? TalkCopy.formerMember
                : i.author,
        faceOf: (_, size) => SizedBox.square(dimension: size),
        myFace: (size) => SizedBox.square(dimension: size),
      );

  Future<void> pump(WidgetTester tester,
      {bool shown = true,
      bool owner = false,
      Set<String> left = const {}}) async {
    final talk = talkOf(owner: owner, left: left);
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => PhotoTalkRow(
              thread: thread,
              shown: shown,
              talk: talk,
              onNotes: () =>
                  commentsSheet(context, thread: thread, talk: talk).show(),
              onLift: () =>
                  commentsSheet(context, thread: thread, talk: talk)..lift(),
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> openComments(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('photo-comments')));
    await tester.pumpAndSettle();
  }

  testWidgets('a heart waits for the photo and says when it was refused',
      (tester) async {
    await pump(tester, shown: false);
    await tester.tap(find.byKey(const Key('photo-heart')));
    expect(thread.hearted, isFalse);

    await pump(tester);
    await tester.tap(find.byKey(const Key('photo-heart')));
    await tester.pumpAndSettle();
    expect(thread.hearted, isTrue);
    expect(find.text('1'), findsOneWidget);

    thread
      ..refusal = RefusalReason.paused
      ..moved();
    await tester.pump();
    expect(find.text(TalkCopy.refused(RefusalReason.paused)), findsOneWidget);
  });

  testWidgets('a comment over the limit is kept whole and cannot be sent',
      (tester) async {
    await pump(tester);
    await openComments(tester);
    expect(find.text(TalkCopy.empty), findsOneWidget);

    final field = find.byKey(const Key('comment-field'));
    final send = find.byKey(const Key('comment-send'));
    final most = 'é' * 450;
    await tester.enterText(field, most);
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.left(0)), findsOneWidget);
    await tester.enterText(field, '$most\u00e9');
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<TextField>(field).controller!.text, most);

    await tester.enterText(field, '   \n ');
    await tester.pumpAndSettle();
    expect(send, findsNothing);

    await tester.enterText(field, ' two\r\nlines \u{1F389} ');
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(thread.sent, ['two\nlines \u{1F389}']);

    thread
      ..returned = ('two\nlines', RefusalReason.photoChanged)
      ..moved();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'two\nlines');
    expect(find.text(TalkCopy.refused(RefusalReason.photoChanged)),
        findsOneWidget);

    // Joined to what was typed since, it may no longer fit
    await tester.enterText(field, most);
    thread
      ..returned = ('é', RefusalReason.photoChanged)
      ..moved();
    await tester.pumpAndSettle();
    expect(find.text('3 too many'), findsOneWidget);
    await tester.tap(send);
    expect(thread.sent, hasLength(1));
    await tester.enterText(field, 'é\n${'é' * 449}');
    await tester.pumpAndSettle();
    expect(find.text('1 too many'), findsOneWidget);
  });

  testWidgets('only the author or the owner is offered delete', (tester) async {
    thread
      ..comments = [
        _item('1', 'me', text: 'mine'),
        _item('2', 'Ann', text: 'hers'),
      ]
      ..damaged = ['3'];
    await pump(tester);
    await openComments(tester);
    expect(find.text(TalkCopy.unopened), findsOneWidget);
    expect(find.text(TalkCopy.unavailableItem), findsNothing);
    // Laid out for one of the two, and out of reach until it is picked
    expect(find.text(TalkCopy.delete), findsOneWidget);
    expect(find.text(TalkCopy.delete).hitTestable(), findsNothing);

    await tester.tap(find.text('mine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TalkCopy.delete));
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.deleteNoteTitle), findsOneWidget);
    await tester.tap(find.text(TalkCopy.keepNote));
    await tester.pumpAndSettle();
    expect(thread.removed, isEmpty);

    await tester.tap(find.text('mine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TalkCopy.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('talk-delete-confirm')));
    await tester.pumpAndSettle();
    expect(thread.removed.single.$1, ['1']);
    expect(thread.removed.single.$2, isFalse);
  });

  testWidgets(
      'the owner removes one item, or everything a departed person left',
      (tester) async {
    thread
      ..comments = [_item('2', 'Ann', text: 'hers')]
      ..damaged = ['3'];
    await pump(tester, owner: true, left: {'Ann'});
    await openComments(tester);
    expect(find.text(TalkCopy.formerMember), findsOneWidget);

    expect(find.text(TalkCopy.remove).hitTestable(), findsNothing);
    await tester.tap(find.byKey(const Key('notes-manage')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TalkCopy.remove).last);
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.deleteItemBody), findsOneWidget);
    await tester.tap(find.byKey(const Key('talk-delete-confirm')));
    await tester.pumpAndSettle();
    expect(thread.removed.single.$1, ['3']);
    expect(thread.removed.single.$2, isTrue);

    await tester.tap(find.text(TalkCopy.remove).first);
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.removeNoteTitle(null)), findsOneWidget);
    await tester.tap(find.byKey(const Key('talk-delete-also')));
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.deleteAllBody('Picnic')), findsOneWidget);
    expect(thread.removedAllBy, isEmpty);
    await tester.tap(find.byKey(const Key('talk-delete-all-confirm')));
    await tester.pumpAndSettle();
    expect(thread.removedAllBy, ['2']);
  });

  testWidgets('the owner removes a heart only after being asked',
      (tester) async {
    thread.hearts = [_item('1', 'Ann'), _item('2', 'me')];
    await pump(tester, owner: true);
    await tester.tap(find.byKey(const Key('photo-heart-count')));
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.remove), findsNothing);

    await tester.tap(find.byKey(const Key('hearts-manage')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TalkCopy.remove));
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.removeHeartTitle('Ann')), findsOneWidget);
    expect(thread.removed, isEmpty);
    await tester.tap(find.byKey(const Key('heart-remove-confirm')));
    await tester.pumpAndSettle();
    expect(thread.removed.single.$1, ['1']);
    expect(thread.removed.single.$2, isTrue);
  });

  testWidgets('hiding the list takes every comment off the screen at once',
      (tester) async {
    thread.comments = [_item('1', 'Ann', text: 'hers')];
    await pump(tester);
    await openComments(tester);
    thread
      ..comments = []
      ..current = false
      ..moved();
    await tester.pump();
    expect(find.text('hers'), findsNothing);
  });

  testWidgets('offline shows what is held and sends nothing', (tester) async {
    thread
      ..offline = true
      ..comments = [_item('1', 'me', text: 'mine')];
    await pump(tester);
    await tester.tap(find.byKey(const Key('photo-heart')));
    await tester.pump();
    expect(thread.hearted, isFalse);
    await openComments(tester);
    expect(find.text('mine'), findsOneWidget);
    expect(find.text(TalkCopy.delete), findsNothing);
    await tester.enterText(find.byKey(const Key('comment-field')), 'later');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('comment-send')));
    expect(thread.sent, isEmpty);
  });

  testWidgets('a heart asks again before it calls the phone offline',
      (tester) async {
    thread
      ..offline = true
      ..onRefresh = () => thread.offline = false;
    await pump(tester);
    await tester.tap(find.byKey(const Key('photo-heart')));
    await tester.pumpAndSettle();
    expect(thread.hearted, isTrue);
    expect(find.text(TalkCopy.offline), findsNothing);
  });

  testWidgets('holding the photo brings up its notes in place of the controls',
      (tester) async {
    thread.comments = [_item('1', 'Ann', text: 'hers')];
    await tester.pumpWidget(MaterialApp(
      home: PhotoViewerScreen(
        records: [_record],
        initialIndex: 0,
        albumTitle: 'Picnic',
        talk: talkOf(),
        cache: _NoCache(),
        nameOf: (_) => 'Ann',
        faceOf: (_, size) => SizedBox.square(dimension: size),
        isMine: (_) => false,
        actionFor: (_) => PhotoAction.none,
        onDelete: (_) async => true,
        imageBuilder: (_, __) => const ColoredBox(color: Colors.grey),
      ),
    ));
    await tester.pumpAndSettle();
    double chrome() => tester
        .widget<FadeTransition>(find
            .ancestor(
                of: find.byKey(const Key('photo-viewer-chrome')),
                matching: find.byType(FadeTransition))
            .first)
        .opacity
        .value;
    expect(find.text(TalkCopy.noteCount(1)), findsOneWidget);
    expect(chrome(), 1);

    await tester.longPress(find.byKey(const Key('photo-viewer-pages')));
    await tester.pumpAndSettle();
    expect(find.text('hers'), findsOneWidget);
    expect(chrome(), 0);

    // Its head pulls it down
    await tester.drag(
        find.textContaining(TalkCopy.notesTitle).last, const Offset(0, 250));
    await tester.pumpAndSettle();
    expect(find.text('hers'), findsNothing);
    expect(chrome(), 1);
  });

  group('a finger', () {
    final title = find.textContaining(TalkCopy.notesTitle);
    final field = find.byKey(const Key('comment-field'));

    // Past the slop and laid out, so every pixel from here on counts
    Future<TestGesture> lift(WidgetTester tester) async {
      await pump(tester);
      final finger = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('photo-comments'))));
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, -15));
        await tester.pump(const Duration(milliseconds: 8));
      }
      return finger;
    }

    testWidgets('lifts the notes with it and lets go of them open',
        (tester) async {
      final finger = await lift(tester);
      final at = tester.getTopLeft(field).dy;
      await finger.moveBy(const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 8));
      expect(tester.getTopLeft(field).dy, closeTo(at - 100, 0.5));

      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(field).dy, lessThan(900));

      // It is a route of its own by now
      await tester.enterText(field, 'hi');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(title, findsOneWidget);
    });

    testWidgets('that brings them back down leaves nothing behind',
        (tester) async {
      final finger = await lift(tester);
      await finger.moveBy(const Offset(0, 100));
      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await openComments(tester);
      expect(field, findsOneWidget);
    });

    testWidgets('loses them to the back button', (tester) async {
      final finger = await lift(tester);
      await tester.binding.handlePopRoute();
      await finger.moveBy(const Offset(0, -50));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.byKey(const Key('photo-comments')), findsOneWidget);
    });

    testWidgets('loses them when the album goes away', (tester) async {
      final finger = await lift(tester);
      thread
        ..closed = true
        ..moved();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await finger.up();
    });

    testWidgets('pulls the open notes down as far as it goes', (tester) async {
      await pump(tester);
      await openComments(tester);
      final finger = await tester.startGesture(tester.getCenter(title.last));
      await finger.moveBy(const Offset(0, 30));
      await tester.pump();
      final at = tester.getTopLeft(field).dy;
      await finger.moveBy(const Offset(0, 60));
      await tester.pump();
      expect(tester.getTopLeft(field).dy, closeTo(at + 60, 0.5));
      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);

      await tester.fling(title.last, const Offset(0, 60), 1200);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
    });
  });

  testWidgets('the notes open on the newest one', (tester) async {
    thread.comments = [
      for (var i = 0; i < 40; i++) _item('$i', 'Ann', text: 'note $i\n' * (i % 3 + 1)),
    ];
    await pump(tester);
    await tester.tap(find.byKey(const Key('photo-comments')));
    await tester.pump();
    expect(find.textContaining('note 39'), findsOneWidget);
    expect(find.textContaining('note 0\n'), findsNothing);
    final list = tester
        .state<ScrollableState>(find.descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable)))
        .position;
    expect(list.pixels, closeTo(list.maxScrollExtent, 0.5));
    await tester.pumpAndSettle();
    expect(list.pixels, closeTo(list.maxScrollExtent, 0.5));
  });

  testWidgets('the peek hearts the photo and says when it was refused',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: PhotoPeek(
        record: _record,
        uploaderName: 'Ann',
        action: PhotoAction.none,
        onDelete: () async {},
        albumTitle: 'Picnic',
        talk: talkOf(),
        onOpen: (_) {},
        onAsk: () async => false,
        aspectRatio: 1,
        previewBuilder: (_) => const ColoredBox(color: Colors.grey),
        fullImageBuilder: (_, __, ___, ____) => const SizedBox(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-peek-heart')));
    await tester.pumpAndSettle();
    expect(thread.hearted, isTrue);
    expect(find.text(TalkCopy.heartCount(1)), findsOneWidget);

    thread
      ..refusal = RefusalReason.paused
      ..moved();
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.refused(RefusalReason.paused)), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text(TalkCopy.refused(RefusalReason.paused)), findsNothing);
  });

  test('only the photos near the one on screen are kept open', () {
    MediaRecord at(int i) => _shot('$i');
    final talks = _Interactions();
    final threads = TalkThreads(talks);
    threads.keep([at(0), at(1)]);
    final kept = threads.of(at(1));
    threads.keep([at(1), at(2), at(3)]);
    expect(threads.of(at(1)), same(kept));
    expect(talks.open, ['1', '2', '3']);
    threads.dispose();
    expect(talks.open, isEmpty);
  });

  test('people who left are counted, not repeated', () {
    const f = TalkCopy.formerMember;
    expect(TalkCopy.together(['A']), 'A');
    expect(TalkCopy.together(['A', 'B']), 'A and B');
    expect(TalkCopy.together(['A', 'B', 'C']), 'A, B and 1 other');
    expect(TalkCopy.together(['A', f, 'B', f]), 'A, B and 2 others');
    expect(TalkCopy.together([f, 'A', f]), 'A and 2 former members');
    expect(TalkCopy.together([f, f]), '2 former members');
  });

  test('text that could reorder or hide itself is shown plain', () {
    expect(plainText('a\u202Eb\u2066c\u0007\nd'), 'abc\nd');
    expect(directionOf('שלום'), TextDirection.rtl);
    expect(directionOf('1. hello'), TextDirection.ltr);
  });
}
