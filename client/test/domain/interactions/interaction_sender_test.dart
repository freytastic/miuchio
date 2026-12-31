import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/domain/interactions/interaction_sender.dart';
import 'package:miuchio/e2ee/interaction_format.dart';

import '_harness.dart';

void main() {
  setUpAll(prepare);

  late World w;
  late InteractionTarget target;
  late String upload;
  setUp(() async {
    w = await World.open();
    final p = photo(1, by: w.ann);
    target = InteractionTarget.of(p)!;
    upload = p.uploadId!;
    await w.sync.catchUp(album);
  });
  tearDown(() => w.dispose());

  Future<void> quiet() => until(() async =>
      w.sender.commentOn(upload) == null &&
      w.sender.heartWanted(upload) == null);

  test('a lost answer repeats the exact request and stores one comment',
      () async {
    w.server.answers.addAll([
      const LostAnswer(),
      refusal('E_INTERNAL', 502),
    ]);
    await w.sender.comment(w.scope!, target, 'once');
    await quiet();
    expect(w.server.requests, hasLength(3));
    expect(w.server.requests.toSet().map((r) => r.toString()).toSet(),
        hasLength(1));
    expect(w.server.live, hasLength(1));
    expect(await w.store.pending(), isEmpty);
    expect(w.sender.takeReturned(upload), isNull);
  });

  test('a comment left unanswered is asked for again after a restart',
      () async {
    w.server.answers.addAll(
        [const LostAnswer(), ...List.filled(200, Exception('offline'))]);
    await w.sender.comment(w.scope!, target, 'still one');
    await until(() async => w.sender.isUncertain(
        w.server.requests.isEmpty ? '' : w.server.live.keys.single));
    await w.close();
    w.server.answers.clear();
    await w.restart();
    await w.sync.catchUp(album);
    await w.sender.restore();
    await quiet();
    expect(w.server.live, hasLength(1));
    expect(await w.store.pending(), isEmpty);
  });

  test('a key change seals the same comment again under the new key', () async {
    w.server.answers.add(refusal('E_EPOCH_PENDING_ROTATION'));
    w.refreshKeys = () => w.keys.install(target.albumId, 1, bytes(0xA1));
    await w.sender.comment(w.scope!, target, 'after the change');
    await quiet();
    final [first, second] = w.server.requests;
    expect(second['interaction_id'], first['interaction_id']);
    expect(second['base'], first['base']);
    expect([first['epoch'], second['epoch']], [0, 1]);
    expect(second['payload'], isNot(first['payload']));
  });

  test('a refused comment comes back as the draft it was', () async {
    w.server.answers.add(refusal('E_UPLOAD_CHANGED'));
    await w.sender.comment(w.scope!, target, 'two\nlines');
    await quiet();
    expect(w.sender.takeReturned(upload),
        ('two\nlines', RefusalReason.photoChanged));
    expect(w.sender.takeReturned(upload), isNull);
    expect(await w.store.pending(), isEmpty);
  });

  test('a full budget says how long to wait', () async {
    for (final (seconds, reason) in [
      (60, RefusalReason.tooFast),
      (3600, RefusalReason.hourFull),
      (86400, RefusalReason.dayFull),
      (null, RefusalReason.tooFast),
    ]) {
      w.server.answers.add(ApiError(
          code: 'E_RATE_LIMITED',
          message: '',
          httpStatus: 429,
          detail: {if (seconds != null) 'window_seconds': seconds}));
      await w.sender.comment(w.scope!, target, 'hi');
      await quiet();
      expect(w.sender.takeReturned(upload), ('hi', reason));
    }
  });

  test('after a day only the album can say whether it was sent', () async {
    w.server.answers.add(const LostAnswer());
    await w.sender.comment(w.scope!, target, 'landed');
    await until(() async => w.server.live.isNotEmpty);
    await w.close();
    w.now = start.add(const Duration(hours: 25));
    await w.restart();
    await w.sender.restore();
    await quiet();
    expect(w.server.requests, hasLength(1));
    expect(w.sender.takeReturned(upload), isNull);

    w.server.answers.add(Exception('never arrived'));
    await w.sender.comment(w.scope!, target, 'lost');
    await until(() async => w.server.requests.length == 2);
    await w.close();
    w.now = w.now.add(const Duration(hours: 25));
    await w.restart();
    await w.sender.restore();
    await quiet();
    expect(w.sender.takeReturned(upload), ('lost', RefusalReason.unresolved));
  });

  test('taps on the heart settle on the last one, with one heart at most',
      () async {
    w.server.answers.add(const LostAnswer());
    w.sender.setHeart(w.scope!, target, true);
    await until(() async => w.server.requests.isNotEmpty);
    w.sender.setHeart(w.scope!, target, false);
    await quiet();
    expect(w.server.live, isEmpty);

    w.sender.setHeart(w.scope!, target, true);
    w.sender.setHeart(w.scope!, target, false);
    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.live, hasLength(1));

    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.live, hasLength(1));
  });

  test('a heart somebody removed comes back only with another tap', () async {
    // Removed between being stored and the next look at the album
    w.server.onStored = () async {
      w.server.onStored = null;
      await w.remove(w.server.live.keys.single);
    };
    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.requests, hasLength(1));
    expect(w.server.live, isEmpty);

    // The server itself says it was removed
    w.server.answers.add(refusal('E_INTERACTION_DELETED'));
    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.requests, hasLength(2));

    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.live, hasLength(1));
    expect(await w.store.pending(), isEmpty);
  });

  test('an own heart that cannot be opened yet is not doubled', () async {
    await w.keys.install(target.albumId, 4, bytes(0xB0));
    await w.post(w.me, photo(1, by: w.ann), epoch: 4);
    await w.sync.catchUp(album);
    await w.keys.deleteAlbumMKs(target.albumId);
    await w.keys.install(target.albumId, 0, bytes(0xA0));
    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    expect(w.server.requests, isEmpty);
    expect(w.sender.takeHeartRefusal(upload), RefusalReason.updatingKeys);
  });

  test('a heart taken back during a key change stays taken back', () async {
    w.server.answers.add(refusal('E_EPOCH_PENDING_ROTATION'));
    var offline = true;
    w.server.onDelete = () async {
      if (offline) throw http.ClientException('offline');
    };
    final asked = Completer<void>();
    final gate = Completer<void>();
    w.refreshKeys = () async {
      asked.complete();
      await gate.future;
      await w.keys.install(target.albumId, 1, bytes(0xA1));
    };
    w.sender.setHeart(w.scope!, target, true);
    await asked.future;
    w.sender.setHeart(w.scope!, target, false);
    gate.complete();
    await until(() async => (await w.store.pending()).single.epoch == 1);
    expect((await w.store.pending()).single.withdrawn, isTrue);
    offline = false;
    await quiet();
    expect(w.server.requests, hasLength(1));
    expect(await w.store.pending(), isEmpty);
  });

  test('a heart taken back while offline is never sent again', () async {
    w.server.answers.add(Exception('offline'));
    w.sender.setHeart(w.scope!, target, true);
    await until(() async => w.server.requests.isNotEmpty);
    w.sender.setHeart(w.scope!, target, false);
    await quiet();
    expect(w.server.requests, hasLength(1));
    expect(w.server.generation, 0);
    expect(await w.store.pending(), isEmpty);
  });

  test('a heart that lands after it was taken back stays stored until it is gone',
      () async {
    var offline = true;
    w.server.onDelete = () async {
      if (offline) throw http.ClientException('offline');
    };
    w.server.onStored = () async {
      w.server.onStored = null;
      w.sender.setHeart(w.scope!, target, false);
    };
    w.sender.setHeart(w.scope!, target, true);
    await until(() async => w.server.live.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect((await w.store.pending()).single.withdrawn, isTrue);

    // The app dies before the removal got through
    await w.close();
    await w.restart();
    offline = false;
    await w.sender.restore();
    await quiet();
    expect(w.server.requests, hasLength(1));
    expect(w.server.live, isEmpty);
    expect(await w.store.pending(), isEmpty);
  });

  test('a retry refused after the heart was taken back still removes it',
      () async {
    w.server.answers.addAll([const LostAnswer(), refusal('E_ALBUM_FULL')]);
    w.sender.setHeart(w.scope!, target, true);
    await until(() async => w.server.live.isNotEmpty);
    w.sender.setHeart(w.scope!, target, false);
    await quiet();
    expect(w.server.live, isEmpty);
    expect(w.sender.takeHeartRefusal(upload), isNull);
    expect(await w.store.pending(), isEmpty);
  });

  for (final (:arrived, :answer) in [
    (arrived: true, answer: const LostAnswer()),
    (arrived: false, answer: Exception('offline')),
  ]) {
    test(
        'a heart taken back before a restart is not sent again, '
        '${arrived ? 'and goes if it arrived' : 'nor announced'}', () async {
      w.server.answers.addAll([answer, ...List.filled(200, Exception('off'))]);
      w.server.onDelete = () async => throw http.ClientException('offline');
      w.sender.setHeart(w.scope!, target, true);
      await until(() async => w.server.requests.isNotEmpty);
      w.sender.setHeart(w.scope!, target, false);
      await until(() async => (await w.store.pending()).single.withdrawn);
      await w.close();
      await w.restart();
      w.server.answers.clear();
      final sent = w.server.requests.length;
      expect(w.server.live, hasLength(arrived ? 1 : 0));

      var asked = 0;
      w.server.onDelete = () async {
        if (asked++ < 2) throw http.ClientException('offline');
      };
      await w.sender.restore();
      expect(w.sender.heartWanted(upload), isFalse);
      await quiet();
      expect(w.sender.takeHeartRefusal(upload), isNull);
      expect(w.server.requests, hasLength(sent));
      expect(w.server.live, isEmpty);
      expect(w.server.generation, arrived ? 2 : 0);
      expect(await w.store.pending(), isEmpty);
    });
  }

  test('a tap while a finished request is cleared does not store it again',
      () async {
    w.server.onStored = () async {
      w.server.onStored = null;
      w.server.onPage = () async {
        w.server.onPage = null;
        w.sender.setHeart(w.scope!, target, false);
      };
    };
    w.sender.setHeart(w.scope!, target, true);
    await quiet();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(w.server.live, isEmpty);
    expect(await w.store.pending(), isEmpty);
  });

  test('a listing during a send does not start a second one', () async {
    w.server.onStored = () => w.sender.restore();
    final sending = w.sender.comment(w.scope!, target, 'once');
    await w.sender.restore();
    await sending;
    await w.sender.restore();
    await quiet();
    expect(w.server.requests, hasLength(1));
  });

  test('an expired request waits until the album can be asked', () async {
    w.server.answers.add(const LostAnswer());
    await w.sender.comment(w.scope!, target, 'landed');
    await until(() async => w.server.live.isNotEmpty);
    await w.close();
    w.now = start.add(const Duration(hours: 25));
    await w.restart();
    w.server.onPage = () async => throw http.ClientException('offline');
    await w.sender.restore();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(w.sender.takeReturned(upload), isNull);
    expect(await w.store.pending(), hasLength(1));
    w.server.onPage = null;
    await quiet();
    expect(w.sender.takeReturned(upload), isNull);
    expect(w.server.requests, hasLength(1));
  });

  test('a returned draft goes with its album', () async {
    w.server.answers.add(refusal('E_UPLOAD_CHANGED'));
    await w.sender.comment(w.scope!, target, 'private');
    await quiet();
    await w.sender.forget(album);
    expect(w.sender.takeReturned(upload), isNull);
  });

  test('leaving drops what was waiting and stores nothing more', () async {
    w.server.answers.addAll(List.filled(50, Exception('offline')));
    await w.sender.comment(w.scope!, target, 'never mind');
    await until(() async => w.server.requests.isNotEmpty);
    w.scope = null;
    await w.sender.forget(album);
    await w.sync.forget(album);
    await w.store.forgetAlbum(album);
    final sent = w.server.requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(w.server.requests, hasLength(sent));
    expect(await w.store.holdsAlbum(album), isFalse);
  });
}
