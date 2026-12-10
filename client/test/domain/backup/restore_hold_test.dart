import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/backup/restore_hold.dart';

void main() {
  test('a hold stops realtime, drains running work and refuses new work',
      () async {
    final log = <String>[];
    final hold = RestoreHold(stopRealtime: () async => log.add('realtime'));
    final running = Completer<void>();
    hold.run(() async {
      await running.future;
      log.add('drained');
    });

    var held = false;
    final holding = hold.hold().then((_) => held = true);
    await pumpEventQueue();
    expect(held, isFalse, reason: 'work started before the hold still runs');
    hold.run(() async => log.add('refused'));
    running.complete();
    await holding;
    expect(log, ['realtime', 'drained']);

    hold.release();
    hold.run(() async => log.add('after'));
    await pumpEventQueue();
    expect(log.last, 'after');
  });
}
