// The notification peek on a real store and real Olm sessions, with the push
// written by the test: a text shows only under the chat it was locked for,
// and a chat the phone knows as a group takes no one-to-one message.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/api/olm.dart';
import 'package:sis/data/crypto/rust_ready.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/data/olm_peek.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../../support/key_directory_fakes.dart';
import '../../../support/real_phone.dart';

const ben = '0b0b0b0b-1111-4111-8111-111111111111';
const ana = '0a0a0a0a-2222-4222-8222-222222222222';
const c1 = 'c1c1c1c1-3333-4333-8333-333333333333';
const g1 = '91919191-4444-4444-8444-444444444444';
const x = '5e5e5e5e-5555-4555-8555-555555555555';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureRustLib);

  Future<String?> peek(
    RealPhone b,
    String chat,
    OlmAccount from,
    OlmCiphertext m,
  ) => peekEncryptedText(
    storePath: '${b.folder.path}/sis_store.sqlite',
    storeKeyHex: 'ab' * 32,
    pickleKey: FakePickleKeys.key,
    ownerId: ben,
    conversationId: chat,
    messageId: x,
    ciphertext: base64.encode(m.body),
    olmType: m.messageType,
    senderId: ana,
    senderKey: from.identityKey(),
  );

  OlmCiphertext first(RealPhone b, OlmAccount from, String text, String chat) =>
      from
          .createOutboundSession(
            theirIdentityKey: b.account.identityKey,
            theirOneTimeKey: b.freeKeys.removeAt(0),
          )
          .encrypt(
            plaintext: utf8.encode(
              encodeEnvelope(id: x, text: text, chat: chat),
            ),
          );

  test('a text locked for one chat shows under that chat only', () async {
    final b = await RealPhone.make(ben, chats: []);
    final a = OlmAccount();
    final m = first(b, a, 'just us', c1);
    expect(await peek(b, g1, a, m), isNull);
    expect(await peek(b, c1, a, m), 'just us');
  });

  test('a chat known as a group takes no one-to-one message', () async {
    final b = await RealPhone.make(ben, chats: []);
    await b.c
        .read(cipherChatMemoryProvider)!
        .markHeld(groupHeldSlot(g1), DateTime.now());
    final e = OlmAccount();
    expect(await peek(b, g1, e, first(b, e, 'hello', g1)), isNull);
  });
}
