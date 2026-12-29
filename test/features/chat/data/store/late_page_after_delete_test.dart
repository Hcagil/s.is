// Contract: a page of rows asked from the server BEFORE the chat was deleted
// and handed to the store AFTER it must not bring rows back.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'store_harness.dart';
import '../../../../support/store_asked.dart';

/// THE ONE PLACE: the moment a page is asked from the server. The returned
/// function writes the late answer. A repair that needs a stamp takes it
/// here, before the request, and passes it in the two calls below.
Future<Future<void> Function(List<Message>)> ask(
  DriftMessageStore store,
  String road,
) async {
  final asked = await store.heldIds('c1');
  final askedAt = await store.deleteStamp();
  return (page) => road == 'reconcilePage'
      ? store.reconcilePage(
          'c1',
          page,
          asked: asked,
          askedAt: askedAt,
          reachedStart: false,
        )
      : store.extendOlder('c1', page, askedAt: askedAt, reachedStart: false);
}

Future<void> gone(StoreHarness h, String key, DriftMessageStore store) async {
  expect(
    await store.newest('c1', limit: 100),
    isEmpty,
    reason: 'back in the chat',
  );
  expect(
    await store.search('zebrafish'),
    isEmpty,
    reason: 'back in the search',
  );
  expect(
    await store.conversationIds(),
    isNot(contains('c1')),
    reason: 'chat is back',
  );
  await store.close();
  final reopenedStore = h.open(owner: 'u1', key: key);
  addTearDown(reopenedStore.close);
  expect(
    await reopenedStore.newest('c1', limit: 100),
    isEmpty,
    reason: 'back after a restart',
  );
}

void main() {
  late StoreHarness h;
  late DriftMessageStore store;
  late String key;

  final held = [
    msg('m10', t: 10, body: 'zebrafish ten'),
    msg('m11', t: 11, body: 'zebrafish eleven'),
  ];
  final older = [
    msg('m1', t: 1, body: 'zebrafish one'),
    msg('m2', t: 2, body: 'zebrafish two'),
  ];

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    store = h.open(owner: 'u1', key: key);
    addTearDown(store.close);
  });

  Future<void> seed() async {
    await store.reconcilePage(
      'c1',
      held,
      asked: await store.heldIds('c1'),
      reachedStart: false,
    );
  }

  const later = 600000;
  final fresh = msg('n1', t: later, body: 'fresh start');

  Future<void> startAgain() async => store.reconcilePage(
    'c1',
    [fresh],
    asked: await store.heldIds('c1'),
    reachedStart: false,
  );
  final freshOlder = msg('n0', t: later - 5, body: 'fresh older');

  for (final road in ['reconcilePage', 'extendOlder']) {
    final page = road == 'reconcilePage' ? held : older;

    test(
      '$road: a page asked before delete chat brings nothing back',
      () async {
        await seed();
        final write = await ask(store, road);
        await store.deleteConversation('c1');
        expect(
          await store.newest('c1', limit: 100),
          isEmpty,
          reason: 'fixture: deleted',
        );
        await write(page);
        await gone(h, key, store);
      },
    );

    test(
      '$road: a page asked before delete chat stays out after the chat started again',
      () async {
        await seed();
        final write = await ask(store, road);
        await store.deleteConversation('c1');
        await store.reconcilePage(
          'c1',
          [fresh],
          asked: await store.heldIds('c1'),
          reachedStart: false,
        );
        expect(ids(await store.newest('c1', limit: 100)), [
          'n1',
        ], reason: 'fixture: started again');
        await write(page);
        expect(ids(await store.newest('c1', limit: 100)), ['n1']);
        expect(await store.search('zebrafish'), isEmpty);
      },
    );

    test('$road: a page asked after delete chat is saved', () async {
      await seed();
      await store.deleteConversation('c1');
      await store.reconcilePage(
        'c1',
        [fresh],
        asked: await store.heldIds('c1'),
        reachedStart: false,
      );
      final write = await ask(store, road);
      await write([freshOlder]);
      expect(ids(await store.newest('c1', limit: 100)), ['n0', 'n1']);
    });

    test(
      '$road: the chat deleted twice within one request stays out',
      () async {
        await seed();
        final write = await ask(store, road);
        await store.deleteConversation('c1');
        await store.deleteConversation('c1');
        await startAgain();
        await write(road == 'reconcilePage' ? held : older);
        expect(ids(await store.newest('c1', limit: 100)), ['n1']);
      },
    );

    test(
      '$road: a mark that already holds a large old number still changes on delete',
      () async {
        await seed();
        await store.deleteConversation('c1');
        final raw = sql.sqlite3.open(h.file.path);
        raw.execute("PRAGMA key = \"x'$key'\";");
        raw.execute(
          "UPDATE meta SET value = '1798000000000000' WHERE key = 'chat_deleted:c1'",
        );
        expect(raw.updatedRows, 1, reason: 'fixture');
        raw.close();
        await seed();
        final write = await ask(store, road);
        await store.deleteConversation('c1');
        await startAgain();
        await write(road == 'reconcilePage' ? held : older);
        expect(ids(await store.newest('c1', limit: 100)), ['n1']);
      },
    );
  }

  test('a new message shows in a deleted chat', () async {
    await seed();
    await store.deleteConversation('c1');
    await store.upsertAll([fresh]);
    expect(ids(await store.newest('c1', limit: 100)), ['n1']);
  });

  test('upsertAll with a stamp leaves out only the deleted chat', () async {
    await seed();
    final askedAt = await store.deleteStamp();
    await store.deleteConversation('c1');
    await store.upsertAll([
      msg('m10', t: 10, body: 'zebrafish ten'),
      msg('o1', conv: 'c2', t: 12, body: 'other chat'),
    ], askedAt: askedAt);
    expect(ids(await store.newest('c2', limit: 100)), ['o1']);
    await gone(h, key, store);
  });
}
