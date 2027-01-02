import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

// Rows removed by the later check of upsertAll leave nothing behind.
import 'store_harness.dart' show StoreHarness, at;

/// Helper to create a message received from another user.
Message got(String id, {int t = 0, String conv = 'c1'}) => Message(
  id: id,
  conversationId: conv,
  senderId: 'bob',
  body: 'theirs',
  createdAt: at(t),
  sealed: 'ab' * 32,
);

/// Helper to create a message sent by the owner.
Message sent(String id, {int t = 0, String conv = 'c1'}) => Message(
  id: id,
  conversationId: conv,
  senderId: 'me',
  body: 'mine',
  createdAt: at(t),
  sentHash: 'cd' * 32,
);

/// A query interceptor that can run a function between steps of a write.
class _Between extends QueryInterceptor {
  Future<void> Function()? during;
  Zone zone = Zone.current;
  int fired = 0;
  Future<void>? started;
  bool Function() when = () => true;
  bool finished = false;

  Future<void> _gate() async {
    final d = during;
    if (d == null || !when()) return;
    during = null;
    fired++;
    final f = zone.run(d);
    started = f;
    await f
        .then((_) => finished = true)
        .timeout(const Duration(seconds: 2), onTimeout: () => false);
  }

  @override
  Future<bool> ensureOpen(QueryExecutor e, QueryExecutorUser u) async {
    if (e is TransactionExecutor) await _gate();
    return super.ensureOpen(e, u);
  }

  @override
  Future<void> runBatched(QueryExecutor e, BatchedStatements s) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runBatched(e, s);
  }

  @override
  Future<int> runInsert(QueryExecutor e, String sql, List<Object?> a) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runInsert(e, sql, a);
  }

  @override
  Future<void> runCustom(
    QueryExecutor e,
    String sql, [
    List<Object?> a = const [],
  ]) async {
    if (e is! TransactionExecutor) await _gate();
    return super.runCustom(e, sql, a);
  }
}

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);

  @override
  Future<void> delete() async {}
}

void main() {
  late StoreHarness h;
  late String key;
  late _Between between;
  late DriftMessageStore store;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    between = _Between();
    store = DriftMessageStore(
      ownerId: 'me',
      file: () async => h.file,
      key: () async => key,
      deleteKey: () async {},
      interceptor: between,
    );
    addTearDown(store.close);
  });

  /// Open a store with the same key and owner.
  DriftMessageStore open() {
    final s = h.open(owner: 'me', key: key);
    addTearDown(s.close);
    return s;
  }

  /// Security code store helper.
  DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  /// Open the raw sqlite3 database.
  sql.Database rawOpen() {
    final db = sql.sqlite3.open(h.file.path);
    db.execute("PRAGMA key = \"x'$key'\";");
    return db;
  }

  /// Check if a row with the given id exists in the raw database.
  bool rawHas(String id) {
    final db = rawOpen();
    try {
      final n =
          db
                  .select("SELECT count(*) AS n FROM messages WHERE id = '$id'")
                  .single['n']
              as int;
      return n > 0;
    } on sql.SqliteException {
      return false;
    } finally {
      db.close();
    }
  }

  /// Check if any table contains the given value.
  bool anywhere(String value) {
    final db = rawOpen();
    try {
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type='table'",
      )) {
        final name = r['name'] as String;
        final rows = db.select('SELECT * FROM "$name"');
        for (final row in rows) {
          for (final cell in row.values) {
            final text = cell is List<int>
                ? cell.map((b) => b.toRadixString(16).padLeft(2, '0')).join()
                : '$cell';
            if (text.contains(value)) return true;
          }
        }
      }
      return false;
    } finally {
      db.close();
    }
  }

  /// Helper to get the private mark time.
  Future<DateTime?> heldSince(DriftMessageStore s, String conv) =>
      codes(s).heldSince(conv);

  group('a row removed by the later check leaves no private mark and no backup hash', () {
    final rows = [
      ('received', got('r', t: 3), 'ab' * 32),
      ('sent', sent('s', t: 7), 'cd' * 32),
    ];

    for (final (label, row, hash) in rows) {
      test('$label: kept row leaves its hash and its mark', () async {
        await store.upsertAll([row]);
        await store.close();
        expect(anywhere(hash), isTrue);
        final again = open();
        expect(await heldSince(again, 'c1'), isNotNull);
      });

      for (final how in {
        'hidden': () => store.remove(row.id),
        'vanished': () => store.markVanished(row.id, 'c1'),
        'chat deleted': () => store.deleteConversation('c1'),
      }.entries) {
        test('$label, ${how.key} during the write', () async {
          await store.newest('c1'); // open first
          between.zone = Zone.current;
          between.during = how.value;
          await store.upsertAll([row]);
          expect(between.fired, 1, reason: 'fixture');
          await between.started;
          expect(await store.newest('c1'), isEmpty, reason: 'row is back');
          await store.close();
          expect(anywhere(hash), isFalse, reason: 'backup hash left');
          final again = open();
          expect(
            await heldSince(again, 'c1'),
            isNull,
            reason: 'private mark left',
          );
        });
      }
    }
  });

  test(
    'a chat deleted between the two steps of one upsertAll does not come back',
    () async {
      await store.newest('c1');
      var receivedAlready = true;
      between.zone = Zone.current;
      between.when = () => rawHas('s');
      between.during = () {
        receivedAlready = rawHas('r');
        return store.deleteConversation('c1');
      };
      await store.upsertAll([sent('s', t: 7), got('r', t: 3)]);
      expect(
        between.fired,
        1,
        reason: 'fixture: the delete ran after the sent step',
      );
      expect(
        between.finished,
        isTrue,
        reason: 'fixture: delete done before the next step',
      );
      expect(
        receivedAlready,
        isFalse,
        reason: 'fixture: received not yet written',
      );
      expect(await store.newest('c1'), isEmpty, reason: 'back in the chat');
      await store.close();
      expect(
        anywhere('ab' * 32),
        isFalse,
        reason: 'hash of the received row left',
      );
      final again = open();
      expect(await again.newest('c1'), isEmpty, reason: 'back after a restart');
    },
  );
}
