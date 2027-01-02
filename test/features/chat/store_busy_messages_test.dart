import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/held_timers.dart';
import '../../support/store_spy.dart';
import 'data/store/store_harness.dart';
import 'stale_page_controller_test.dart' hide main;

/// Holds the database locked for the first try of the id read, lets a message
/// be saved, then lets the retry (if the store makes one) run.
class BusyIds extends SpyStore {
  BusyIds(super.inner, this.h, this.key, this.conv);
  final StoreHarness h;
  final String key;
  final String conv;
  bool armed = false;
  bool done = false;
  Message? between;

  @override
  Future<Set<String>> messageIds(String conversationId) async {
    if (!armed || conversationId != conv) {
      return super.messageIds(conversationId);
    }
    armed = false;
    final file = sql.sqlite3.open(h.file.path);
    file.execute("PRAGMA key = \"x'$key'\";");
    file.select('SELECT count(*) FROM sqlite_master');
    file.execute('BEGIN EXCLUSIVE');
    final held = HeldTimers();
    late Future<Set<String>> asked;
    held.run(() => asked = super.messageIds(conversationId));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    file.execute('ROLLBACK');
    file.close();
    await inner.upsertAll([between!]);
    held.fire();
    final ids = await asked;
    done = true;
    return ids;
  }
}

Future<({App a, BusyIds spy})> busyStart(String conv) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final store = h.open(owner: 'u1', key: key);
  addTearDown(store.close);
  await store.messageIds(conv);
  final spy = BusyIds(store, h, key, conv);
  final a = App(store, null, spy);
  await quiet();
  return (a: a, spy: spy);
}

void openChat(App a, String conv) {
  a.c.read(openConversationProvider.notifier).open(conv);
  a.c.listen(messagesProvider, (_, _) {});
}

Message old(String conv) => Message(
  id: 'old1',
  conversationId: conv,
  senderId: 'u2',
  body: 'earlier',
  createdAt: DateTime.utc(2026),
);

Future<List<Object?>> stored(App a, String id) async => [
  for (final r in await select(
    a.store,
    "SELECT body FROM messages WHERE id = '$id'",
  ))
    r['body'],
];

void main() {
  for (final conv in ['c1', 'g1']) {
    for (final sender in ['u1', 'u2']) {
      for (final path in ['first page', 'history fill']) {
        test(
          'busy at the read of the known ids on the $path, a message by $sender lands in between: it stays ($conv)',
          () async {
            final s = await busyStart(conv);
            s.a.chat.history[conv] = [
              old(conv),
              Message(
                id: 'late1',
                conversationId: conv,
                senderId: 'u2',
                body: 'later',
                createdAt: DateTime.utc(2030),
              ),
            ];
            s.spy.between = Message(
              id: 'new1',
              conversationId: conv,
              senderId: sender,
              body: 'just now',
              createdAt: DateTime.utc(2028),
            );
            s.spy.armed = true;
            if (path == 'first page') {
              openChat(s.a, conv);
            } else {
              unawaited(s.a.c.read(storeSyncProvider).run());
            }
            await until('the busy read happened', () => s.spy.done);
            await quiet();
            await lookAgain(() async {
              expect(await stored(s.a, 'old1'), [
                'earlier',
              ], reason: 'setup: the answer landed');
            });
            expect(
              await stored(s.a, 'new1'),
              ['just now'],
              reason:
                  '$path: a message saved after the question left must stay',
            );
          },
        );
      }
    }
  }
}
