import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

Message locked(String id, {int t = 0}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: lockedBodyPlaceholder,
  createdAt: at(t),
  ciphertext: ct(id),
  olmType: 1,
);

Message plain(String id, {int t = 0}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: 'plain text',
  createdAt: at(t),
);

class _LateMark extends FakeSecurityCodeStore {
  Future<void> Function()? onMark;
  @override
  Future<void> markHeld(String c, DateTime at) async {
    if (onMark != null) await onMark!();
    await super.markHeld(c, at);
  }
}

void main() {
  late StoreHarness h;
  late StoreHarness h2;
  late String key;
  late String key2;
  late DriftMessageStore real;
  late DriftMessageStore other;
  late ScriptEngine engine;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    real = h.open(owner: 'me', key: key);
    engine = ScriptEngine();
    addTearDown(real.close);

    h2 = await StoreHarness.create();
    key2 = await h2.newKey();
    other = h2.open(owner: 'other', key: key2);
    addTearDown(other.close);
  });

  void opens(String id, String text) =>
      engine.answer[ct(id)] = () => Ok(encodeEnvelope(id: id, text: text));

  StoreMessageOpener make({
    required DriftMessageStore Function() store,
    CipherChatMemory Function()? memory,
    String Function()? me,
  }) {
    final fallback = FakeSecurityCodeStore();
    final o = StoreMessageOpener(
      me: me ?? () => 'me',
      engine: () => engine,
      store: store,
      peerKey: FakePeerKeys().call,
      memory: memory ?? () => fallback,
    );
    addTearDown(o.dispose);
    return o;
  }

  test('A2: store closes during an opening and another member signs in: nothing of the old member waits', () async {
    var who = 'me';
    engine.during = (_) async {
      who = 'other';
      await real.close();
    };
    opens('l1', 'locked hello');
    final o = make(store: () => who == 'me' ? real : other, me: () => who);
    try {
      await o.open([locked('l1', t: 5)]);
    } catch (_) {}
    engine.during = null;
    engine.calls.clear();
    final got = <Message>[];
    final sub = o.reopened.listen(got.add);
    addTearDown(sub.cancel);
    await o.openWaiting('bob');
    await pumpEventQueue();
    expect(engine.calls, isEmpty, reason: 'the old row still waits');
    expect(got, isEmpty);
  });

  test('control: same member, the store closes: the row waits and openWaiting tries it again', () async {
    var current = real;
    engine.during = (_) => current.close();
    opens('l1', 'locked hello');
    final o = make(store: () => current);
    try {
      await o.open([locked('l1', t: 5)]);
    } catch (_) {}
    engine.during = null;
    current = h.open(owner: 'me', key: key);
    addTearDown(current.close);
    engine.calls.clear();
    await o.openWaiting('bob');
    await waitFor(
      () => engine.calls.isNotEmpty,
      () => 'openWaiting never decrypted the waiting row',
    );
    expect(engine.calls, isNotEmpty);
  });

  test('A3: a failed mark of the old member is not written into the next member store', () async {
    final markA = _LateMark();
    final markB = FakeSecurityCodeStore();
    var who = 'me';
    final gate = Completer<void>();
    final started = Completer<void>();
    markA.onMark = () async {
      if (!started.isCompleted) started.complete();
      await gate.future;
      throw StateError('busy');
    };
    opens('l1', 'locked hello');
    final o = make(
      store: () => who == 'me' ? real : other,
      me: () => who,
      memory: () => who == 'me' ? markA : markB,
    );
    final first = o.open([locked('l1', t: 5)]);
    await started.future;
    who = 'other';
    final second = o.open([
      Message(
        id: 'x',
        conversationId: 'c2',
        senderId: 'carol',
        body: 'hi',
        createdAt: at(1),
      ),
    ]);
    await pumpEventQueue();
    gate.complete();
    try {
      await first;
    } catch (_) {}
    await second;
    opens('l2', 'second');
    await o.open([
      Message(
        id: 'l2',
        conversationId: 'c2',
        senderId: 'carol',
        body: lockedBodyPlaceholder,
        createdAt: at(2),
        ciphertext: ct('l2'),
        olmType: 1,
      ),
    ]);
    await o.openWaiting('bob');
    await waitFor(
      () => markB.held.containsKey('c2'),
      () =>
          'the new member\'s own c2 mark was never written; calls: ${markB.calls}',
    );
    await pumpEventQueue();
    expect(
      markB.held.containsKey('c1'),
      isFalse,
      reason: 'old chat id in the new member store',
    );
  });

  test('control: same member, a failed mark is written later', () async {
    final mark = _LateMark();
    var failed = false;
    mark.onMark = () async {
      if (!failed) {
        failed = true;
        throw StateError('busy');
      }
    };
    final o = make(store: () => real, memory: () => mark);
    opens('l1', 'one');
    await o.open([locked('l1', t: 5)]);
    expect(failed, isTrue, reason: 'setup');
    opens('l2', 'second');
    await o.open([
      Message(
        id: 'l2',
        conversationId: 'c2',
        senderId: 'carol',
        body: lockedBodyPlaceholder,
        createdAt: at(2),
        ciphertext: ct('l2'),
        olmType: 1,
      ),
    ]);
    await o.openWaiting('bob');
    await waitFor(
      () => mark.held.containsKey('c1'),
      () =>
          'the failed c1 mark was never written; calls: ${mark.calls}, held: ${mark.held.keys}',
    );
    expect(mark.held.containsKey('c1'), isTrue);
  });
}
