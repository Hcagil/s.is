import 'package:flutter_test/flutter_test.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/push_inbox_store.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';

import '../../support/stays_private_rig.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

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
    await codes.markHeld(conversationId, at);
  }

  @override
  Future<DateTime?> heldSince(String conversationId) =>
      codes.heldSince(conversationId);
}

Future<void> pushOrder(
  bool retry,
  bool markByHand,
  void Function(Rig) answer, {
  bool sweep = true,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  var store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  await DriftChatListSnapshotStore(store).save(me.userId, const [direct]);
  final queue = MemorySendQueueStore();

  if (retry) {
    final a = Rig(
      queue: queue,
      mark: DiskMark(store),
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
    expect(a.queued('c1'), isNotEmpty, reason: 'setup');
    a.c.dispose();
  }

  await store.close();
  final code = writePushInbox(
    path: h.file.path,
    keyHex: key,
    conversationId: 'c1',
    messageId: 'n1',
    peerUserId: bob.userId,
    body: 'private hello',
    sealed: 'ab' * 32,
    receivedAtMicros: at(5).microsecondsSinceEpoch,
    budgetMs: 3000,
  );
  expect(code, 'saved', reason: 'setup');

  store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  final inbox = store as PushInboxStore;
  expect(
    (await inbox.pushInbox()).single.body,
    'private hello',
    reason: 'setup',
  );
  if (markByHand) await DiskMark(store).markHeld('c1', at(5));
  if (sweep) {
    await inbox.sweepPushInbox(at(100));
    expect(await inbox.pushInbox(), isEmpty, reason: 'setup');
  }
  expect(
    await store.newest('c1'),
    isEmpty,
    reason: 'setup: the server row never came',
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
        'B $what, saved by a notification, $name: nothing plain',
        () => pushOrder(retry, false, answer),
      );
      test(
        'control B $what, saved by a notification and marked, $name: nothing plain',
        () => pushOrder(retry, true, answer),
      );
      test(
        'B $what, at once after the notification (no sync yet), $name: nothing plain',
        () => pushOrder(retry, false, answer, sweep: false),
      );
    }
  }
}
