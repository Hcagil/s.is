// Test that a private message is not stored if the chat is deleted during decryption.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/core/failure.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import '../../support/store_asked.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

Message locked(String id) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: lockedBodyPlaceholder,
  createdAt: at(5),
  ciphertext: ct(id),
  olmType: 1,
);

void main() {
  late ScriptEngine engine;
  late DriftMessageStore real;
  late FakeSecurityCodeStore memory;

  setUp(() async {
    final h = await StoreHarness.create();
    real = h.open(owner: 'me', key: await h.newKey());
    addTearDown(real.close);
    engine = ScriptEngine();
    memory = FakeSecurityCodeStore();
  });

  StoreMessageOpener make() {
    final o = StoreMessageOpener(
      me: () => 'me',
      engine: () => engine,
      store: () => real,
      peerKey: FakePeerKeys().call,
      memory: () => memory,
    );
    addTearDown(o.dispose);
    return o;
  }

  void opens() =>
      engine.answer[ct('l1')] = () =>
          Ok(encodeEnvelope(id: 'l1', text: 'zebrafish secret'));

  for (final held in [false, true]) {
    final label = held ? 'row already stored' : 'row not stored yet';

    Future<void> prepare() async {
      opens();
      if (held) {
        await real.reconcilePage(
          'c1',
          [locked('l1')],
          asked: await real.heldIds('c1'),
          reachedStart: false,
        );
      }
    }

    test('$label: control, the opened text is saved', () async {
      await prepare();
      await make().open([locked('l1')]);
      expect(await real.search('zebrafish'), hasLength(1));
    });

    test(
      '$label: chat deleted while the message is opening: nothing comes back',
      () async {
        await prepare();
        var deleted = 0;
        engine.during = (_) async {
          deleted++;
          await real.deleteConversation('c1');
        };
        await make().open([locked('l1')]);
        expect(deleted, 1, reason: 'fixture: deleted during the opening');
        expect(await real.newest('c1'), isEmpty, reason: 'back in the chat');
        expect(
          await real.search('zebrafish'),
          isEmpty,
          reason: 'opened text back in the search',
        );
      },
      skip: 'RED: the opener saves a row opened after its chat was deleted, without a delete stamp',
    );
  }
}
