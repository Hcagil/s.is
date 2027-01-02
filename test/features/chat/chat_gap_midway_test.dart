import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';

import '../../support/store_spy.dart';
import 'chat_gap_changes_test.dart' hide main;
import 'stale_page_controller_test.dart' hide main;

void main() {
  const timeout = Timeout(Duration(minutes: 5));

  test(
    'signed out while a page is out: nothing is written afterwards',
    () async {
      final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
      miss(a);
      final held = a.chat.holdAround();
      final n = a.c.read(messagesProvider.notifier);
      n.verifyNewest(force: true);
      await arrives('page asked', () => around(a) == 1);
      // sign out
      (a.c.read(sessionControllerProvider.notifier) as dynamic).leave();
      await quiet();
      final before = (await storedIds(a)).toSet();
      held.complete();
      await quiet();
      await quiet();
      expect(
        (await storedIds(a)).toSet().difference(before),
        isEmpty,
        reason: 'no new rows after sign‑out',
      );
      expect(around(a), 1, reason: 'no page asked after sign‑out');
    },
    timeout: timeout,
  );

  test('unsent text stays while the missed pages are read', () async {
    final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
    miss(a);
    final held = a.chat.holdAround();
    final n = a.c.read(messagesProvider.notifier);
    n.verifyNewest(force: true);
    await arrives('page asked', () => around(a) == 1);
    // set draft
    a.c.listen(draftsProvider, (_, _) {});
    a.c.read(draftsProvider.notifier).setText('c1', 'half typed');
    held.complete();
    await arrives('the missed ones', () => shownIds(a).contains('n189'));
    await quiet();
    expect(a.c.read(draftsProvider.notifier).draftFor('c1').text, 'half typed');
    expect(
      shownIds(a),
      containsAll(ids(60, 190)),
      reason: 'all missed messages shown',
    );
  }, timeout: timeout);

  test('a message sent and removed within 15 minutes while a page is out stays gone', () async {
    final a = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
    miss(a);
    final held = a.chat.holdAround();
    final n = a.c.read(messagesProvider.notifier);
    n.verifyNewest(force: true);
    await arrives('page asked', () => around(a) == 1);
    // send message
    final sent = a.q.enqueue('c1', body: 'gone soon').id;
    await arrives('sent', () => a.enc.sends.isNotEmpty);
    await quiet();
    // delete for everyone
    await n.deleteForEveryone(a.shown().firstWhere((m) => m.id == sent));
    held.complete();
    await quiet();
    await quiet();
    a.chat.deliver(msg(190));
    await arrives('live', () => shownIds(a).contains('n190'));
    expect(
      a.shown().where((m) => m.id == sent && m.body == 'gone soon'),
      isEmpty,
      reason: 'sent message removed',
    );
    expect(
      shownIds(a),
      containsAll(ids(60, 191)),
      reason: 'all messages present except removed one',
    );
  }, timeout: timeout);

  test(
    'opening a stored chat reads one store page after the server answers',
    () async {
      final first = await openWith([for (var i = 0; i < 60; i++) msg(i)]);
      first.c.dispose();
      final spy = SpyStore(first.store);
      final b = App(first.store, first.chat, spy);
      await quiet();
      final answer = first.chat.gate = Completer<void>();
      b.c.read(openConversationProvider.notifier).open('c1');
      b.c.listen(messagesProvider, (_, _) {});
      await arrives(
        'stored rows shown',
        () => b.shown().isNotEmpty && b.shown().last.id == 'n59',
      );
      await quiet();
      spy.calls.clear();
      first.chat.gate = null;
      answer.complete();
      await quiet();
      await quiet();
      expect(
        spy.calls
            .where(
              (c) =>
                  c.startsWith('newest:') ||
                  c.startsWith('older:') ||
                  c.startsWith('around:'),
            )
            .toList(),
        hasLength(1),
        reason: '${spy.calls}',
      );
      expect(around(b), 0);
    },
    timeout: timeout,
  );
}
