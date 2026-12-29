import 'package:flutter_test/flutter_test.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/stays_private_rig.dart';
import '../../support/opener_fakes.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

/// The mark kept in the real store file. failWrites: every write fails, so nothing written after the kill either.
class DiskMark extends Mark {
  DiskMark(DriftMessageStore s)
    : codes = DriftSecurityCodeStore(
        store: s,
        sessions: OlmKeyEngine(),
        pickleKey: _PickleKey(),
      ),
      super(private: false);
  final DriftSecurityCodeStore codes;
  int writes = 0;
  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    writes++;
    if (failWrites) throw StateError('store busy');
    await codes.markHeld(conversationId, at);
  }

  @override
  Future<DateTime?> heldSince(String conversationId) =>
      codes.heldSince(conversationId);
}

/// Steps 1 to 3: the first locked text of c1 arrives, is opened and saved, the app is killed. Returns the reopened store.
Future<DriftMessageStore> arriveThenKill({
  required bool markFails,
  required bool queueFirst,
  required MemorySendQueueStore queue,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  final mark = DiskMark(store)..failWrites = markFails;
  final engine = ScriptEngine();
  engine.answer[ct('l1')] = () =>
      Ok(encodeEnvelope(id: 'l1', text: 'locked hello'));
  final opener = StoreMessageOpener(
    me: () => me.userId,
    engine: () => engine,
    store: () => store,
    peerKey: FakePeerKeys().call,
    memory: () => mark,
  );
  final rows = await opener.open([
    Message(
      id: 'l1',
      conversationId: 'c1',
      senderId: 'u2',
      body: lockedBodyPlaceholder,
      createdAt: at(5),
      ciphertext: ct('l1'),
      olmType: 1,
    ),
  ]);
  await store.upsertAll(rows);
  expect(
    mark.writes,
    greaterThan(0),
    reason: 'setup: the mark write was tried',
  );
  if (queueFirst) {
    // the person writes before the kill; the key lookup is offline, so the text waits
    final a = Rig(
      queue: queue,
      mark: mark,
      answer: (r) => r.dir.identityAnswer = const Err(offline),
    );
    await a.c.read(sessionControllerProvider.future);
    await pumpEventQueue();
    a.q.enqueue('c1', body: 'secret plan');
    await waitFor(
      () => a.dir.identities.isNotEmpty,
      () => 'the key lookup never ran',
    );
    await pumpEventQueue();
    expect(a.plain, isEmpty, reason: 'setup');
    expect(a.queued('c1'), isNotEmpty, reason: 'setup: the text waits');
    a.c.dispose();
  }
  opener.dispose();
  await store.close();
  final again = h.open(owner: me.userId, key: key);
  addTearDown(again.close);
  final saved = (await again.newest('c1')).single;
  expect(
    saved.body,
    'locked hello',
    reason: 'setup: the private text is saved',
  );
  expect(
    saved.sealed != null && !isNotKnownSeal(saved.sealed),
    isTrue,
    reason: 'setup: it carries a real seal, got ${saved.sealed}',
  );
  return again;
}

/// Step 4. retry: the text was written before the kill; otherwise it is written after the restart.
Future<void> order(
  bool retry,
  bool markFails,
  void Function(Rig) answer,
) async {
  final queue = MemorySendQueueStore();
  final store = await arriveThenKill(
    markFails: markFails,
    queueFirst: retry,
    queue: queue,
  );
  final b = Rig(
    queue: queue,
    mark: DiskMark(store),
    answer: answer,
    extra: [messageStoreProvider.overrideWithValue(store)],
  );
  await b.c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  if (!retry) b.q.enqueue('c1', body: 'secret plan');
  await waitFor(
    () => b.plain.isNotEmpty || b.draft('c1') == 'secret plan',
    () => 'neither sent nor handed back: queued ${b.queued('c1')}',
  );
  await pumpEventQueue();
  expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
  expect(b.enc.sends, isEmpty);
  expect(b.queued('c1'), isEmpty);
  expect(b.draft('c1'), 'secret plan');
  expect(b.notice('c1'), isNotNull);
}

/// The chat where this phone only SENT a private text (no seal, only sentHash) and the mark was never written.
Future<void> orderSent(
  bool retry,
  bool markThere,
  void Function(Rig) answer,
) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  var store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  await store.upsertAll([
    Message(
      id: 's1',
      conversationId: 'c1',
      senderId: me.userId,
      body: 'my words',
      createdAt: at(5),
      sentHash: 'cd' * 32,
    ),
  ]);
  if (markThere) await DiskMark(store).markHeld('c1', at(5));
  final queue = MemorySendQueueStore();
  if (retry) {
    final a = Rig(
      queue: queue,
      mark: DiskMark(store)..failWrites = true,
      answer: (r) => r.dir.identityAnswer = const Err(offline),
      extra: [messageStoreProvider.overrideWithValue(store)],
    );
    await a.c.read(sessionControllerProvider.future);
    await pumpEventQueue();
    a.q.enqueue('c1', body: 'secret plan');
    await waitFor(
      () => a.dir.identities.isNotEmpty,
      () => 'the key lookup never ran',
    );
    await pumpEventQueue();
    expect(a.plain, isEmpty, reason: 'setup');
    expect(a.queued('c1'), isNotEmpty, reason: 'setup: the text waits');
    a.c.dispose();
  }
  await store.close();
  store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  expect(
    (await store.newest('c1')).single.body,
    'my words',
    reason: 'setup: the sent private text is saved',
  );
  final b = Rig(
    queue: queue,
    mark: DiskMark(store),
    answer: answer,
    extra: [messageStoreProvider.overrideWithValue(store)],
  );
  await b.c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  if (!retry) b.q.enqueue('c1', body: 'secret plan');
  await waitFor(
    () => b.plain.isNotEmpty || b.draft('c1') == 'secret plan',
    () => 'neither sent nor handed back: queued ${b.queued('c1')}',
  );
  await pumpEventQueue();
  expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
  expect(b.enc.sends, isEmpty);
  expect(b.queued('c1'), isEmpty);
  expect(b.draft('c1'), 'secret plan');
  expect(b.notice('c1'), isNotNull);
}

