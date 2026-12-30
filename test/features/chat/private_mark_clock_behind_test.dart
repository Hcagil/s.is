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

import 'data/store/store_harness.dart' show StoreHarness;
import '../../support/opener_fakes.dart';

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

Future<void> run({
  required Duration phoneBehind,
  required bool storedBefore,
  bool laterPlain = false,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  var store = h.open(owner: 'u1', key: key);
  await DriftChatListSnapshotStore(store).save('u1', const [
    Conversation(
      id: 'c1',
      other: Member(userId: 'u2', displayName: 'Bob'),
    ),
  ]);
  final old = [
    plain('p1', const Duration(hours: 3)),
    plain('p2', const Duration(hours: 1)),
  ];
  if (storedBefore) await store.upsertAll(old);
  await store.close();

  final phone = server.subtract(phoneBehind);
  expect(
    writePushInbox(
      path: h.file.path,
      keyHex: key,
      conversationId: 'c1',
      messageId: 'l1',
      peerUserId: 'u2',
      body: 'secret',
      sealed: 'ab' * 32,
      receivedAtMicros: phone.microsecondsSinceEpoch,
      budgetMs: 3000,
    ),
    'saved',
    reason: 'setup',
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

  final out = await opener.open([
    ...old,
    locked,
    if (laterPlain) plain('p3', const Duration(hours: -1)),
  ]);
  opener.dispose();

  expect(
    (await codes.heldSince('c1'))!.microsecondsSinceEpoch,
    server.microsecondsSinceEpoch,
    reason: 'setup: the server time won',
  );
  expect(
    {
      for (final m in out)
        if (m.id != 'l1') m.id: m.body,
    },
    {
      'p1': 'words p1',
      'p2': 'words p2',
      if (laterPlain) 'p3': lockedBodyPlaceholder,
    },
  );
}

void main() {
  test(
    '8 control: phone clock right, older plain texts stay readable',
    () => run(phoneBehind: Duration.zero, storedBefore: false),
  );

  test(
    '8 phone clock a day behind, texts not yet stored: older plain texts stay readable',
    () => run(phoneBehind: const Duration(days: 1), storedBefore: false),
  );

  test(
    '8 phone clock a day behind, texts already stored: older plain texts stay readable',
    () => run(phoneBehind: const Duration(days: 1), storedBefore: true),
  );

  test(
    'after the app opens the locked row the server time holds: later plain text locked, earlier not',
    () => run(
      phoneBehind: const Duration(days: 1),
      storedBefore: false,
      laterPlain: true,
    ),
  );
}
