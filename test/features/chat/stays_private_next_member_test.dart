import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';

import '../../support/opener_fakes.dart';
import '../../support/stays_private_rig.dart' show Mark;
import 'data/store/store_harness.dart' show StoreHarness, at;

const me = 'me';
const bob = 'bob';
const carol = 'carol';

Message locked(String id, {String from = bob, int t = 0, int olmType = 1}) =>
    Message(
      id: id,
      conversationId: 'c1',
      senderId: from,
      body: lockedBodyPlaceholder,
      createdAt: at(t),
      ciphertext: ct(id),
      olmType: olmType,
    );

void main() {
  late ScriptEngine engine;
  late DriftMessageStore store;
  late String? who;
  late Mark mark;

  setUp(() async {
    final h = await StoreHarness.create();
    store = h.open(owner: me, key: await h.newKey());
    addTearDown(store.close);
    engine = ScriptEngine();
    who = 'me';
    mark = Mark(private: false)..failWrites = true;
  });

  StoreMessageOpener make() {
    final o = StoreMessageOpener(
      me: () => who,
      engine: () => engine,
      store: () => store,
      peerKey: FakePeerKeys().call,
      memory: () => mark,
    );
    addTearDown(o.dispose);
    return o;
  }

  void pending(String id) =>
      engine.answer[ct(id)] = () => const Err(SessionPendingFailure());
  void opens(String id, String text) =>
      engine.answer[ct(id)] = () => Ok(encodeEnvelope(id: id, text: text));

  test(
    'A1: opens and markHeld called, unwritten flag toggles with who',
    () async {
      final o = make();
      opens('m1', 'secret');
      await o.open([locked('m1')]);
      expect(mark.calls, contains('markHeld:c1'));
      expect(o.unwritten('c1'), isTrue);
      who = 'u9';
      expect(o.unwritten('c1'), isFalse);
    },
  );

  test('A2: who null, pending, openWaiting does not call engine', () async {
    final o = make();
    who = null;
    pending('m1');
    await o.open([locked('m1')]);
    engine.calls.clear();
    opens('m1', 'secret');
    who = 'u9';
    await o.openWaiting(bob);
    expect(engine.calls, isEmpty);
  });

  test('A2 control: who stays me, pending, openWaiting calls engine', () async {
    final o = make();
    pending('m1');
    await o.open([locked('m1')]);
    engine.calls.clear();
    opens('m1', 'secret');
    await o.openWaiting(bob);
    expect(engine.calls, isNotEmpty);
  });
}
