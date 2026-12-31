import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/interactions/interaction_activity.dart';
import 'package:miuchio/domain/interactions/interaction_time.dart';
import 'package:miuchio/e2ee/interaction_format.dart';
import 'package:miuchio/e2ee/media_record.dart';

import '_harness.dart';

void main() {
  setUpAll(prepare);

  late World w;
  late MediaRecord mine;
  late MediaRecord theirs;
  late InteractionActivity activity;
  setUp(() async {
    w = await World.open();
    mine = photo(1, by: w.me);
    theirs = photo(2, by: w.ann);
    activity = InteractionActivity(
      reader: w.reader,
      media: (_) async => [mine, theirs],
      createdAt: (_) => start.subtract(const Duration(days: 1)),
    );
    await w.sync.catchUp(album);
  });
  tearDown(() => w.dispose());

  test('news is hearts and comments on my photo, and replies after mine',
      () async {
    final bob = await Person.make(5);
    w.known[bob.token] = bob;
    final heart = await w.post(w.ann, mine);
    final note = await w.post(w.ann, mine, text: 'nice');
    await w.post(w.me, mine, text: 'my own');
    await w.post(bob, theirs, text: 'before me');
    final own = await w.post(w.me, theirs, text: 'I was here');
    await w.post(bob, theirs);
    final after = await w.post(bob, theirs, text: 'after me');
    await w.sync.catchUp(album);

    final ledger = await w.ledger();
    final news = await activity.weigh(ledger);
    expect(
        {for (final e in news.events) e.interactionId}, {heart, note, after});
    expect(news.settled, ledger.owed);
    expect(news.events.whereType<PhotoCommented>().map((e) => e.onMine).toSet(),
        {true, false});

    final reply = news.events.firstWhere((e) => e.interactionId == after);
    expect(await activity.stands(ledger, reply), isTrue);
    await w.remove(own);
    await w.sync.catchUp(album);
    expect(await activity.stands(await w.ledger(), reply), isFalse,
        reason: 'my last earlier comment is gone');
  });

  test('what cannot be verified yet waits instead of being lost', () async {
    final bob = await Person.make(5);
    final id = await w.post(bob, mine, text: 'hello');
    await w.sync.catchUp(album);
    expect((await activity.weigh(await w.ledger())).settled, isEmpty);

    w.known[bob.token] = bob;
    await w.sync.recheck(album);
    final news = await activity.weigh(await w.ledger());
    expect([for (final e in news.events) e.interactionId], [id]);
  });

  test('an own item that cannot be opened only holds up what depends on it',
      () async {
    final bob = await Person.make(5);
    w.known[bob.token] = bob;
    final target = InteractionTarget.of(theirs)!;
    await w.keys.install(target.albumId, 4, bytes(0xB0));
    final early = await w.post(bob, theirs, text: 'before anything of mine');
    final mineLocked = await w.post(w.me, theirs, text: 'locked', epoch: 4);
    final between = await w.post(bob, theirs, text: 'between');
    await w.post(w.me, theirs, text: 'readable');
    final after = await w.post(bob, theirs, text: 'after');
    await w.sync.catchUp(album);
    await w.keys.deleteAlbumMKs(target.albumId);
    await w.keys.install(target.albumId, 0, bytes(0xA0));

    final ledger = await w.ledger();
    var news = await activity.weigh(ledger);
    expect([for (final e in news.events) e.interactionId], [after]);
    expect(news.settled, containsAll([early, after]));
    expect(news.settled, isNot(contains(between)));

    await w.keys.install(target.albumId, 4, bytes(0xB0));
    news = await activity.weigh(ledger);
    expect({for (final e in news.events) e.interactionId}, {between, after});
    expect(ledger.entries.containsKey(mineLocked), isTrue);
  });

  test('a time that cannot be believed is not called exact', () async {
    await w.post(w.ann, mine);
    final wrong =
        await w.post(w.ann, mine, at: start.add(const Duration(days: 40)));
    await w.sync.catchUp(album);
    final news = await activity.weigh(await w.ledger());
    expect({
      for (final e in news.events) e.interactionId == wrong: e.exact,
    }, {
      true: false,
      false: true,
    });
  });

  test('a claimed time is believed only within the album and near now', () {
    final created = DateTime.utc(2026, 12, 1);
    InteractionTime of(DateTime sent) => InteractionTime.of(
        sentAt: sent.millisecondsSinceEpoch ~/ 1000,
        seenAt: start,
        albumCreatedAt: created);
    expect(of(start.subtract(const Duration(days: 3))).seen, isFalse);
    expect(of(start.add(const Duration(minutes: 5))).seen, isFalse);
    final future = of(start.add(const Duration(minutes: 6)));
    expect((future.seen, future.at), (true, start));
    expect(of(created.subtract(const Duration(days: 1))).seen, isTrue);
  });
}
