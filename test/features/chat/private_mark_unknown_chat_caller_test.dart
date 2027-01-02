import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/olm_peek.dart';
import 'package:sis/features/crypto/data/olm_peek_store.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../crypto/data/olm_peek_store_test.dart' show Phone, ok;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

const aId = '0000a11c-0000-4000-8000-0000000000a1';
const bId = '0000a11c-0000-4000-8000-0000000000b2';
const cId = '0000a11c-0000-4000-8000-0000000000c3';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Phone a, b, c;
  final far = DateTime.utc(9999).microsecondsSinceEpoch;

  setUp(() async {
    a = await Phone.make(aId);
    b = await Phone.make(bId);
    c = await Phone.make(cId);
    await DriftChatListSnapshotStore(b.store).save(bId, const [
      Conversation(
        id: 'k1',
        other: Member(userId: aId, displayName: 'Alice'),
      ),
      Conversation(id: 'g1', title: 'Club'),
    ]);
  });

  Future<LockedText> send(String id, String text) async {
    ok(await a.engine.createOutbound(bId, b.keys()));
    final m = ok(
      await a.engine.encrypt(
        bId,
        encodeEnvelope(id: id, text: text),
        peerIdentityKey: b.identityKey,
      ),
    );
    expect(m.olmType, 0, reason: 'fixture: a pre-key message');
    return m;
  }

  Future<String?> peek(
    LockedText m,
    String conv, {
    String? sk,
    int budget = 3000,
  }) async {
    await b.store.close();
    return peekEncryptedText(
      storePath: b.h.file.path,
      storeKeyHex: b.keyHex,
      pickleKey: b.pk,
      ownerId: bId,
      conversationId: conv,
      messageId: 'f1',
      ciphertext: m.ciphertext,
      olmType: m.olmType,
      senderKey: sk ?? a.identityKey,
      senderId: aId,
      budgetLeftMs: () => budget,
    );
  }

  Future<int?> held(String conv) async {
    b.reopen();
    final d = await DriftSecurityCodeStore(
      store: b.store,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    ).heldSince(conv);
    await b.store.close();
    return d?.microsecondsSinceEpoch;
  }

  int count(String table) {
    final db = sql.sqlite3.open(b.h.file.path);
    try {
      db.execute("PRAGMA key = \"x'${b.keyHex}'\";");
      return db.select('SELECT count(*) AS n FROM $table').first['n'] as int;
    } finally {
      db.close();
    }
  }

  test('a first private message of a chat the phone does not know marks it private', () async {
    final m = await send('f1', 'hello');
    expect(await peek(m, 'k9'), 'hello');
    expect(count('push_inbox'), 0);
    expect(count('messages'), 0);
    expect(await held('k9'), far);
  });

  test(
    'after the chat was deleted, its next private push marks it private',
    () async {
      final first = await send('f0', 'before');
      ok(
        await b.engine.decrypt(
          peerUserId: aId,
          peerIdentityKey: a.identityKey,
          ciphertext: first.ciphertext,
          olmType: first.olmType,
        ),
      );
      await b.store.deleteConversation('k1');
      expect(
        readPeekRows(
          path: b.h.file.path,
          keyHex: b.keyHex,
          conversationId: 'k1',
          messageId: 'f1',
        )?.peerUserId,
        isNull,
        reason: 'fixture: the chat row is gone',
      );
      final m = ok(
        await a.engine.encrypt(
          bId,
          encodeEnvelope(id: 'f1', text: 'after'),
          peerIdentityKey: b.identityKey,
        ),
      );
      expect(m.olmType, 0);
      expect(await peek(m, 'k1'), 'after');
      expect(count('push_inbox'), 0);
      expect(await held('k1'), far);
    },
  );

  test('a normal (type 1) message of a deleted chat is not opened and gets no mark', () async {
    final first = await send('f0', 'before');
    ok(
      await b.engine.decrypt(
        peerUserId: aId,
        peerIdentityKey: a.identityKey,
        ciphertext: first.ciphertext,
        olmType: first.olmType,
      ),
    );
    final reply = ok(
      await b.engine.encrypt(
        aId,
        encodeEnvelope(id: 'r0', text: 'reply'),
        peerIdentityKey: a.identityKey,
      ),
    );
    ok(
      await a.engine.decrypt(
        peerUserId: bId,
        peerIdentityKey: b.identityKey,
        ciphertext: reply.ciphertext,
        olmType: reply.olmType,
      ),
    );
    await b.store.deleteConversation('k1');
    final m = ok(
      await a.engine.encrypt(
        bId,
        encodeEnvelope(id: 'f1', text: 'after'),
        peerIdentityKey: b.identityKey,
      ),
    );
    expect(m.olmType, 1, reason: 'fixture: a normal message');
    expect(
      await peek(m, 'k1'),
      isNull,
      reason: 'no chat row: a normal message is not opened',
    );
    expect(count('push_inbox'), 0);
    expect(await held('k1'), isNull);
  });

  test('control: a known group gets no mark', () async {
    final m = await send('f1', 'hello');
    await peek(m, 'g1');
    expect(count('push_inbox'), 0);
    expect(await held('g1'), isNull);
  });

  test('control: a push that cannot be opened gets no mark', () async {
    final m = await send('f1', 'hello');
    expect(await peek(m, 'k9', sk: c.identityKey), isNull);
    expect(await held('k9'), isNull);
  });

  test('control: a normal message (type 1) of an unknown chat is not opened and gets no mark', () async {
    final first = await send('f0', 'one');
    ok(
      await b.engine.decrypt(
        peerUserId: aId,
        peerIdentityKey: a.identityKey,
        ciphertext: first.ciphertext,
        olmType: first.olmType,
      ),
    );
    final reply = ok(
      await b.engine.encrypt(
        aId,
        encodeEnvelope(id: 'r1', text: 'reply'),
        peerIdentityKey: a.identityKey,
      ),
    );
    ok(
      await a.engine.decrypt(
        peerUserId: bId,
        peerIdentityKey: b.identityKey,
        ciphertext: reply.ciphertext,
        olmType: reply.olmType,
      ),
    );
    final m = ok(
      await a.engine.encrypt(
        bId,
        encodeEnvelope(id: 'f1', text: 'two'),
        peerIdentityKey: b.identityKey,
      ),
    );
    expect(m.olmType, 1);
    expect(await peek(m, 'k9'), isNull);
    expect(await held('k9'), isNull);
  });

  test('under 500 ms left: the text is shown, no mark and no crash', () async {
    final m = await send('f1', 'hello');
    expect(await peek(m, 'k9', budget: 499), 'hello');
    expect(count('push_inbox'), 0);
    expect(await held('k9'), isNull);
  });
}
