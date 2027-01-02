import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'store_harness.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late DriftMessageStore s;

  setUp(() async {
    final h = await StoreHarness.create();
    s = h.open(owner: 'bob', key: await h.newKey());
    addTearDown(s.close);
  });

  test('a row stored after the ask stays: empty page, reachedStart', () async {
    await s.upsertAll([msg('old', t: 1), msg('late', t: 2)]);
    await s.reconcilePage('c1', const [], reachedStart: true, asked: {'old'});
    expect(ids(await s.newest('c1')), ['late']);
  });

  test('a row stored after the ask stays: cut page', () async {
    await s.upsertAll([msg('a', t: 1), msg('late', t: 2), msg('c', t: 3)]);
    await s.reconcilePage(
      'c1',
      [msg('a', t: 1), msg('c', t: 3)],
      reachedStart: false,
      asked: {'a', 'c'},
    );
    expect(ids(await s.newest('c1')), ['a', 'late', 'c']);
  });

  test('an asked row missing in the page goes', () async {
    await s.upsertAll([msg('a', t: 1), msg('gone', t: 2), msg('c', t: 3)]);
    await s.reconcilePage(
      'c1',
      [msg('a', t: 1), msg('c', t: 3)],
      reachedStart: false,
      asked: {'a', 'gone', 'c'},
    );
    expect(ids(await s.newest('c1')), ['a', 'c']);
  });

  test('an empty asked deletes nothing', () async {
    await s.upsertAll([msg('a', t: 1), msg('b', t: 2)]);
    await s.reconcilePage('c1', const [], reachedStart: true, asked: const {});
    expect(ids(await s.newest('c1')), ['a', 'b']);
  });

  test('an asked id of another chat deletes nothing there', () async {
    await s.upsertAll([msg('a', t: 1), msg('x', conv: 'c2', t: 1)]);
    await s.reconcilePage(
      'c1',
      const [],
      reachedStart: true,
      asked: {'a', 'x'},
    );
    expect(ids(await s.newest('c1')), []);
    expect(ids(await s.newest('c2')), ['x']);
  });
}
