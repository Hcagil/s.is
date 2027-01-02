// The printed scan counts are the evidence a red run shows.
// ignore_for_file: avoid_print
import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'store_harness.dart';

/// Counts full scans of stored photo rows.
class ScanCounter extends QueryInterceptor {
  bool on = false;
  int scans = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (!on) return rows;
    int bystanderCount = 0;
    for (final row in rows) {
      for (final v in row.values) {
        final str = v is List<int>
            ? String.fromCharCodes(v)
            : v?.toString() ?? '';
        if (str.contains('bystander/')) {
          bystanderCount++;
          break;
        }
      }
    }
    if (bystanderCount >= 20) {
      scans++;
    }
    return rows;
  }
}

/// Helper to create a photo message.
Message photo(
  String id,
  int t, {
  String conv = 'c1',
  String? path,
  MessageDeletion? deletion,
}) {
  return Message(
    id: id,
    conversationId: conv,
    senderId: 'u2',
    body: '',
    createdAt: at(t),
    attachmentPath: path,
    deletion: deletion,
  );
}

void main() {
  late DriftMessageStore store;
  late ScanCounter counter;
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    counter = ScanCounter();
    store = DriftMessageStore(
      ownerId: 'u1',
      file: () async => h.file,
      key: () async => key,
      deleteKey: () async {},
      interceptor: counter,
    );
    addTearDown(store.close);
    // Prepopulate with 20 bystander photos to ensure the counter logic works.
    await store.upsertAll([
      for (var i = 0; i < 20; i++)
        photo('b$i', i, conv: 'c2', path: 'bystander/$i.png'),
    ]);
  });

  test('reconcilePage: 5 rows replaced by deleted ones and 5 dropped scan the stored photos at most once', () async {
    await store.upsertAll([
      for (var i = 0; i < 10; i++) photo('m$i', 100 + i, path: 'c1/m$i.png'),
    ]);
    final asked = await store.messageIds('c1');
    counter.on = true;
    await store.reconcilePage(
      'c1',
      [
        for (var i = 5; i < 10; i++)
          photo('m$i', 100 + i, deletion: MessageDeletion.placeholder),
      ],
      asked: asked,
      reachedStart: true,
    );
    counter.on = false;
    expect(await store.messageIds('c1'), {
      'm5',
      'm6',
      'm7',
      'm8',
      'm9',
    }, reason: 'fixture: 5 replaced, 5 dropped');
    print('reconcilePage scans: ${counter.scans}');
    expect(
      counter.scans,
      greaterThanOrEqualTo(1),
      reason: 'fixture: the counter sees the scan',
    );
    expect(
      counter.scans,
      lessThanOrEqualTo(1),
      reason: 'one scan of all stored photo rows per page',
    );
  });

  test('control: one removed photo message is one scan', () async {
    await store.upsertAll([photo('one', 100, path: 'c1/one.png')]);
    counter.on = true;
    await store.remove('one');
    counter.on = false;
    print('remove scans: ${counter.scans}');
    expect(counter.scans, 1);
  });

  test('extendOlder: 5 older rows replaced by deleted ones scan the stored photos at most once', () async {
    await store.reconcilePage(
      'c1',
      [photo('s1', 200)],
      asked: await store.messageIds('c1'),
      reachedStart: false,
    );
    await store.upsertAll([
      for (var i = 0; i < 5; i++) photo('m$i', 100 + i, path: 'c1/m$i.png'),
    ]);
    counter.on = true;
    await store.extendOlder('c1', [
      for (var i = 0; i < 5; i++)
        photo('m$i', 100 + i, deletion: MessageDeletion.placeholder),
    ], reachedStart: false);
    counter.on = false;
    expect(
      (await store.newest('c1', limit: 100)).where((m) => m.deletion != null),
      hasLength(5),
      reason: 'fixture: 5 replaced',
    );
    print('extendOlder scans: ${counter.scans}');
    expect(
      counter.scans,
      greaterThanOrEqualTo(1),
      reason: 'fixture: the counter sees the scan',
    );
    expect(
      counter.scans,
      lessThanOrEqualTo(1),
      reason: 'one scan of all stored photo rows per page',
    );
  });

  test('control: 5 grey lines in one page write are one scan', () async {
    await store.upsertAll([
      for (var i = 0; i < 5; i++) photo('m$i', 100 + i, path: 'c1/m$i.png'),
    ]);
    counter.on = true;
    await store.upsertAll([
      for (var i = 0; i < 5; i++)
        photo('m$i', 100 + i, deletion: MessageDeletion.placeholder),
    ]);
    counter.on = false;
    print('upsertAll grey lines scans: ${counter.scans}');
    expect(counter.scans, 1);
  });
}
