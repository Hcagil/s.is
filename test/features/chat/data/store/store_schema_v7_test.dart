import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_read_mark_store.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/chat/domain/read_marks.dart';

import 'store_harness.dart';
import '../../../../support/store_asked.dart';

List<(String, bool, DateTime?, DateTime?)> rows(List<ReadMark> marks) =>
    [for (final m in marks) (m.userId, m.shares, m.readAt, m.deliveredAt)]
      ..sort((a, b) => a.$1.compareTo(b.$1));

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

  DateTime ms(int n) => DateTime.utc(2026, 3, 1, 9, n);

  final marks = [
    ReadMark(userId: 'u2', shares: true, readAt: ms(3), deliveredAt: ms(4)),
    const ReadMark(userId: 'u3', shares: false),
  ];

  test('A. new store has user_version 8 and both tables', () async {
    final s = messages();
    final version = await s.run<int>(-1, (db) async {
      final r = await db.customSelect('PRAGMA user_version').getSingle();
      return r.read<int>('user_version');
    });
    expect(version, 8);
    final tableSet = await tables(s);
    expect(tableSet.contains('backup_sent'), isTrue);
    expect(tableSet.contains('backup_saved'), isTrue);
  });

  test('B. upgrade from 6 keeps data', () async {
    final s = messages();
    await s.reconcilePage(
      'c1',
      [sent('m1', 'body1', 'hash1'), sent('m2', 'body2', 'hash2')],
      asked: await s.heldIds('c1'),
      reachedStart: true,
    );
    await s.saveCursor(ChangeCursor(at(2), 'm2'));
    await DriftChatListSnapshotStore(s)
        .save('owner-1', const [Conversation(id: 'c1', title: 'Aile')]);
    await DriftReadMarkStore(s).save('c1', marks);
    await DriftOlmPickleStore(s).save('pickle-v2');
    final names = (await tables(s))
        .where(
          (n) =>
              !n.startsWith('sqlite_') &&
              n != 'backup_sent' &&
              n != 'backup_saved' &&
              n != 'backup_skipped',
        )
        .toList();
    final Map<String, List<String>> before = {};
    for (final name in names) {
      before[name] = await q(s, 'SELECT * FROM "$name"');
    }
    expect(before['messages'], hasLength(2));
    await toV6(s);
    await s.close();

    final s3 = messages();
    final Map<String, List<String>> after = {};
    for (final name in names) {
      after[name] = await q(s3, 'SELECT * FROM "$name"');
    }
    final version = await s3.run<int>(-1, (db) async {
      final r = await db.customSelect('PRAGMA user_version').getSingle();
      return r.read<int>('user_version');
    });
    expect(version, 8);
    expect(before, equals(after));
    expect(
      await tables(s3),
      containsAll(['backup_sent', 'backup_saved', 'backup_skipped']),
    );
    expect(await q(s3, 'SELECT * FROM backup_sent'), isEmpty);
    expect(await q(s3, 'SELECT * FROM backup_saved'), isEmpty);
  });

  test('C. half done upgrade: backup_sent preserved', () async {
    final s = messages();
    await s.upsertAll([sent('m1', 'x', 'a' * 64)]);
    await sql(s, 'PRAGMA user_version = 6');
    await s.close();

    final s2 = messages();
    final version = await s2.run<int>(-1, (db) async {
      final r = await db.customSelect('PRAGMA user_version').getSingle();
      return r.read<int>('user_version');
    });
    expect(version, 8);
    final backup = await q(s2, 'SELECT * FROM backup_sent');
    expect(backup.length, 1);
    final newest = await s2.newest('c1');
    expect(newest.map((m) => m.id), ['m1']);
  });

  test('D. half done upgrade with one table missing', () async {
    final s = messages();
    await s.upsertAll([sent('m1', 'x', 'a' * 64)]);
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
    await sql(s, 'DROP TABLE IF EXISTS backup_saved');
    await sql(s, 'DROP TABLE IF EXISTS backup_skipped');
    await sql(s, 'PRAGMA user_version = 6');
    await s.close();

    final s2 = messages();
    final version = await s2.run<int>(-1, (db) async {
      final r = await db.customSelect('PRAGMA user_version').getSingle();
      return r.read<int>('user_version');
    });
    expect(version, 8);
    final tableSet = await tables(s2);
    expect(tableSet.contains('backup_sent'), isTrue);
    expect(tableSet.contains('backup_saved'), isTrue);
    final backup = await q(s2, 'SELECT * FROM backup_sent');
    expect(backup.length, 1);
  });

  test('E. upsertAll with hash writes, without hash does not', () async {
    final s = messages();
    await s.upsertAll([sent('m2', 'x', 'hash')]);
    await s.upsertAll([sent('m2', 'y', null)]);
    final backup = await q(s, 'SELECT * FROM backup_sent');
    expect(backup.length, 1);
    expect(backup.first.contains('hash'), isTrue);
  });

  test('F. encrypted body with hash writes no row', () async {
    final s = messages();
    await s.upsertAll([sent('m3', '🔒 Encrypted message', 'hash')]);
    final backup = await q(s, 'SELECT * FROM backup_sent');
    expect(backup, isEmpty);
  });

  test('G. DELETE FROM messages leaves backup_sent empty', () async {
    final s = messages();
    await s.upsertAll([sent('m1', 'x', 'a' * 64)]);
    await sql(s, "DELETE FROM messages WHERE id='m1'");
    final backup = await q(s, 'SELECT * FROM backup_sent');
    expect(backup, isEmpty);
  });

  test('H. trigger abort prevents insert', () async {
    final s = messages();
    await sql(
      s,
      'CREATE TRIGGER boom BEFORE INSERT ON backup_sent BEGIN SELECT RAISE(ABORT,"boom"); END;',
    );
    try {
      await s.upsertAll([sent('m5', 'x', 'a' * 64)]);
    } catch (_) {}
    final msgs = await q(s, 'SELECT id FROM messages');
    expect(msgs.where((r) => r.contains('m5')), isEmpty);
    final backup = await q(s, 'SELECT * FROM backup_sent');
    expect(backup, isEmpty);
  });
}
