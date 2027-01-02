// This file proves that DriftSendQueueStore.clear() behaves correctly
// when the database file is locked or free, and that it does not
// silently succeed or silently fail.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'store_harness.dart';

const _bound = Duration(seconds: 40);

/// Open a store with the harness.
DriftMessageStore open({String owner = 'owner-1'}) {
  final s = h.open(owner: owner, key: key);
  addTearDown(s.close);
  return s;
}

/// A raw keyed connection that holds the file in an EXCLUSIVE lock until
/// the test ends; the probe proves another connection really cannot write.
sql.Database lockFile() {
  final raw = sql.sqlite3.open(h.file.path);
  raw.execute("PRAGMA key = \"x'$key'\";");
  raw.select('SELECT count(*) FROM sqlite_master');
  raw.execute('BEGIN EXCLUSIVE');
  final probe = sql.sqlite3.open(h.file.path);
  try {
    probe.execute("PRAGMA key = \"x'$key'\";");
    probe.execute('PRAGMA busy_timeout = 0');
    expect(
      () => probe.execute('CREATE TABLE probe_t(x)'),
      throwsA(isA<sql.SqliteException>()),
      reason: 'fixture: the lock refuses another writer',
    );
  } finally {
    probe.close();
  }
  return raw;
}

/// Release the exclusive lock held by [raw].
void free(sql.Database raw) {
  raw.execute('ROLLBACK');
  raw.close();
}

/// A queued record with a simple body.
QueuedRecord queued(String id) => QueuedRecord(
  id: id,
  conversationId: 'c1',
  createdAt: DateTime(2026, 10, 22, 9),
  body: 'hello',
);

/// Return the list of waiting ids for [s].
Future<List<String>> waiting(DriftMessageStore s) async => [
  for (final r in await DriftSendQueueStore(s).load('owner-1')) r.id,
];

/// Try to clear the queue, returning the error if any.
Future<Object?> clearError(DriftMessageStore s) async {
  try {
    await DriftSendQueueStore(s).clear().timeout(_bound);
    return null;
  } catch (e) {
    return e;
  }
}

late StoreHarness h;
late String key;

void main() {
  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  test(
    'the store is open and busy: emptying fails, the line is still there',
    () async {
      final s = open();
      await DriftSendQueueStore(s)
          .save('owner-1', [queued('q1'), queued('q2')]);
      expect(await waiting(s), ['q1', 'q2'], reason: 'fixture');
      final raw = lockFile();
      final e = await clearError(s);
      free(raw);
      expect(await waiting(s), [
        'q1',
        'q2',
      ], reason: 'fixture: nothing was emptied');
      expect(e, isNotNull, reason: 'nothing was emptied and nobody was told');
      expect(e, isNot(isA<TimeoutException>()));
    },
  );

  test('the store cannot open because it is busy: the same', () async {
    final first = open();
    await DriftSendQueueStore(first)
        .save('owner-1', [queued('q1'), queued('q2')]);
    await first.close();
    final raw = lockFile();
    final s = open();
    final e = await clearError(s);
    free(raw);
    expect(await waiting(s), [
      'q1',
      'q2',
    ], reason: 'fixture: nothing was emptied');
    expect(e, isNotNull, reason: 'nothing was emptied and nobody was told');
    expect(e, isNot(isA<TimeoutException>()));
  });

  test('control: the store is free: the line is empty, no error, also after a failed try', () async {
    final s = open();
    await DriftSendQueueStore(s).save('owner-1', [queued('q1'), queued('q2')]);
    final raw = lockFile();
    final e = await clearError(s);
    free(raw);
    printOnFailure('the try while busy ended with: $e');
    expect(await waiting(s), [
      'q1',
      'q2',
    ], reason: 'still queued after failed clear');

    expect(await clearError(s), isNull, reason: 'the store is free');
    expect(await waiting(s), [], reason: 'queue emptied after free');
  });
}
