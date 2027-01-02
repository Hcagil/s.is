// A locked group message as the notification opens it, against a real store
// file, real Megolm sessions (DriftGroupEngine) and real Olm sessions.
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/push_inbox_store.dart';
import 'package:sis/features/chat/domain/reaction_envelope.dart';
import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/olm_peek.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';
import 'package:sqlite3/sqlite3.dart';

import 'olm_peek_store_test.dart' show Phone, ok;

const ann = '11111111-1111-4111-8111-111111111111';
const bob = '22222222-2222-4222-8222-222222222222';
const cat = '55555555-5555-4555-8555-555555555555';
const group = '44444444-4444-4444-8444-444444444444';
const other = '66666666-6666-4666-8666-666666666666';
const direct = '77777777-7777-4777-8777-777777777777';
const id = '33333333-3333-4333-8333-333333333333';
const photoKey = 'AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=';

final class _Pickle implements PickleKeyStore {
  _Pickle(this.key);
  final List<int> key;
  @override
  Future<List<int>> loadOrCreate() async => key;
  @override
  Future<void> delete() async {}
}

extension on Phone {
  DriftGroupEngine get groups =>
      DriftGroupEngine(store: store, accounts: olm, pickleKey: _Pickle(pk));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Phone a;
  late Phone b;
  late String session;
  late String signature;
  late String key;
  late String signing;

  setUp(() async {
    a = await Phone.make(ann);
    b = await Phone.make(bob);
    signing = a.keys().signingKey;
    ok(await a.engine.createOutbound(bob, b.keys()));
    await DriftChatListSnapshotStore(b.store).save(bob, const [
      Conversation(id: group, title: 'Hikers'),
      Conversation(id: other, title: 'Others'),
      Conversation(
        id: direct,
        other: Member(userId: ann, displayName: 'Ann'),
      ),
    ]);
    final started = ok(await a.groups.start(group, ann));
    session = started.sessionId;
    signature = started.signature;
    ok(await a.groups.handedOut(session, const {}));
    key = ok(await a.groups.keyFrom(session, null))!;
  });

  Future<LockedText> says(String envelope) async =>
      ok(await a.groups.lock(group, session, envelope));

  Future<void> bobHolds() async => ok(
    await b.groups.keep(
      GroupKey(
        sessionId: session,
        conversationId: group,
        senderId: ann,
        signingKey: signing,
        signature: signature,
        key: key,
      ),
    ),
  );

  /// The key as group_locker.dart locks it for one phone.
  Future<PushedGroupKey> share({
    String? of,
    String conversation = group,
    String maker = ann,
    String? bytes,
  }) async {
    final m = ok(
      await a.engine.encrypt(
        bob,
        jsonEncode({
          'v': 1,
          'gs': of ?? session,
          'g': conversation,
          'u': maker,
          'sk': signing,
          'k': bytes ?? key,
        }),
        peerIdentityKey: b.identityKey,
      ),
    );
    return (ciphertext: m.ciphertext, olmType: m.olmType);
  }

  late String? reason;
  late List<({String key, bool video})> pictures;
  String? inbox;
  Future<String?> peek(
    String ciphertext, {
    String sender = ann,
    String conversation = group,
    String message = id,
    PushedGroupKey? came,
    bool turkish = false,
    String? senderKey,
  }) {
    reason = null;
    pictures = [];
    inbox = null;
    return peekEncryptedText(
      storePath: b.h.file.path,
      storeKeyHex: b.keyHex,
      pickleKey: b.pk,
      ownerId: bob,
      conversationId: conversation,
      messageId: message,
      ciphertext: ciphertext,
      olmType: groupOlmType,
      senderId: sender,
      senderKey: came?.olmType == 0 ? senderKey ?? a.identityKey : null,
      groupKey: came,
      turkish: turkish,
      budgetLeftMs: () => 3000,
      onFail: (r) => reason = r,
      onPicture: pictures.add,
      onInbox: (c) => inbox = c,
    );
  }

  Map<String, String> tables() {
    final db = sqlite3.open(b.h.file.path, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA key = "x\'${b.keyHex}\'";');
      return {
        for (final t in ['meta', 'olm_sessions'])
          t: jsonEncode([
            for (final r in db.select('SELECT * FROM $t ORDER BY 1'))
              if (!'${r.values.first}'.startsWith('held:')) r.values,
          ]),
      };
    } finally {
      db.close();
    }
  }

  /// The chats the peek marked as locked.
  List<String> marks() {
    final db = sqlite3.open(b.h.file.path, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA key = "x\'${b.keyHex}\'";');
      return [
        for (final r in db.select(
          "SELECT key FROM meta WHERE key LIKE 'held:%' ORDER BY 1",
        ))
          r.values.first! as String,
      ];
    } finally {
      db.close();
    }
  }

  test('a held session opens a text and a photo; both are saved under their '
      'sender for the first frame, and no session changes', () async {
    await bobHolds();
    final words = await says(encodeEnvelope(id: id, text: 'hello all'));
    const photo = '99999999-9999-4999-8999-999999999999';
    final picture = await says(
      jsonEncode({'v': 2, 'i': photo, 't': '', 'k': photoKey, 'pv': 'AAAA'}),
    );
    await b.store.close();
    final before = tables();
    expect(await peek(words.ciphertext), 'hello all', reason: '$reason');
    expect(inbox, 'saved');
    expect(await peek(picture.ciphertext, message: photo), 'Photo');
    expect(pictures, [(key: photoKey, video: false)]);
    expect(inbox, 'saved');
    expect(
      await peek(picture.ciphertext, message: photo, turkish: true),
      'Fotoğraf',
    );
    expect(tables(), before, reason: 'the peek changes no session');
    expect(marks(), [
      'held:$group',
      'held:every:$group',
    ], reason: 'locked, and as a group');

    b.reopen();
    final saved = await (b.store as PushInboxStore).pushInbox();
    expect(
      [for (final m in saved) (m.conversationId, m.senderId, m.body)],
      [(group, ann, 'hello all'), (group, ann, '')],
    );
    expect(saved.last.attachmentPath, isNotNull, reason: 'a photo, not words');
    // The app opens the same message afterwards.
    expect(
      ok(
        await b.groups.open(
          conversationId: group,
          senderId: ann,
          ciphertext: words.ciphertext,
        ),
      ),
      encodeEnvelope(id: id, text: 'hello all'),
    );
  });

