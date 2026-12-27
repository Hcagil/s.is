import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/domain/backup_server.dart';
import 'package:sis/features/chat/data/store/drift_backup_source.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'store_harness.dart';

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore store;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    store = h.open(owner: 'owner-1', key: key);
    addTearDown(store.close);
  });

  // Helpers
  Message own(String id, int n) => Message(
    id: id,
    conversationId: 'c1',
    senderId: 'owner-1',
    body: 'b$id',
    createdAt: at(n),
    sentHash: 'a' * 64,
  );

  Message received(String id, int n) => Message(
    id: id,
    conversationId: 'c1',
    senderId: 'u2',
    body: 'b$id',
    createdAt: at(n),
    sealed: 'b' * 64,
  );

  Future<void> sql(String q) => store.run<void>(null, (db) async {
    await db.customStatement(q);
  }, write: true);

  Future<List<BackupItem>> list({int limit = 50}) => DriftBackupSource(
    store,
  ).pending(BackupRowKind.message, me: 'owner-1', version: null, limit: limit);

  test('upsertAll with broken rows', () async {
    await store.upsertAll([
      own('m1', 1),
      own('m2', 2),
      received('m3', 3),
      own('m4', 4),
    ]);
    await sql("UPDATE messages SET extra = '{' WHERE id IN ('m2','m3')");
    final r = await list();
    final ids = r.map((i) => i.message).toList();
    expect(ids.toSet(), equals({'m1', 'm2', 'm3', 'm4'}));
    final broken = r.where((i) => i.broken).map((i) => i.message).toSet();
    expect(broken, equals({'m2', 'm3'}));
  });

  test('pagination with limit 1', () async {
    await store.upsertAll([
      own('m1', 1),
      own('m2', 2),
      received('m3', 3),
      own('m4', 4),
    ]);
    final seen = <String>{};
    BackupItem? after;
    for (var i = 0; i < 10; i++) {
      final r = await DriftBackupSource(store).pending(
        BackupRowKind.message,
        me: 'owner-1',
        version: null,
        limit: 1,
        after: after,
      );
      if (r.isEmpty) break;
      for (final item in r) {
        seen.add(item.message);
        after = item;
      }
    }
    expect(seen, equals({'m1', 'm2', 'm3', 'm4'}));
  });

  test('missing backup_skipped table', () async {
    await store.upsertAll([own('m1', 1)]);
    await sql('DROP TABLE backup_skipped');
    await expectLater(list(), throwsA(anything));
  });

  test('store closed', () async {
    await store.upsertAll([own('m1', 1)]);
    await store.close();
    await expectLater(list(), throwsA(anything));
  });
}
