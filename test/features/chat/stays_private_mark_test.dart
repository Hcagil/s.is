import 'package:flutter_test/flutter_test.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

Message locked(String id, {int t = 0}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: lockedBodyPlaceholder,
  createdAt: at(t),
  ciphertext: ct(id),
  olmType: 1,
);

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore real;
  late ScriptEngine engine;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    real = h.open(owner: 'me', key: key);
    engine = ScriptEngine();
    addTearDown(real.close);
  });

  void opens(String id, String text) =>
      engine.answer[ct(id)] = () => Ok(encodeEnvelope(id: id, text: text));

  StoreMessageOpener make({
    required DriftMessageStore Function() store,
    CipherChatMemory? mem,
    String Function()? me,
  }) {
    final o = StoreMessageOpener(
      me: me ?? () => 'me',
      engine: () => engine,
      store: store,
      peerKey: FakePeerKeys().call,
      memory: () => mem ?? FakeSecurityCodeStore(),
    );
    addTearDown(o.dispose);
    return o;
  }

  test(
    'a real earlier mark stays when the far-future mark is written',
    () async {
      final codes = DriftSecurityCodeStore(
        store: real,
        sessions: OlmKeyEngine(),
        pickleKey: _PickleKey(),
      );
      final far = DateTime.utc(9999);
      await codes.markHeld('c1', at(1));
      await codes.markHeld('c1', far);
      expect((await codes.heldSince('c1'))!.isAtSameMomentAs(at(1)), isTrue);
    },
  );

  test('a later locked message brings the far-future mark down', () async {
    final codes = DriftSecurityCodeStore(
      store: real,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    );
    final far = DateTime.utc(9999);
    await codes.markHeld('c1', far);
    opens('l1', 'hello');
    await make(store: () => real, mem: codes).open([locked('l1', t: 5)]);
    expect((await codes.heldSince('c1'))!.isAtSameMomentAs(at(5)), isTrue);
  });
}
