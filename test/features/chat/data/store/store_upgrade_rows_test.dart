import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'store_harness.dart';
import 'fill_rows.dart';
import '../../../../support/store_asked.dart';

Future<Set<String>> tables(DriftMessageStore s) =>
    s.run<Set<String>>({}, (db) async {
      final rows = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
          .get();
      return {for (final r in rows) r.read<String>('name')};
    });

Future<void> sql(DriftMessageStore s, String q) =>
    s.run<void>(null, (db) async {
      await db.customStatement(q);
    }, write: true);

Future<List<String>> q(DriftMessageStore s, String query) =>
    s.run<List<String>>(
      [],
      (db) async => [
        for (final r in await db.customSelect(query).get()) r.data.toString(),
      ],
    );

Message sent(String id, String body, String? hash) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u1',
  body: body,
  createdAt: at(1),
  sentHash: hash,
);

Future<void> toV6(DriftMessageStore s) async {
  final triggers = await s.run<List<String>>([], (db) async {
    final rows = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='trigger' AND sql LIKE '%backup_%'",
        )
        .get();
    return [for (final r in rows) r.read<String>('name')];
  });
  for (final t in triggers) {
    await sql(s, 'DROP TRIGGER IF EXISTS "$t"');
  }
  await sql(s, 'DROP TABLE IF EXISTS backup_sent');
  await sql(s, 'DROP TABLE IF EXISTS backup_saved');
  await sql(s, 'DROP TABLE IF EXISTS backup_skipped');
  await sql(s, 'PRAGMA user_version = 6');
}

Future<List<String>> kinds(DriftMessageStore s) async => (await tables(s))
    .where(
      (n) =>
          !n.startsWith('sqlite_') &&
          !n.contains('fts') &&
          n != 'backup_sent' &&
          n != 'backup_saved' &&
          n != 'backup_skipped',
    )
    .toList();

void main() {
  late StoreHarness h;
  late String key;
  final opened = <DriftMessageStore>[];

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    opened.clear();
    addTearDown(() async {
      for (final s in opened) {
        await s.close();
      }
    });
  });

  DriftMessageStore messages([String owner = 'owner-1']) {
    final s = h.open(owner: owner, key: key);
    opened.add(s);
    return s;
  }

  test('upgrade from 6 keeps a row of every kind', () async {
    final s = messages();
    await s.reconcilePage(
      'c1',
      [sent('m1', 'body1', 'hash1'), sent('m2', 'body2', 'hash2')],
      asked: await s.heldIds('c1'),
      reachedStart: true,
    );
    final names = await kinds(s);
    await fillEmptyTables(s, names);
    final Map<String, List<String>> before = {};
    for (final n in names) {
      before[n] = await q(s, 'SELECT * FROM "$n"');
    }
    for (final n in names) {
      expect(before[n], isNotEmpty, reason: n);
    }
    await toV6(s);
    await s.close();

    final s2 = messages();
    for (final n in names) {
      expect(await q(s2, 'SELECT * FROM "$n"'), before[n], reason: n);
    }
    expect(
      await tables(s2),
      containsAll(['backup_sent', 'backup_saved', 'backup_skipped']),
    );
    expect(await q(s2, 'PRAGMA user_version'), ['{user_version: 8}']);
  });

  test('upgrade 3 to 7', () async {
    final s = messages();
    await s.reconcilePage(
      'c1',
      [sent('m1', 'body1', 'hash1'), sent('m2', 'body2', 'hash2')],
      asked: await s.heldIds('c1'),
      reachedStart: true,
    );
    final names = await kinds(s);
    await fillEmptyTables(s, names);
    final Map<String, List<String>> before = {};
    for (final n in names) {
      before[n] = await q(s, 'SELECT * FROM "$n"');
    }
    await toV6(s);
    // drop push_inbox and reaction_plains triggers and tables
    final triggers = await s.run<List<String>>([], (db) async {
      final rows = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='trigger' AND sql LIKE '%push_inbox%'",
          )
          .get();
      return [for (final r in rows) r.read<String>('name')];
    });
    for (final t in triggers) {
      await sql(s, 'DROP TRIGGER IF EXISTS "$t"');
    }
    await sql(s, 'DROP TABLE IF EXISTS push_inbox');
    await sql(s, 'DROP TABLE IF EXISTS reaction_plains');
    await sql(s, 'PRAGMA user_version = 3');
    await s.close();

    final s2 = messages();
    for (final n in names) {
      if (n == 'push_inbox' || n == 'reaction_plains') continue;
      expect(await q(s2, 'SELECT * FROM "$n"'), before[n], reason: n);
    }
    expect(await tables(s2), containsAll(['push_inbox', 'reaction_plains']));
    expect(await q(s2, 'PRAGMA user_version'), ['{user_version: 8}']);
  });
}
