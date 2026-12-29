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
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

typedef Seen = ({
  List<Message> shown,
  int engineCalls,
  Set<String> newStore,
  Map<String, DateTime> newMarks,
});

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
      return const Ok(null);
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

  final shown = <Message>[];
  final sub = opener.reopened.listen(shown.add);
  addTearDown(sub.cancel);
  engine.calls.clear();
  await opener.openWaiting('bob');
  await pumpEventQueue();
  if (!switched) {
    await waitFor(
      () => shown.isNotEmpty,
      () =>
          'the waiting text never came out; engine calls: ${engine.calls.length}',
    );
  }

  return (
    shown: shown,
    engineCalls: engine.calls.length,
    newStore: await storeB.messageIds('c1'),
    newMarks: markB.held,
  );
}

void main() {
  test('account switched during the key wait: nothing is shown', () async {
    expect((await run(switched: true)).shown, isEmpty);
  });
  test('account switched during the key wait: nothing still waits', () async {
    expect((await run(switched: true)).engineCalls, 0);
  });
  test('account switched during the key wait: nothing is written', () async {
    final s = await run(switched: true);
    expect(s.newStore, isEmpty);
    expect(s.newMarks, isEmpty);
  });
  test('control: same member, the text waits and opens later', () async {
    final s = await run(switched: false);
    expect(s.engineCalls, greaterThan(0));
    expect(s.shown, isNotEmpty);
  });
}
