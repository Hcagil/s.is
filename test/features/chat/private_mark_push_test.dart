import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/push_inbox_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'data/store/store_harness.dart' show StoreHarness, at, msg;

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
    String conv = 'c1',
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

  Future<int?> held([String c = 'c1']) async {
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
        id: 'c1',
        other: Member(userId: 'u2', displayName: 'Bob'),
      ),
    ]);
    await app.close();
  });

  final five = at(5).microsecondsSinceEpoch;
  final far = DateTime.utc(9999).microsecondsSinceEpoch;

  test('A the saved private text marks its chat with the row time, also after a reopen', () async {
    expect(write(), 'saved');
    expect(rawRows(), hasLength(1), reason: 'setup');
    expect(await held(), far);
    expect(await held(), far);
  });

  test('A the mark survives the sweep of the inbox', () async {
    write();
    final s = open();
    await (s as PushInboxStore).sweepPushInbox(at(100));
    expect(rawRows(), isEmpty, reason: 'setup');
    await s.close();
    expect(await held(), far);
  });

  test('A the mark survives the real row replacing the inbox row', () async {
    write();
    final s = open();
    await s.upsertAll([msg('n1', sender: 'u2', body: 'real')]);
    expect(rawRows(), isEmpty, reason: 'setup');
    await s.close();
    expect(await held(), far);
  });

  test('C control: a mark written by hand is read back', () async {
    final s = open();
    await codes(s).markHeld('c1', at(5));
    await s.close();
    expect(await held(), five);
  });

  test('C a replayed push changes nothing', () async {
    write();
    final first = await held();
    write(t: 1);
    write(t: 9);
    expect(await held(), first);
    expect(rawRows().single['received_at'], five);
  });

  test('C a push never moves a server time already kept', () async {
    final s = open();
    await codes(s).markHeld('c1', at(5));
    await s.close();
    expect(write(t: 2), 'saved');
    expect(write(id: 'n2', t: 9), 'saved');
    expect(await held(), five);
  });

  test('C after a push the server time brings the mark down', () async {
    expect(write(), 'saved');
    expect(await held(), far, reason: 'setup');
    final s = open();
    await codes(s).markHeld('c1', at(5));
    await s.close();
    expect(await held(), five);
  });

  test(
    'C only the skip of an unknown chat marks; other skips and refusals do not',
    () async {
      expect(write(conv: 'c9'), 'inbox_skip');
      final s = open();
      await s.upsertAll([msg('r1', sender: 'u2')]);
      await s.close();
      expect(write(id: 'r1'), 'inbox_skip');
      expect(write(id: 'n3', budget: 499), 'inbox_budget');
      expect(await held(), isNull);
      expect(await held('c9'), far);
    },
  );

  test('C the mark cannot be written: no inbox row without its mark', () async {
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
      await codes(s).markHeld('c1', at(5));
    } catch (_) {}
    expect(
      await codes(s).heldSince('c1'),
      isNull,
      reason: 'setup: the mark cannot be written',
    );
    await s.close();
    final code = write();
    expect(rawRows(), isEmpty, reason: 'row and mark are one transaction');
    expect(code, isNot('saved'));
  });

  test('D a busy store: a code, no row, no mark', () async {
    final holder = sql.sqlite3.open(h.file.path);
    addTearDown(holder.close);
    holder.execute("PRAGMA key = \"x'$key'\";");
    holder.execute('BEGIN IMMEDIATE;');
    holder.execute("UPDATE meta SET value = value WHERE key = 'owner_id';");
    expect(write(budget: 5000), 'inbox_busy');
    holder.execute('COMMIT;');
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });
}
