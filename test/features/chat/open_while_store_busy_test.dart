// A chat opened without a connection while the phone's store is busy: the stored messages show once the store is free.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'stale_page_controller_test.dart' hide main;
import 'data/store/store_harness.dart' hide msg;

import 'package:sis/core/failure.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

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

void main() {
  for (final s in [1, 4]) {
    test(
      'no connection, the store is busy for the first $s s: the stored message shows when it is free',
      () async {
        final h = await StoreHarness.create();
        final key = await h.newKey();
        final store = h.open(owner: 'u1', key: key);
        addTearDown(store.close);
        final a = App(store);
        await settle();
        a.chat.history['c1'] = [msg(0)];
        openChat(a);
        await until('n0 is stored', () async => await count(a) == 1);
        await quiet();
        a.c.dispose();
        final b = App(store, a.chat);
        await quiet();
        b.chat.history.remove('c1');
        b.chat.messagesResult = const Err(offline);
        final file = sql.sqlite3.open(h.file.path);
        file.execute('PRAGMA key = "x\'$key\'";');
        file.select('SELECT count(*) FROM sqlite_master');
        file.execute('BEGIN EXCLUSIVE');
        openChat(b);
        await Future<void>.delayed(Duration(seconds: s));
        file.execute('ROLLBACK');
        file.close();
        expect(
          await count(b),
          1,
          reason: 'fixture: the message is still on the phone',
        );
        await lookAgain(() {
          expect(b.shown().map((m) => m.id), [
            'n0',
          ], reason: 'the stored message is on screen');
        });
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
