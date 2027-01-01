// A message deleted on the phone while a page of rows is being written does
// not come back: not in the chat, not in the search, not after a restart.
import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'store_harness.dart';

/// Runs [during] once, after the page's earlier reads and before its write
/// starts: just before a transaction begins, or before a write made outside
/// one. [during] runs in the test's own zone, so it is not part of the write.
class _Between extends QueryInterceptor {
  Future<void> Function()? during;
  Zone zone = Zone.current;
  int fired = 0;
  Future<void>? started;

  Future<void> _gate() async {
    final d = during;
    if (d == null) return;
    during = null;
    fired++;
    final f = zone.run(d);
    started = f;
    // A repaired store may make the delete wait for the write: do not block.
    await f.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  @override
  Future<bool> ensureOpen(QueryExecutor e, QueryExecutorUser u) async {
    if (e is TransactionExecutor) await _gate();
    return super.ensureOpen(e, u);
  }

  @override
  Future<void> runBatched(QueryExecutor e, BatchedStatements s) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runBatched(e, s);
  }

  @override
  Future<int> runInsert(QueryExecutor e, String sql, List<Object?> a) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runInsert(e, sql, a);
  }

  @override
  Future<void> runCustom(
    QueryExecutor e,
    String sql, [
    List<Object?> a = const [],
  ]) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runCustom(e, sql, a);
  }
}

const _word = 'zebrafish';
const _gone = 'm250';

void main() {
  late StoreHarness h;
  late String key;
  late _Between between;
  late DriftMessageStore store;

  final page = [
    for (var i = 0; i < 500; i++)
      msg('m$i', t: i, body: i == 250 ? '$_word plan' : 'row $i'),
  ];

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    between = _Between();
    store = DriftMessageStore(
      ownerId: 'u1',
      file: () async => h.file,
      key: () async => key,
      deleteKey: () async {},
      interceptor: between,
    );
    addTearDown(store.close);
  });

  Future<void> check(Future<void> Function() delete) async {
    await store.upsertAll(page);
    expect(ids(await store.search(_word)), [_gone]);
    between.zone = Zone.current;
    between.during = delete;
    await store.upsertAll(page);
    expect(
      between.fired,
      1,
      reason: 'fixture: the delete ran inside the page write',
    );
    await between.started;
    expect(
      ids(await store.newest('c1', limit: 1000)),
      isNot(contains(_gone)),
      reason: 'back in the chat',
    );
    expect(await store.search(_word), isEmpty, reason: 'back in the search');
    expect(await store.newest('c1', limit: 1000), hasLength(499));
    await store.close();
    final again = h.open(owner: 'u1', key: key);
    addTearDown(again.close);
    expect(
      ids(await again.newest('c1', limit: 1000)),
      isNot(contains(_gone)),
      reason: 'back after a restart',
    );
    expect(await again.search(_word), isEmpty);
  }

  test(
    'delete for me during a page write: the message does not come back',
    () => check(() => store.remove(_gone)),
  );

  test(
    'a vanishing own message during a page write does not come back',
    () => check(() => store.markVanished(_gone, 'c1')),
  );

  test('deleting the whole chat during a page write: no row of the chat '
      'comes back', () async {
    await store.upsertAll(page);
    expect(
      await store.newest('c1', limit: 1000),
      hasLength(500),
      reason: 'fixture',
    );
    between.zone = Zone.current;
    between.during = () => store.deleteConversation('c1');
    await store.upsertAll(page);
    expect(between.fired, 1, reason: 'fixture');
    await between.started;
    expect(
      await store.newest('c1', limit: 1000),
      isEmpty,
      reason: 'back in the chat',
    );
    expect(await store.search(_word), isEmpty, reason: 'back in the search');
    await store.close();
    final again = h.open(owner: 'u1', key: key);
    addTearDown(again.close);
    expect(
      await again.newest('c1', limit: 1000),
      isEmpty,
      reason: 'back after a restart',
    );
    expect(await again.search(_word), isEmpty);
  });

  test('a normal page writes every row', () async {
    between.zone = Zone.current;
    between.during = () async {};
    await store.upsertAll(page);
    expect(between.fired, 1);
    expect(await store.newest('c1', limit: 1000), hasLength(500));
    expect(ids(await store.search(_word)), [_gone]);
  });
}
