import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'data/store/store_harness.dart' show StoreHarness;
import '../../support/opener_fakes.dart';
import '../../support/store_asked.dart';

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

final server = DateTime.utc(2026, 3, 2, 12);
Message plain(String id, Duration ago) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u2',
  body: 'words $id',
  createdAt: server.subtract(ago),
);
final locked = Message(
  id: 'l1',
  conversationId: 'c1',
  senderId: 'u2',
  body: lockedBodyPlaceholder,
  createdAt: server,
  ciphertext: ct('l1'),
  olmType: 1,
);

final far = DateTime.utc(9999).microsecondsSinceEpoch;

Future<Map<String, dynamic>> setup({
  required bool known,
  bool range = false,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  var store = h.open(owner: 'u1', key: key);

  final conv = known
      ? Conversation(
          id: 'c1',
          other: Member(userId: 'u2', displayName: 'Bob'),
        )
      : Conversation(
          id: 'g1',
          title: 'Hikers',
          other: Member(userId: 'u2', displayName: 'Bob'),
        );

  await DriftChatListSnapshotStore(store).save('u1', [conv]);

  if (range) {
    await store.reconcilePage(
      'c1',
      [
        plain('r1', const Duration(hours: 5)),
        plain('r2', const Duration(hours: 4)),
      ],
      asked: await store.heldIds('c1'),
      reachedStart: false,
    );
  }

  await store.close();

  final writeResult = writePushInbox(
    path: h.file.path,
    keyHex: key,
    conversationId: 'c1',
    messageId: 'l1',
    peerUserId: 'u2',
    body: 'secret',
    sealed: 'ab' * 32,
    receivedAtMicros: server.microsecondsSinceEpoch,
    budgetMs: 3000,
  );

  expect(
    writeResult,
    known ? 'saved' : 'inbox_skip',
    reason: 'writePushInbox result',
  );

  store = h.open(owner: 'u1', key: key);
  addTearDown(store.close);

  final engine = ScriptEngine();
  engine.answer[ct('l1')] = () => Ok(encodeEnvelope(id: 'l1', text: 'secret'));

  final codes = DriftSecurityCodeStore(
    store: store,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  final opener = StoreMessageOpener(
    me: () => 'u1',
    engine: () => engine,
    store: () => store,
    peerKey: FakePeerKeys().call,
    memory: () => codes,
  );

  addTearDown(opener.dispose);

  return {'store': store, 'codes': codes, 'opener': opener, 'conv': conv};
}

Map<String, String> bodies(List<Message> out) => {
  for (final m in out) m.id: m.body,
};

void main() {
  test('honest road: the server gives the chat and the message, its time replaces the far one', () async {
    final setupResult = await setup(known: false);
    final codes = setupResult['codes'] as DriftSecurityCodeStore;
    expect((await codes.heldSince('c1'))?.microsecondsSinceEpoch, far);

    final store = setupResult['store'] as DriftMessageStore;
    await DriftChatListSnapshotStore(store).save('u1', const [
      Conversation(
        id: 'c1',
        other: Member(userId: 'u2', displayName: 'Bob'),
      ),
    ]);

    final opener = setupResult['opener'] as StoreMessageOpener;
    final out = await opener.open([
      plain('p1', const Duration(hours: 3)),
      plain('p2', const Duration(hours: 1)),
      locked,
    ]);

    expect(
      (await codes.heldSince('c1'))?.microsecondsSinceEpoch,
      server.microsecondsSinceEpoch,
    );
    expect(bodies(out), {'p1': 'words p1', 'p2': 'words p2', 'l1': 'secret'});
  });

  test('honest road from a mark written by hand with year 9999', () async {
    final setupResult = await setup(known: false);
    final codes = setupResult['codes'] as DriftSecurityCodeStore;
    await codes.markHeld('c1', DateTime.utc(9999));

    final store = setupResult['store'] as DriftMessageStore;
    await DriftChatListSnapshotStore(store).save('u1', const [
      Conversation(
        id: 'c1',
        other: Member(userId: 'u2', displayName: 'Bob'),
      ),
    ]);

    final opener = setupResult['opener'] as StoreMessageOpener;
    final out = await opener.open([
      plain('p1', const Duration(hours: 3)),
      plain('p2', const Duration(hours: 1)),
      locked,
    ]);

    expect(
      (await codes.heldSince('c1'))?.microsecondsSinceEpoch,
      server.microsecondsSinceEpoch,
    );
    expect(bodies(out), {'p1': 'words p1', 'p2': 'words p2', 'l1': 'secret'});
  });

  for (final known in [true, false]) {
    test(
      'known=$known: forged later plain text, live, no range held: shown locked',
      () async {
        final setupResult = await setup(known: known);
        final opener = setupResult['opener'] as StoreMessageOpener;
        final forged = plain('f1', const Duration(hours: -2));
        final out = await opener.open([forged], fresh: true);
        expect(out.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      'known=$known: forged later plain text, live, range held: shown locked',
      () async {
        final setupResult = await setup(known: known, range: true);
        final opener = setupResult['opener'] as StoreMessageOpener;
        final forged = plain('f1', const Duration(hours: -2));
        final out = await opener.open([forged], fresh: true);
        expect(out.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      'known=$known: forged later plain text, page inside the range: shown locked',
      () async {
        final setupResult = await setup(known: known, range: true);
        final opener = setupResult['opener'] as StoreMessageOpener;
        final forged = plain('f1', const Duration(hours: -2));
        final out = await opener.open([forged]);
        expect(out.single.body, lockedBodyPlaceholder);
      },
    );
  }
}
