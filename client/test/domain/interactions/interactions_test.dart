import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/domain/activity/activity_sync.dart';
import 'package:miuchio/domain/interactions/interaction_activity.dart';
import 'package:miuchio/domain/interactions/interactions.dart';

import '_harness.dart';

class _Rows extends Fake implements ActivityStore {}

class _RowsSync extends Fake implements ActivitySync {}

void main() {
  setUpAll(prepare);

  late World w;
  setUp(() async => w = await World.open());
  tearDown(() => w.dispose());

  test('an entry is gone only once the album is known not to hold it',
      () async {
    final mine = photo(1, by: w.me);
    final interactions = Interactions(
      store: w.store,
      sync: w.sync,
      sender: w.sender,
      reader: w.reader,
      activity: InteractionActivity(
          reader: w.reader, media: (_) async => [mine], createdAt: (_) => null),
      rows: _Rows(),
      rowsSync: _RowsSync(),
      refreshUnread: () async {},
      keys: w.keys,
      scopeOf: (_) => w.scope,
      complete: (r) async => r,
      createdAt: (_) => null,
    );
    w.sync.onOwed = null;
    final id = await w.post(w.ann, mine, text: 'hello');
    final event = PhotoCommented(
      interactionId: id,
      albumId: album,
      at: start,
      seq: 1,
      author: w.ann.token,
      record: mine,
      onMine: true,
    );

    w.server.onPage = () async => throw http.ClientException('not yet');
    expect(await interactions.stands(event), isTrue);

    w.server.onPage = null;
    expect(await interactions.stands(event), isTrue);
    await w.remove(id);
    expect(await interactions.stands(event), isFalse);

    w.scope = null;
    expect(await interactions.stands(event), isFalse);
  });
}
