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

Message plain(String id, {int t = 0}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: 'plain text',
  createdAt: at(t),
);

class _SwitchingMark extends FakeSecurityCodeStore {
  void Function()? onAsk;
  @override
  Future<DateTime?> heldSince(String conversationId) async {
    final a = await super.heldSince(conversationId);
    onAsk?.call();
    return a;
  }
}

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

  test('account switched while a page is judged: the old account\'s opened texts are not returned', () async {
    var who = 'me';
    var switched = false;
    final mark = _SwitchingMark()..held['c1'] = at(100);
    mark.onAsk = () {
      if (engine.calls.isNotEmpty) {
        who = 'other';
        switched = true;
      }
    };
    opens('l1', 'locked hello');
    final o = make(store: () => real, mem: mark, me: () => who);
    final r = await o.open([locked('l1', t: 5), plain('p', t: 6)]);
    expect(
      switched,
      isTrue,
      reason: 'setup: switched after the locked text was opened',
    );
    expect(r.map((m) => m.body), isNot(contains('locked hello')));
  });

  test('a write while the store is closing throws', () async {
    final closing = real.close();
    await expectLater(real.upsertAll([plain('p')]), throwsA(anything));
    await closing;
  });

  test('a write on a closed store throws', () async {
    await real.close();
    await expectLater(real.upsertAll([plain('p')]), throwsA(anything));
  });

  test('the mark write on a closed store throws', () async {
    final codes = DriftSecurityCodeStore(
      store: real,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    );
    await real.close();
    await expectLater(codes.markHeld('c1', at(1)), throwsA(anything));
  });

  test('the store closes during an opening: the message can still be opened afterwards', () async {
    opens('l1', 'locked hello');
    engine.during = (_) => real.close();
    final first = make(store: () => real);
    try {
      await first.open([locked('l1', t: 5)]);
    } catch (_) {}
    engine.during = null;
    final again = h.open(owner: 'me', key: key);
    addTearDown(again.close);
    final r = await make(store: () => again).open([locked('l1', t: 5)]);
    expect(r.single.body, 'locked hello');
  });

  test('control: an open store keeps the write', () async {
    await real.upsertAll([plain('p')]);
    expect((await real.newest('c1')).single.body, 'plain text');
  });
}
