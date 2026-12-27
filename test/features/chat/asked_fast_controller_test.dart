import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/store_spy.dart';
import 'stale_page_controller_test.dart' hide main;

Message msg(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

void openChat(App a) {
  a.c.read(openConversationProvider.notifier).open('c1');
  a.c.listen(messagesProvider, (_, _) {});
}

Future<int> count(App a) async => (await select(
  a.store,
  "SELECT id FROM messages WHERE conversation_id = 'c1'",
)).length;

int asked(App a) => a.chat.calls.where((x) => x == 'messages:c1').length;

class _HeldIds extends SpyStore {
  _HeldIds(super.inner);
  final hold = Completer<void>();
  @override
  Future<Set<String>> messageIds(String conversationId) async {
    await hold.future;
    return super.messageIds(conversationId);
  }
}

void main() {
  test('the stored page shows while the ids are read, and the request waits for them', () async {
    final a = await start();
    a.chat.history['c1'] = [msg(0)];
    openChat(a);
    await until('n0 is stored', () async => await count(a) == 1);
    await quiet();
    a.c.dispose();
    final spy = _HeldIds(a.store);
    final b = App(a.store, a.chat, spy);
    await quiet();
    final before = asked(b);
    openChat(b);
    await quiet();
    await lookAgain(() async {
      expect(b.shown().map((m) => m.id), [
        'n0',
      ], reason: 'the stored page is on screen');
      expect(asked(b), before, reason: 'no request before the ids are there');
    });
    spy.hold.complete();
    await quiet();
    await lookAgain(() async {
      expect(
        asked(b),
        greaterThan(before),
        reason: 'then the request goes out',
      );
    });
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'more than 50 rows arriving while the page is out are all kept',
    () async {
      final a = await start();
      a.chat.history['c1'] = [msg(0)];
      await a.c.read(storeSyncProvider).run();
      openChat(a);
      await quiet();
      a.c.dispose();
      final b = App(a.store, a.chat);
      b.chat.gate = Completer<void>();
      await quiet();
      openChat(b);
      await quiet();
      final late = [for (var i = 1; i <= 60; i++) msg(i)];
      b.chat.history['c1'] = [msg(0), ...late];
      b.chat.feed = late;
      await b.c.read(storeSyncProvider).run();
      await quiet();
      await lookAgain(() async {
        expect(await count(b), 61, reason: 'setup: the feed stored them');
      });
      final held = b.chat.gate!;
      b.chat.gate = Completer<void>();
      held.complete();
      await quiet();
      await quiet();
      await lookAgain(() async {
        expect(await count(b), 61, reason: 'none is deleted');
        final ids = [for (final m in b.shown()) m.id];
        expect(ids, isNotEmpty);
        expect(ids.last, 'n60', reason: 'the newest is last');
      });
    },
  );

  test(
    'a chat emptied on the server with more than 50 stored rows ends empty',
    () async {
      final a = await start();
      a.chat.history['c1'] = [for (var i = 0; i < 60; i++) msg(i)];
      openChat(a);
      await quiet();
      await until('the first page is on screen', () => a.shown().length >= 50);
      await a.c.read(messagesProvider.notifier).loadOlder();
      await quiet();
      await lookAgain(() async {
        expect(await count(a), 60, reason: 'setup: more than a page stored');
      });
      a.c.dispose();
      a.chat.history['c1'] = [];
      final b = App(a.store, a.chat);
      await quiet();
      openChat(b);
      await quiet();
      await quiet();
      await lookAgain(() async {
        expect(b.shown(), isEmpty, reason: 'screen');
        expect(await count(b), 0, reason: 'store');
      });
    },
  );
}
