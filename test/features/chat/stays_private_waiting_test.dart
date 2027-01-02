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
Future<Seen> run({required bool switched, bool timer = false}) async {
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

  var haveKey = false;
  Future<Result<ClaimedKeys?>> key(String u) async {
    return haveKey ? Ok(keysOf(u)) : const Ok(null);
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
  await first;
  if (switched) who = 'other';
  haveKey = true;

  final shown = <Message>[];
  final sub = opener.reopened.listen(shown.add);
  addTearDown(sub.cancel);
  engine.calls.clear();

  if (timer) {
    await Future<void>.delayed(const Duration(seconds: 7));
    await pumpEventQueue();
  } else {
    await opener.openWaiting('bob');
  }

  if (!switched) {
    // the control has an event to wait for: the text comes out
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
  group('openWaiting after another member signs in', () {
    test('nothing is decrypted', () async {
      expect((await run(switched: true, timer: false)).engineCalls, 0);
    });
    test('nothing is shown', () async {
      expect((await run(switched: true, timer: false)).shown, isEmpty);
    });
    test('nothing is written', () async {
      final s = await run(switched: true, timer: false);
      expect(s.newStore, isEmpty);
      expect(s.newMarks, isEmpty);
    });
    test('control: same member, openWaiting opens the waiting text', () async {
      final s = await run(switched: false, timer: false);
      expect(s.engineCalls, greaterThan(0));
      expect(s.shown, isNotEmpty);
    });
  });

  group('retry timer', () {
    test('nothing is decrypted', () async {
      expect((await run(switched: true, timer: true)).engineCalls, 0);
    });
    test('nothing is shown', () async {
      expect((await run(switched: true, timer: true)).shown, isEmpty);
    });
    test('nothing is written', () async {
      final s = await run(switched: true, timer: true);
      expect(s.newStore, isEmpty);
      expect(s.newMarks, isEmpty);
    });
    test('control: same member, the retry opens the waiting text', () async {
      final s = await run(switched: false, timer: true);
      expect(s.engineCalls, greaterThan(0));
      expect(s.shown, isNotEmpty);
    });
  });
}
