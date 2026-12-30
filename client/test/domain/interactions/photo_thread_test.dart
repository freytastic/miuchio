import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/e2ee/media_record.dart';

import '_harness.dart';

void main() {
  setUpAll(prepare);

  late World w;
  late MediaRecord listed;
  setUp(() async {
    w = await World.open();
    listed = photo(1, by: w.me);
  });
  tearDown(() => w.dispose());

  PhotoThread open(MediaRecord record,
          {Future<MediaRecord?> Function(MediaRecord r)? complete}) =>
      PhotoThread(
        record: record,
        sync: w.sync,
        sender: w.sender,
        reader: w.reader,
        scopeOf: (_) => w.scope,
        complete: complete ?? (_) async => null,
        albumCreatedAt: start.subtract(const Duration(days: 1)),
        now: () => w.now,
      );

  test('nothing shows while the app is away, and it is back without a network',
      () async {
    await w.post(w.ann, listed, text: 'hi');
    final thread = open(listed);
    await until(() async => thread.comments.length == 1);

    thread.conceal();
    await w.post(w.ann, listed, text: 'while away');
    await w.sync.catchUp(album);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(thread.comments, isEmpty);

    w.server.onPage = () async => throw http.ClientException('gone');
    await thread.reveal();
    expect(thread.comments, hasLength(2));
    expect((thread.offline, thread.failed), (true, false));

    w.server.onPage = null;
    await thread.refresh();
    expect((thread.offline, thread.current), (false, true));
    thread.dispose();
  });

  test('a photo not listed yet works once a listing names it', () async {
    final uploaded = MediaRecord.fromJson(listed.toJson()..remove('upload_id'));
    expect(uploaded.uploadId, isNull);
    MediaRecord? known;
    final thread = open(uploaded, complete: (_) async => known);
    await until(() async => w.sync.isCurrent(album));
    expect(thread.canAct, isFalse);

    known = listed;
    await w.post(w.ann, listed);
    await w.sync.catchUp(album);
    await until(() async => thread.hearts.length == 1);
    expect(thread.canAct, isTrue);
    thread.dispose();
  });

  test('listeners hear about changes, not about every look', () async {
    await w.post(w.ann, listed, text: 'hi');
    final thread = open(listed);
    await until(() async => thread.comments.length == 1 && thread.current);
    var told = 0;
    thread.addListener(() => told++);

    await thread.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(told, 0);

    await w.post(w.ann, listed, text: 'again');
    await thread.refresh();
    await until(() async => thread.comments.length == 2);
    expect(told, greaterThan(0));
    thread.dispose();
  });

  test('a refusal is passed on even when nothing else changed', () async {
    final thread = open(listed);
    await until(() async => thread.canAct && thread.current);
    final said = <String>[];
    thread.addListener(() {
      if (thread.takeReturned() case final back?) said.add(back.$1);
      if (thread.takeHeartRefusal() != null) said.add('heart');
    });

    w.server.answers.add(refusal('E_UPLOAD_CHANGED'));
    await thread.send('hello');
    await until(() async => said.contains('hello'));
    expect(thread.commentSending, isFalse);

    w.server.answers.add(refusal('E_UPLOAD_CHANGED'));
    thread.toggleHeart();
    await until(() async => said.contains('heart'));
    expect(thread.hearted, isFalse);
    thread.dispose();
  });
}
