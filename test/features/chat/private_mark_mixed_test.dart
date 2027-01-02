import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/store_asked.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

Message got(String id, {int t = 0, String conv = 'c1'}) => Message(
  id: id,
  conversationId: conv,
  senderId: 'bob',
  body: 'theirs',
  createdAt: at(t),
  sealed: 'ab' * 32,
);

Message sent(String id, {int t = 0, String conv = 'c1'}) => Message(
  id: id,
  conversationId: conv,
  senderId: 'me',
  body: 'mine',
  createdAt: at(t),
  sentHash: 'cd' * 32,
);

void main() {
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  DriftMessageStore open() {
    final s = h.open(owner: 'me', key: key);
    addTearDown(s.close);
    return s;
  }

  DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  sql.Database rawOpen() {
    final db = sql.sqlite3.open(h.file.path);
    db.execute("PRAGMA key = \"x'$key'\";");
    return db;
  }

  Map<String, int> counts() {
    final db = rawOpen();
    try {
      return {
        for (final r in db.select(
          "select name from sqlite_master where type='table'",
        ))
          r['name'] as String:
              db.select('select count(*) as n from "${r['name']}"').single['n']
                  as int,
      };
    } finally {
      db.close();
    }
  }

  Future<List<String>> grownBy(
    Future<void> Function(DriftMessageStore s) write,
  ) async {
    var s = open();
    await s.newest('c1');
    await s.close();
    final before = counts();
    s = open();
    await write(s);
    await s.close();
    final after = counts();
    return [
      for (final t in after.keys)
        if (after[t]! > (before[t] ?? 0)) t,
    ];
  }

  void block(List<String> tables, {String when = ''}) {
    final db = rawOpen();
    for (final t in tables) {
      for (final op in ['INSERT', 'UPDATE']) {
        db.execute(
          'CREATE TRIGGER block_${op}_$t BEFORE $op ON "$t" $when BEGIN SELECT RAISE(ABORT, \'blocked\'); END',
        );
      }
    }
    db.close();
  }

  Future<void> seed(DriftMessageStore s) async {
    await s.reconcilePage(
      'c1',
      [
        Message(
          id: 'seed',
          conversationId: 'c1',
          senderId: 'bob',
          body: 'plain',
          createdAt: at(100),
        ),
      ],
      asked: await s.heldIds('c1'),
      reachedStart: false,
    );
  }

  final roads =
      <String, Future<void> Function(DriftMessageStore, List<Message>)>{
        'reconcilePage': (s, rows) async {
          await s.reconcilePage(
            'c1',
            rows,
            asked: await s.heldIds('c1'),
            reachedStart: false,
          );
        },
        'extendOlder': (s, rows) async {
          await s.extendOlder('c1', rows, reachedStart: true);
        },
      };

  Future<List<String>> idsIn(DriftMessageStore s, String conv) async =>
      [for (final m in await s.newest(conv)) m.id]..sort();

  Future<void> expectMark(DriftMessageStore s, String conv, int t) async {
    final since = await codes(s).heldSince(conv);
    expect(since, isNotNull, reason: 'no mark for $conv');
    expect(
      since!.isAtSameMomentAs(at(t)),
      isTrue,
      reason: 'mark of $conv is $since',
    );
  }

  Future<void> blockMark() async {
    final tables = await grownBy(
      (x) async => codes(x).markHeld('probe', at(1)),
    );
    expect(tables, isNotEmpty, reason: 'setup');
    block(tables);
  }

  for (final sentFirst in [true, false]) {
    for (final other in ['c1', 'c2']) {
      List<Message> list() {
        final a = sent('s', t: 7);
        final b = got('r', t: 3, conv: other);
        return sentFirst ? [a, b] : [b, a];
      }

      final label =
          '${sentFirst ? 'sent first' : 'received first'}, ${other == 'c1' ? 'same chat' : 'two chats'}';

      test('mixed $label, mark writable: both saved, earliest time', () async {
        var s = open();
        await s.upsertAll(list());
        await s.close();
        s = open();
        if (other == 'c1') {
          expect(await idsIn(s, 'c1'), ['r', 's']);
          await expectMark(s, 'c1', 3);
        } else {
          expect(await idsIn(s, 'c1'), ['s']);
          expect(await idsIn(s, 'c2'), ['r']);
          await expectMark(s, 'c1', 7);
          await expectMark(s, 'c2', 3);
        }
      });

      test(
        'mixed $label, mark not writable: sent saved, received not',
        () async {
          await blockMark();
          final s = open();
          try {
            await s.upsertAll(list());
          } catch (_) {}
          if (other == 'c1') {
            expect(await idsIn(s, 'c1'), ['s']);
          } else {
            expect(await idsIn(s, 'c1'), ['s']);
            expect(await idsIn(s, 'c2'), isEmpty);
          }
        },
      );
    }
  }

  for (final MapEntry(key: name, value: write) in roads.entries) {
    test('$name: a sent row leaves the mark, read after a reopen', () async {
      var s = open();
      await seed(s);
      await write(s, [sent('a', t: 5)]);
      await s.close();
      s = open();
      await expectMark(s, 'c1', 5);
    });

    test('$name: mark not writable, only sent rows: they are saved', () async {
      var s = open();
      await seed(s);
      await s.close();
      await blockMark();
      s = open();
      try {
        await write(s, [sent('a', t: 5), sent('b', t: 6)]);
      } catch (_) {}
      expect(await idsIn(s, 'c1'), ['a', 'b', 'seed']);
    });
  }
}
