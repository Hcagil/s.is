// A private message delivered first under another sender, chat or id still
// opens when its own row comes: the real Olm engine and store, the rows
// written by the test.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/api/olm.dart';
import 'package:sis/data/crypto/rust_ready.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/real_phone.dart';

const id1 = '11111111-2222-4333-8444-555555555555';
const id2 = '11111111-2222-4333-8444-555555555556';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureRustLib);
  for (final how in ['sender', 'chat', 'id']) {
    test('opens in its own row after a copy under another $how', () async {
      final b = await RealPhone.make(
        'ben',
        chats: const [
          Conversation(
            id: 'c1',
            other: Member(userId: 'ana', displayName: 'ana'),
          ),
          Conversation(
            id: 'g1',
            title: 'Hikers',
            other: Member(userId: 'ana', displayName: 'ana'),
          ),
        ],
      );
      ClaimedKeys keys(OlmAccount a, String u) => ClaimedKeys(
        identityKey: a.identityKey(),
        signingKey: a.ed25519Key(),
        deviceSignature: a.sign(
          message: deviceStatement(u, a.identityKey(), a.ed25519Key()),
        ),
        oneTimeKey: '',
        isFallback: false,
        lockLevel: lockLevelGroups,
      );
      final ana = OlmAccount(), eve = OlmAccount();
      b.dir.keys['ana'] = keys(ana, 'ana');
      b.dir.keys['eve'] = keys(eve, 'eve');
      final m = ana
          .createOutboundSession(
            theirIdentityKey: b.account.identityKey,
            theirOneTimeKey: b.freeKeys.removeAt(0),
          )
          .encrypt(
            plaintext: utf8.encode(
              encodeEnvelope(id: id1, text: 'hi ben', chat: 'c1'),
            ),
          );
      Message row(String chat, String sender, String id) => Message(
        id: id,
        conversationId: chat,
        senderId: sender,
        body: lockedBodyPlaceholder,
        createdAt: DateTime.now(),
        ciphertext: base64.encode(m.body),
        olmType: m.messageType,
      );
      final opener = b.c.read(messageOpenerProvider);
      final copy = switch (how) {
        'sender' => row('c1', 'eve', id1),
        'chat' => row('g1', 'ana', id1),
        _ => row('c1', 'ana', id2),
      };
      expect((await opener.open([copy])).single.body, lockedBodyPlaceholder);
      expect(
        (await opener.open([row('c1', 'ana', id1)])).single.body,
        'hi ben',
      );
    });
  }
}
