@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/deleted_chat_rig.dart';

void main() {
  // Helper to run the nested loop tests
  Future<void> runTest(String road, bool hasChat) async {
    final p = await startPhone();
    await p.openC1();

    // Start the request but do not await
    final held = p.chat.holdAround();
    final Future<Object?> asked;
    if (road == 'scroll up') {
      asked = p.messages.loadOlder();
    } else {
      asked = p.messages.jumpToAround(p.chat.history['c1']![10]);
    }
    await until(
      'older asked',
      () => p.chat.calls.any((c) => c.startsWith('around:c1:')),
    );

    if (hasChat) {
      p.chat.history['c1'] = rows('bora', 3);
    } else {
      p.chat.history.remove('c1');
      p.chat.conversationsResult = const Ok([chatG1]);
    }
    await p.boraSignsIn();
    if (hasChat) {
      p.open('c1');
      await until('bora sees her chat', () => p.shown().contains('bora 0'));
    }
    held.complete();
    await asked;
    await quiet();
    await quiet();

    // expectations
    expect(await p.leftovers('zebrafish'), {
      'screen': 0,
      'store': 0,
      'search': 0,
    }, reason: "Maya's old messages reached Bora");
  }

  // Run the four combinations
  for (final road in ['scroll up', 'jump to an old message']) {
    for (final hasChat in [true, false]) {
      test(
        'Maya asks for older messages while signing out, Bora signs in, hasChat=$hasChat, road=$road',
        () => runTest(road, hasChat),
      );
    }
  }

  // Control tests
  test('control: a normal scroll up', () async {
    final p = await startPhone();
    await p.openC1();
    await p.messages.loadOlder();
    await until('older shown', () => p.shown().contains('zebrafish 69'));
    await until(
      'older stored',
      () async => (await p.stored('c1')).contains('zebrafish 69'),
    );
  });

  test('control: a normal jump', () async {
    final p = await startPhone();
    await p.openC1();
    await p.messages.jumpToAround(p.chat.history['c1']![10]);
    expect(p.shown(), contains('zebrafish 10'));
  });
}