  test('what was locked for one person shows only in its own chat, and never '
      'in a group', () async {
    const unknown = '88888888-8888-4888-8888-888888888888';
    // The chat the message names, the chat of the push, what is shown.
    for (final (named, pushed, shown) in [
      (direct, direct, 'hi'),
      (direct, group, null),
      (direct, unknown, null),
      (unknown, unknown, 'hi'),
      (group, group, null),
      (null, group, null),
    ]) {
      final m = ok(
        await a.engine.encrypt(
          bob,
          encodeEnvelope(id: id, text: 'hi', chat: named),
          peerIdentityKey: b.identityKey,
        ),
      );
      expect(m.olmType, 0);
      final text = await peekEncryptedText(
        storePath: b.h.file.path,
        storeKeyHex: b.keyHex,
        pickleKey: b.pk,
        ownerId: bob,
        conversationId: pushed,
        messageId: id,
        ciphertext: m.ciphertext,
        olmType: m.olmType,
        senderId: ann,
        senderKey: a.identityKey,
      );
      expect(text, shown, reason: '$named shown in $pushed');
    }
  });

  test('it opens as nobody else\'s, in no other chat and for no other '
      'message', () async {
    await bobHolds();
    final m = await says(encodeEnvelope(id: id, text: 'hello all'));
    await b.store.close();
    for (final (what, open) in [
      ('another member', () => peek(m.ciphertext, sender: cat)),
      ('another group', () => peek(m.ciphertext, conversation: other)),
      ('a private chat', () => peek(m.ciphertext, conversation: direct)),
      ('another message', () => peek(m.ciphertext, message: other)),
      ('no session named', () => peek(m.ciphertext.split(':').last)),
      ('changed', () => peek('${m.ciphertext.substring(0, 90)}AAAA')),
    ]) {
      expect(await open(), isNull, reason: what);
      expect(reason, isNotNull, reason: what);
      expect(pictures, isEmpty, reason: what);
      expect(inbox, isNull, reason: what);
    }
    expect(await peek(m.ciphertext), 'hello all', reason: 'control');
  });

  test('the first message of a session opens with the key that came along, on '
      'the first contact and later; nothing of it is kept', () async {
    final m = await says(encodeEnvelope(id: id, text: 'first words'));
    final first = await share();
    expect(first.olmType, 0, reason: 'fixture: starts an Olm session');
    await b.store.close();
    final before = tables();
    expect(await peek(m.ciphertext), isNull);
    expect(reason, 'no_session');
    expect(await peek(m.ciphertext, came: first), 'first words');
    expect(inbox, 'saved');
    expect(tables(), before, reason: 'no Olm or group session is stored');
    expect(
      await peek(m.ciphertext, came: first, senderKey: b.identityKey),
      isNull,
      reason: 'another phone\'s identity key',
    );

    // The app fetches the same key afterwards: the peek used nothing up.
    b.reopen();
    ok(
      await b.engine.decrypt(
        peerUserId: ann,
        peerIdentityKey: a.identityKey,
        ciphertext: first.ciphertext,
        olmType: first.olmType,
      ),
    );
    final reply = ok(
      await b.engine.encrypt(ann, 'x', peerIdentityKey: a.identityKey),
    );
    ok(
      await a.engine.decrypt(
        peerUserId: bob,
        peerIdentityKey: b.identityKey,
        ciphertext: reply.ciphertext,
        olmType: reply.olmType,
      ),
    );
    final next = await share();
    expect(next.olmType, 1, reason: 'fixture: the session runs both ways');
    final wrong = [
      await share(of: 'another'),
      await share(conversation: other),
      await share(maker: cat),
      await share(bytes: 'AAAA'),
    ];
    await b.store.close();
    expect(await peek(m.ciphertext, came: next), 'first words');
    for (final (i, w) in wrong.indexed) {
      expect(await peek(m.ciphertext, came: w), isNull, reason: '$i');
      expect(reason, 'decrypt_fail', reason: '$i');
    }
    expect(await peek(m.ciphertext, came: next, sender: cat), isNull);
    expect(await peek(m.ciphertext, came: next, conversation: other), isNull);
  });

  test(
    'a reaction in a group opens with the reactor\'s session only',
    () async {
      await bobHolds();
      final m = await says(
        encodeReactionEnvelope(messageId: id, userId: ann, emoji: '👍'),
      );
      await b.store.close();
      Future<PeekedReaction?> open(String reactor) => peekReaction(
        storePath: b.h.file.path,
        storeKeyHex: b.keyHex,
        pickleKey: b.pk,
        ownerId: bob,
        conversationId: group,
        messageId: id,
        reactorId: reactor,
        ciphertext: m.ciphertext,
        olmType: groupOlmType,
      );
      expect((await open(ann))?.emoji, '👍');
      expect(await open(cat), isNull);
    },
  );
}
