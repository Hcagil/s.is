import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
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

Message row(String id, {int t = 0, String? seal}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: 'secret',
  createdAt: at(t),
  sealed: seal,
);

final real64 = 'ab' * 32;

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

  Future<DateTime?> heldAfterReopen(DriftMessageStore s) async {
    await s.close();
    return codes(open()).heldSince('c1');
  }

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
      [row('seed', t: 100)],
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

  for (final MapEntry(key: name, value: write) in roads.entries) {
    test('$name: a sealed row leaves the mark, read after a reopen', () async {
      final s = open();
      await seed(s);
      await write(s, [row('a', t: 5, seal: real64)]);
      final since = await heldAfterReopen(s);
      expect(since, isNotNull);
      expect(since!.isAtSameMomentAs(at(5)), isTrue);
    });

    test(
      '$name: the earliest sealed time wins, a later call never moves it',
      () async {
        final s = open();
        await seed(s);
        await write(s, [
          row('late', t: 9, seal: real64),
          row('early', t: 3, seal: real64),
        ]);
        await write(s, [row('newer', t: 20, seal: real64)]);
        final since = await heldAfterReopen(s);
        expect(since, isNotNull);
        expect(since!.isAtSameMomentAs(at(3)), isTrue);
      },
    );

    test('$name: a plain row and the not known seals leave no mark', () async {
      final s = open();
      await seed(s);
      await write(s, [
        row('p', t: 5),
        row('u1', t: 6, seal: notKnownSeal),
        row('u2', t: 7, seal: notKnownFreshSeal),
        row('u3', t: 8, seal: notKnownOutsideSeal),
      ]);
      expect(
        [for (final m in await s.newest('c1')) m.id],
        contains('p'),
        reason: 'setup: saved',
      );
      expect(await heldAfterReopen(s), isNull);
    });

    test('$name: the mark cannot be written: the row is not saved', () async {
      final s = open();
      await seed(s);
      await s.close();
      final tables = await grownBy(
        (x) async => codes(x).markHeld('probe', at(1)),
      );
      expect(tables, isNotEmpty, reason: 'setup');
      block(tables);
      final again = open();
      try {
        await write(again, [row('a', t: 5, seal: real64)]);
      } catch (_) {}
      expect(
        [for (final m in await again.newest('c1')) m.id],
        ['seed'],
        reason: 'the private text was saved while its mark could not be',
      );
    });
  }
}
