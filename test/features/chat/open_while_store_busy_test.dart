// A chat opened without a connection while the phone's store is busy: the stored messages show once the store is free.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/core/failure.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/busy_aware_store.dart';
import 'package:sis/features/chat/domain/push_inbox_store.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';

import '../../support/store_spy.dart';

import 'stale_page_controller_test.dart' hide main;
import 'data/store/store_harness.dart' hide msg;

Message msg(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

class CountingStore extends SpyStore implements BusyAwareStore, PushInboxStore {
  CountingStore(StoreHarness h, String key)
    : super(h.open(owner: 'u1', key: key));
  DriftMessageStore get real => inner as DriftMessageStore;
  Future<void> close() => real.close();
  @override
  Future<List<Message>> pushInbox() => real.pushInbox();

  @override
  Future<void> sweepPushInbox(DateTime before) => real.sweepPushInbox(before);
  int asks = 0;
  final asked = <String>[];
  int busy = 0;
  @override
  Future<List<Message>?> newestUnlessBusy(
    String conversationId, {
    int limit = 50,
  }) async {
    asks++;
    asked.add(conversationId);
    final r = await real.newestUnlessBusy(conversationId, limit: limit);
    if (r == null) busy++;
    return r;
  }
}

sql.Database lock(StoreHarness h, String key) {
  final f = sql.sqlite3.open(h.file.path);
  f.execute('PRAGMA key = "x\'$key\'";');
  f.select('SELECT count(*) FROM sqlite_master');
  f.execute('BEGIN EXCLUSIVE');
  return f;
}

void unlock(sql.Database f) {
  f.execute('ROLLBACK');
  f.close();
}

Future<({StoreHarness h, String key, CountingStore spy, App a})> prepared({
  bool stored = true,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final spy = CountingStore(h, key);
  addTearDown(spy.close);
  await seedChat(spy.real);
  if (stored) await spy.upsertAll([msg(0)]);
  final a = App(spy.real, null, spy);
  await quiet();
  a.chat.history.remove('c1');
  a.chat.messagesResult = const Err(offline);
  return (h: h, key: key, spy: spy, a: a);
}

List<AsyncValue<List<Message>>> watchChat(App a) {
  final seen = <AsyncValue<List<Message>>>[];
  a.c.listen(
    messagesProvider,
    (_, next) => seen.add(next),
    fireImmediately: true,
  );
  a.c.read(openConversationProvider.notifier).open('c1');
  return seen;
}

Future<void> healed(
  App a,
  List<AsyncValue<List<Message>>> seen,
  List<String> want,
) async {
  await lookAgain(() => expect(a.shown().map((m) => m.id), want));
  await quiet();
  expect(a.shown().map((m) => m.id), want);
  expect(seen.where((s) => s.hasError), isEmpty);
  expect(a.chat.markedRead.length, lessThanOrEqualTo(1));
  expect(a.chat.sent, isEmpty);
  for (final id in want) {
    expect(
      (await select(
        a.store,
        "SELECT id FROM messages WHERE id = '$id'",
      )).length,
      lessThanOrEqualTo(1),
    );
  }
}

const pushId = '00000000-0000-4000-8000-0000000000f1';

Future<void> seedChat(DriftMessageStore store) =>
    DriftChatListSnapshotStore(store)
        .save('u1', const [Conversation(id: 'c1', other: bob)]);

Future<void> main() async {
  test('busy past the pause cap: a stored message and a notification-saved line both show', () async {
    final r = await prepared();
    final a = r.a;
    final spy = r.spy;
    expect(
      writePushInbox(
        path: r.h.file.path,
        keyHex: r.key,
        conversationId: 'c1',
        messageId: pushId,
        peerUserId: 'u2',
        body: 'from push',
        sealed: 'ab' * 32,
        receivedAtMicros: DateTime.utc(2026, 1, 1, 1).microsecondsSinceEpoch,
        budgetMs: 3000,
      ),
      'saved',
    );
    final f = lock(r.h, r.key);
    final seen = watchChat(a);
    await until('store asked while busy', () => spy.busy >= 5);
    expect(seen.where((s) => s.hasError), isEmpty);
    expect(a.shown(), isEmpty);
    unlock(f);
    await healed(a, seen, ['n0', pushId]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a chat with only a notification-saved line shows it', () async {
    final r = await prepared(stored: false);
    final a = r.a;
    final spy = r.spy;
    expect(
      writePushInbox(
        path: r.h.file.path,
        keyHex: r.key,
        conversationId: 'c1',
        messageId: pushId,
        peerUserId: 'u2',
        body: 'from push',
        sealed: 'ab' * 32,
        receivedAtMicros: DateTime.utc(2026, 1, 1, 1).microsecondsSinceEpoch,
        budgetMs: 3000,
      ),
      'saved',
    );
    final f = lock(r.h, r.key);
    final seen = watchChat(a);
    await until('store asked while busy', () => spy.busy >= 5);
    expect(seen.where((s) => s.hasError), isEmpty);
    expect(a.shown(), isEmpty);
    unlock(f);
    await healed(a, seen, [pushId]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the connection comes back while the store is still busy', () async {
    final r = await prepared();
    final a = r.a;
    final spy = r.spy;
    final f = lock(r.h, r.key);
    final seen = watchChat(a);
    await until('store asked while busy', () => spy.busy >= 2);
    a.chat.history['c1'] = [msg(0)];
    a.chat.messagesResult = const Ok([]);
    await until('store asked while busy', () => spy.busy >= 4);
    expect(seen.where((s) => s.hasError), isEmpty);
    unlock(f);
    await healed(a, seen, ['n0']);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('opened from a notification at app start: the store has never been opened and is busy', () async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    final first = h.open(owner: 'u1', key: key);
    await seedChat(first);
    await first.upsertAll([msg(0)]);
    await first.close();
    expect(
      writePushInbox(
        path: h.file.path,
        keyHex: key,
        conversationId: 'c1',
        messageId: pushId,
        peerUserId: 'u2',
        body: 'from push',
        sealed: 'ab' * 32,
        receivedAtMicros: DateTime.utc(2026, 1, 1, 1).microsecondsSinceEpoch,
        budgetMs: 3000,
      ),
      'saved',
    );
    final f = lock(h, key);
    final spy = CountingStore(h, key);
    addTearDown(spy.close);
    final a = App(spy.real, null, spy);
    a.chat.messagesResult = const Err(offline);
    await quiet();
    final seen = watchChat(a);
    await until('store asked while busy', () => spy.busy >= 2);
    expect(seen.where((s) => s.hasError), isEmpty);
    expect(a.shown(), isEmpty);
    unlock(f);
    await healed(a, seen, ['n0', pushId]);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
