import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

final real64 = 'ab' * 32;

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore app;
  final opened = <DriftMessageStore>[];

  DriftMessageStore open({String owner = 'u1'}) {
    final s = h.open(owner: owner, key: key);
    opened.add(s);
    return s;
  }

  String write({
    String? path,
    String? keyHex,
    String conv = 'c9',
    String id = 'n1',
    String peer = 'u2',
    String body = 'secret',
    int budget = 3000,
    int t = 5,
  }) => writePushInbox(
    path: path ?? h.file.path,
    keyHex: keyHex ?? key,
    conversationId: conv,
    messageId: id,
    peerUserId: peer,
    body: body,
    sealed: real64,
    receivedAtMicros: at(t).microsecondsSinceEpoch,
    budgetMs: budget,
  );

  DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  Future<int?> held([String c = 'c9']) async {
    final s = open();
    final d = await codes(s).heldSince(c);
    await s.close();
    return d?.microsecondsSinceEpoch;
  }

  List<Map<String, Object?>> rawRows() {
    final db = sql.sqlite3.open(h.file.path);
    try {
      db.execute("PRAGMA key = \"x'$key'\";");
      return [
        for (final r in db.select('SELECT * FROM push_inbox')) {...r},
      ];
    } finally {
      db.close();
    }
  }

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    opened.clear();
    addTearDown(() async {
      for (final o in opened) {
        await o.close();
      }
    });
    app = open();
    await DriftChatListSnapshotStore(app).save('u1', const [
      Conversation(
        id: 'g1',
        title: 'Hikers',
        other: Member(userId: 'u2', displayName: 'Bob'),
      ),
    ]);
    await app.close();
  });

  final far = DateTime.utc(9999).microsecondsSinceEpoch;

  test(
    'an unknown chat: no row is saved, the chat is marked private',
    () async {
      expect(write(), 'inbox_skip');
      expect(rawRows(), isEmpty);
      expect(await held(), far);
    },
  );

  test('a server time already kept is never moved by a skipped push', () async {
    final s = open();
    await codes(s).markHeld('c9', at(5));
    await s.close();
    expect(write(t: 1), 'inbox_skip');
    expect(write(t: 9), 'inbox_skip');
    expect(await held(), at(5).microsecondsSinceEpoch);
  });

  test('a second push for the unknown chat changes nothing', () async {
    write();
    write(t: 9);
    expect(await held(), far);
    expect(rawRows(), isEmpty);
  });

  test('less than 500 ms left: no mark', () async {
    expect(write(budget: 499), 'inbox_budget');
    expect(await held(), isNull);
  });

  test('a busy store: no mark, an answer in time', () async {
    final holder = sql.sqlite3.open(h.file.path);
    addTearDown(holder.close);
    holder.execute("PRAGMA key = \"x'$key'\";");
    holder.execute('BEGIN IMMEDIATE;');
    holder.execute("UPDATE meta SET value = value WHERE key = 'owner_id';");
    final sw = Stopwatch()..start();
    expect(write(budget: 5000), 'inbox_busy');
    sw.stop();
    holder.execute('COMMIT;');
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
    expect(sw.elapsedMilliseconds, lessThan(1200));
  });

  test('the mark cannot be written: no throw, not saved, no row', () async {
    final db = sql.sqlite3.open(h.file.path);
    db.execute("PRAGMA key = \"x'$key'\";");
    db.execute(
      "CREATE TRIGGER no_mark_i BEFORE INSERT ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.execute(
      "CREATE TRIGGER no_mark_u BEFORE UPDATE ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.close();
    var s = open();
    try {
      await codes(s).markHeld('c9', at(5));
    } catch (_) {}
    expect(
      await codes(s).heldSince('c9'),
      isNull,
      reason: 'setup: the mark cannot be written',
    );
    await s.close();
    final code = write();
    expect(rawRows(), isEmpty);
    expect(code, isNot('saved'));
  });
}
