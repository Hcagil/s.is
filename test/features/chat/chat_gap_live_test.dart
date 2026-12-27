// A live message arrives while missed pages are read, then something goes wrong. Do not invent APIs.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/core/failure.dart';

import 'chat_gap_changes_test.dart' hide main;
import 'stale_page_controller_test.dart' hide main;

List<String> holes = [];

void watch(App a) {
  a.c.listen(messagesProvider, (_, next) {
    final s = [for (final m in next.value ?? const <Message>[]) m.id];
    if (s.isEmpty || !s.first.startsWith('n')) return;
    final first = int.parse(s.first.substring(1));
    for (var k = 0; k < s.length; k++) {
      if (s[k] != 'n${first + k}') {
        holes.add('after ${s[k == 0 ? 0 : k - 1]} comes ${s[k]}');
        return;
      }
    }
  });
}

Future<void> scrollToTheStart(App a) async {
  while (a.shown().first.id != 'n0') {
    final before = a.shown().length;
    await a.c.read(messagesProvider.notifier).loadOlder();
    await arrives('older rows', () => a.shown().length > before);
  }
}

void main() {
  const timeout = Timeout(Duration(minutes: 5));
  setUp(() => holes = []);

  test('a live one arrives, then the next page fails', () async {
    final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
    watch(a);
    miss(a);
    final held = a.chat.holdAround();
    final n = a.c.read(messagesProvider.notifier);
    n.verifyNewest(force: true);
    await arrives('page asked', () => around(a) == 1);
    a.chat.deliver(msg(190));
    await quiet();

    a.chat.messagesAroundResult = const Err(offline);
    held.complete();
    await quiet();
    await quiet();
    a.chat.messagesAroundResult = null;

    await arrives(
      'newest',
      () => a.shown().isNotEmpty && a.shown().last.id == 'n190',
    );
    await quiet();
    final now = shownIds(a);
    final first = int.parse(now.first.substring(1));
    expect(now, ids(first, 191), reason: 'hole after the answer');
    await scrollToTheStart(a);
    expect(shownIds(a), ids(0, 191), reason: 'hole after scrolling up');
    expect(
      holes,
      isEmpty,
      reason: 'a list with a hole was shown at some moment',
    );
  }, timeout: timeout);

  test('a live one arrives, then the chat is switched', () async {
    final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
    watch(a);
    miss(a);
    final held = a.chat.holdAround();
    final n = a.c.read(messagesProvider.notifier);
    n.verifyNewest(force: true);
    await arrives('page asked', () => around(a) == 1);
    a.chat.deliver(msg(190));
    await quiet();

    a.chat.history['g1'] = [
      Message(
        id: 'g0',
        conversationId: 'g1',
        senderId: 'u2',
        body: 'g',
        createdAt: DateTime.utc(2026),
      ),
    ];
    a.c.read(openConversationProvider.notifier).open('g1');
    await arrives(
      'g1',
      () => a.shown().isNotEmpty && a.shown().first.id == 'g0',
    );
    held.complete();
    await quiet();
    await quiet();
    expect(shownIds(a), ['g0']);
    a.c.read(openConversationProvider.notifier).open('c1');

    await arrives(
      'newest',
      () => a.shown().isNotEmpty && a.shown().last.id == 'n190',
    );
    await quiet();
    final now = shownIds(a);
    final first = int.parse(now.first.substring(1));
    expect(now, ids(first, 191), reason: 'hole after the answer');
    await scrollToTheStart(a);
    expect(shownIds(a), ids(0, 191), reason: 'hole after scrolling up');
    expect(
      holes,
      isEmpty,
      reason: 'a list with a hole was shown at some moment',
    );
  }, timeout: timeout);

  test('a live one arrives, then the app comes back', () async {
    final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
    watch(a);
    miss(a);
    final held = a.chat.holdAround();
    final n = a.c.read(messagesProvider.notifier);
    n.verifyNewest(force: true);
    await arrives('page asked', () => around(a) == 1);
    a.chat.deliver(msg(190));
    await quiet();

    n.catchUp();
    await quiet();
    held.complete();
    await quiet();
    await quiet();

    await arrives(
      'newest',
      () => a.shown().isNotEmpty && a.shown().last.id == 'n190',
    );
    await quiet();
    final now = shownIds(a);
    final first = int.parse(now.first.substring(1));
    expect(now, ids(first, 191), reason: 'hole after the answer');
    await scrollToTheStart(a);
    expect(shownIds(a), ids(0, 191), reason: 'hole after scrolling up');
    expect(
      holes,
      isEmpty,
      reason: 'a list with a hole was shown at some moment',
    );
  }, timeout: timeout);
}
