import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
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

sql.Database rawOpen(StoreHarness h, String key) {
  final db = sql.sqlite3.open(h.file.path);
  db.execute("PRAGMA key = \"x'$key'\";");
  return db;
}

Map<String, int> counts(StoreHarness h, String key) {
  final db = rawOpen(h, key);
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
  StoreHarness h,
  String key,
  Future<void> Function(DriftMessageStore s) write,
) async {
  var s = h.open(owner: 'me', key: key);
  await s.newest('c1');
  await s.close();
  final before = counts(h, key);
  s = h.open(owner: 'me', key: key);
  await write(s);
  await s.close();
  final after = counts(h, key);
  return [
    for (final t in after.keys)
      if (after[t]! > (before[t] ?? 0)) t,
  ];
}

void block(
  StoreHarness h,
  String key,
  List<String> tables, {
  String when = '',
}) {
  final db = rawOpen(h, key);
  for (final t in tables) {
    for (final op in ['INSERT', 'UPDATE']) {
      db.execute(
        'CREATE TRIGGER block_${op}_$t BEFORE $op ON "$t" $when BEGIN SELECT RAISE(ABORT, \'blocked\'); END',
      );
    }
  }
  db.close();
}

DriftMessageStore open(StoreHarness h, String key) {
  final s = h.open(owner: 'me', key: key);
  addTearDown(s.close);
  return s;
}

DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
  store: s,
  sessions: OlmKeyEngine(),
  pickleKey: _PickleKey(),
);

final hash = 'cd' * 32;

Message sent(String id, {int t = 0, String? sentHash}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'me',
  body: 'my words',
  createdAt: at(t),
  sentHash: sentHash,
);

void main() {
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  test('S1 a sent private row leaves the mark, read after a reopen', () async {
    final s = open(h, key);
    await s.upsertAll([sent('a', t: 5, sentHash: hash)]);
    await s.close();
    final s2 = open(h, key);
    expect((await s2.newest('c1')).single.body, 'my words', reason: 'setup');
    final since = await codes(s2).heldSince('c1');
    expect(
      since,
      isNotNull,
      reason: 'the sent private text was saved without its mark',
    );
    expect(since!.isAtSameMomentAs(at(5)), isTrue);
  });

  test('S2 sent rows in the wrong order keep the earliest time', () async {
    final s = open(h, key);
    await s.upsertAll([
      sent('late', t: 9, sentHash: hash),
      sent('early', t: 3, sentHash: hash),
    ]);
    await s.close();
    final since = await codes(open(h, key)).heldSince('c1');
    expect(since, isNotNull);
    expect(since!.isAtSameMomentAs(at(3)), isTrue);
  });

  test('S3 an own plain sent row leaves no mark', () async {
    final s = open(h, key);
    await s.upsertAll([sent('p', t: 5)]);
    await s.close();
    expect(await codes(open(h, key)).heldSince('c1'), isNull);
  });

  test('S4 the mark cannot be written: the sent row is still saved', () async {
    final tables = await grownBy(
      h,
      key,
      (x) async => codes(x).markHeld('probe', at(1)),
    );
    expect(tables, isNotEmpty, reason: 'setup');
    block(h, key, tables);
    final s = open(h, key);
    try {
      await s.upsertAll([sent('a', t: 5, sentHash: hash)]);
    } catch (_) {}
    expect(
      [for (final m in await s.newest('c1')) m.id],
      ['a'],
      reason: 'the only readable copy of the sent text was lost',
    );
  });
}
