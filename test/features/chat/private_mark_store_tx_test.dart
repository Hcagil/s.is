import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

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

  test('A1 a sealed row saves the mark, read after a reopen', () async {
    final s = open();
    await s.upsertAll([row('a', t: 5, seal: real64)]);
    await s.close();
    final s2 = open();
    expect((await s2.newest('c1')).single.body, 'secret', reason: 'setup');
    final since = await codes(s2).heldSince('c1');
    expect(
      since,
      isNotNull,
      reason: 'the private text was saved without its mark',
    );
    expect(since!.isAtSameMomentAs(at(5)), isTrue);
  });

  test('A2 rows in the wrong order keep the earliest time', () async {
    final s = open();
    await s.upsertAll([
      row('late', t: 9, seal: real64),
      row('early', t: 3, seal: real64),
    ]);
    final since = await heldAfterReopen(s);
    expect(since, isNotNull);
    expect(since!.isAtSameMomentAs(at(3)), isTrue);
  });

  test(
    'A3 an earlier sealed row lowers it, a later one never moves it',
    () async {
      final s = open();
      await s.upsertAll([row('r1', t: 5, seal: real64)]);
      await s.upsertAll([row('r2', t: 2, seal: real64)]);
      await s.upsertAll([row('r3', t: 8, seal: real64)]);
      final since = await heldAfterReopen(s);
      expect(since, isNotNull);
      expect(since!.isAtSameMomentAs(at(2)), isTrue);
    },
  );

  test('C1 a plain row leaves no mark', () async {
    final s = open();
    await s.upsertAll([row('plain')]);
    expect(await heldAfterReopen(s), isNull);
  });

  for (final seal in [notKnownSeal, notKnownFreshSeal, notKnownOutsideSeal]) {
    test('C2 the seal $seal leaves no mark', () async {
      final s = open();
      await s.upsertAll([row('s', seal: seal)]);
      expect(await heldAfterReopen(s), isNull);
    });
  }

  test('probe: the reader sees a mark that was written', () async {
    final s = open();
    await codes(s).markHeld('c1', at(1));
    final since = await heldAfterReopen(s);
    expect(since, isNotNull);
    expect(since!.isAtSameMomentAs(at(1)), isTrue);
  });

  test('D the wipe of the account leaves no mark', () async {
    final s = open();
    await s.upsertAll([row('a', t: 5, seal: real64)]);
    await codes(s).markHeld('c1', at(1));
    expect(await codes(s).heldSince('c1'), isNotNull, reason: 'setup');
    await s.clear();
    expect(await codes(open()).heldSince('c1'), isNull);
  });

  test(
    'A4 the mark cannot be written: the sealed row is not saved either',
    () async {
      final tables = await grownBy(
        (s) async => codes(s).markHeld('probe', at(1)),
      );
      expect(tables, isNotEmpty, reason: 'setup');
      block(tables);
      final s = open();
      try {
        await s.upsertAll([row('a', t: 5, seal: real64)]);
      } catch (_) {}
      expect(
        await s.newest('c1'),
        isEmpty,
        reason: 'the private text was saved while its mark could not be',
      );
    },
  );

  test('C3 the row write fails: neither row nor mark', () async {
    final tables = await grownBy((s) => s.upsertAll([row('probe')]));
    expect(tables, isNotEmpty, reason: 'setup');
    expect(tables, contains('messages'), reason: 'setup');
    block(['messages'], when: "WHEN NEW.id = 'boom'");
    final s = open();
    await expectLater(
      s.upsertAll([
        row('a', t: 5, seal: real64),
        row('boom', t: 6, seal: real64),
      ]),
      throwsA(anything),
    );
    expect([for (final m in await s.newest('c1')) m.id], ['probe']);
    expect(await codes(s).heldSince('c1'), isNull);
  });
}
