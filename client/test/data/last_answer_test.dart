import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/last_answer.dart';

void main() {
  late LastAnswer<String> last;
  late int asked;
  setUp(() {
    last = LastAnswer();
    asked = 0;
  });

  Future<String> Function() says(String v) => () async {
        asked++;
        return v;
      };

  test('asks once until the stamp moves', () async {
    expect(await last.ask('u', 1, says('a')), 'a');
    expect(await last.ask('u', 1, says('b')), 'a');
    expect(asked, 1);

    expect(await last.ask('u', 2, says('b')), 'b');
    expect(last.peek('u'), 'b');
    expect(asked, 2);
  });

  test('an expired answer still shows and is asked again', () async {
    await last.ask('u', 1, says('a'));
    last.expire();
    expect(last.peek('u'), 'a');
    expect(last.isCurrent('u', 1), isFalse);
    expect(await last.ask('u', 1, says('b')), 'b');
  });

  test('expiring joins no fetch that began before, and the newer one stays',
      () async {
    final early = Completer<String>();
    final first = last.ask('u', 1, () => early.future);
    last.expire();
    expect(await last.ask('u', 1, says('new')), 'new');

    early.complete('old');
    await first;
    expect(last.peek('u'), 'new');
  });

  test('a second page joins the fetch already running', () async {
    final gate = Completer<String>();
    Future<String> slow() {
      asked++;
      return gate.future;
    }

    final first = last.ask('u', 1, slow);
    final second = last.ask('u', 1, slow);
    gate.complete('a');

    expect(await first, 'a');
    expect(await second, 'a');
    expect(asked, 1);
  });

  test('a failed fetch keeps the last answer and is retried', () async {
    await last.ask('u', 1, says('a'));
    await expectLater(last.ask('u', 2, () async => throw StateError('offline')),
        throwsStateError);

    expect(last.peek('u'), 'a');
    expect(await last.ask('u', 2, says('b')), 'b');
  });

  test('a fetch that began before an edit does not undo it', () async {
    await last.ask('u', 1, says('a'));
    final gate = Completer<String>();
    last.expire();
    final late = last.ask('u', 1, () => gate.future);
    last.edit((v) => '$v edited');
    gate.complete('a');
    await late;

    expect(last.peek('u'), 'a edited');
  });

  test('another account never sees the held answer', () async {
    await last.ask('u', 1, says('a'));
    expect(last.peek('v'), isNull);

    final gate = Completer<String>();
    final late = last.ask('v', 1, () => gate.future);
    expect(last.peek('w'), isNull);
    gate.complete('b');
    await late;
    expect(last.peek('w'), isNull);
  });
}
