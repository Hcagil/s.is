import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

typedef Seen = ({int calls, Set<String> written});

/// The opener waits for the partner's key; [switched]: another member signs
/// in meanwhile. Then the key is there and the waiting texts are retried.
Future<Seen> run({required bool switched}) async {
  final engine = ScriptEngine();
  engine.answer[ct('l1')] = () =>
      Ok(encodeEnvelope(id: 'l1', text: 'locked hello'));

  final h = await StoreHarness.create();
  final storeA = h.open(owner: 'me', key: await h.newKey());
  final h2 = await StoreHarness.create();
  final storeB = h2.open(owner: 'other', key: await h2.newKey());
  addTearDown(storeA.close);
  addTearDown(storeB.close);

  final markA = FakeSecurityCodeStore();
  final markB = FakeSecurityCodeStore();
  var who = 'me';

  final asked = Completer<void>();
  final gate = Completer<void>();
  Future<Result<ClaimedKeys?>> key(String u) async {
    if (!asked.isCompleted) {
      asked.complete();
      await gate.future;
      return Ok(keysOf(u));
    }
    return Ok(keysOf(u));
  }

  final opener = StoreMessageOpener(
    me: () => who,
    engine: () => engine,
    store: () => who == 'me' ? storeA : storeB,
    memory: () => who == 'me' ? markA : markB,
    peerKey: key,
  );
  addTearDown(opener.dispose);

  final first = opener.open([
    Message(
      id: 'l1',
      conversationId: 'c1',
      senderId: 'bob',
      body: lockedBodyPlaceholder,
      createdAt: at(5),
      ciphertext: ct('l1'),
      olmType: 1,
    ),
  ]);
  await asked.future;
  if (switched) who = 'other';
  gate.complete();
  try {
    await first;
  } catch (_) {}

  final calls = engine.calls.length;
  final written = await storeB.messageIds('c1');
  return (calls: calls, written: written);
}

void main() {
  test(
    'account switched, key found: nothing is decrypted or written',
    () async {
      final s = await run(switched: true);
      expect(s.calls, 0);
      expect(s.written, isEmpty);
    },
  );
  test(
    'control: same member, key found: decrypted in the first open',
    () async {
      final s = await run(switched: false);
      expect(s.calls, 1);
    },
  );
}