void main() {
  for (final (name, answer) in plainAnswers) {
    for (final retry in [false, true]) {
      final what = retry ? 'retry' : 'send';
      test(
        'B $what, the mark write failed before the kill, $name: nothing plain',
        () => order(retry, true, answer),
      );
      test(
        'control B $what, the mark write worked, $name: nothing plain',
        () => order(retry, false, answer),
      );
    }
    for (final retry in [false, true]) {
      final what = retry ? 'retry' : 'send';
      test(
        'B sent $what, $name: nothing plain',
        () => orderSent(retry, false, answer),
      );
      test(
        'control B sent $what, the mark is there, $name: nothing plain',
        () => orderSent(retry, true, answer),
      );
    }
    test('C3 a really new chat, $name: goes plain as today', () async {
      final h = await StoreHarness.create();
      final store = h.open(owner: me.userId, key: await h.newKey());
      addTearDown(store.close);
      await store.upsertAll([
        Message(
          id: 'p1',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'hi',
          createdAt: at(1),
        ),
      ]);
      final a = Rig(
        mark: DiskMark(store),
        answer: answer,
        extra: [messageStoreProvider.overrideWithValue(store)],
      );
      await a.c.read(sessionControllerProvider.future);
      await pumpEventQueue();
      a.q.enqueue('c1', body: 'hello');
      await waitFor(
        () => a.plain.isNotEmpty || a.draft('c1') == 'hello',
        () => 'nothing happened',
      );
      expect(a.chat.sent.single.body, 'hello');
      expect(a.enc.sends, isEmpty);
    });
  }
}
