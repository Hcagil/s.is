import 'package:flutter_test/flutter_test.dart' hide group;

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

Future<void> pushOrder(bool markByHand, void Function(Rig) answer) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  var store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  await DriftChatListSnapshotStore(store).save(me.userId, const [group]);
  final queue = MemorySendQueueStore();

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
  expect(code, 'inbox_skip', reason: 'setup');

  store = h.open(owner: me.userId, key: key);
  addTearDown(store.close);
  final inbox = store as PushInboxStore;
  expect(await inbox.pushInbox(), isEmpty, reason: 'setup');
  if (markByHand) await DiskMark(store).markHeld('c1', at(5));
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
  b.q.enqueue('c1', body: 'secret plan');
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
    test(
      'first private push of an unknown chat, $name: a reply is not sent in plain',
      () => pushOrder(false, answer),
    );
    test(
      'control, marked by hand, $name: nothing plain',
      () => pushOrder(true, answer),
    );
  }
}
