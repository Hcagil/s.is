import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:sis/features/chat/domain/message.dart';

import '../../support/opener_fakes.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';

import 'data/store/store_harness.dart' show StoreHarness;
import '../../support/stays_private_rig.dart';

/// Helper that opens a page with the rig and returns the opened messages.
Future<List<Message>> readPage(
  WidgetTester t,
  Mark mark,
  List<Message> page,
  Map<String, String> texts,
) async {
  late List<Message> out;
  await t.runAsync(() async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    final store = h.open(owner: 'u1', key: key);
    final engine = ScriptEngine();
    for (final e in texts.entries) {
      engine.answer[ct(e.key)] = () =>
          Ok(encodeEnvelope(id: e.key, text: e.value));
    }
    final opener = StoreMessageOpener(
      me: () => 'u1',
      engine: () => engine,
      store: () => store,
      peerKey: FakePeerKeys().call,
      memory: () => mark,
    );
    out = await opener.open(page);
    opener.dispose();
    await store.close();
  });
  return out;
}

void main() {
  testWidgets(
    'A1 phone clock an hour behind: older partner text stays readable',
    (WidgetTester t) async {
      final mark = Mark(private: false);
      final rig = Rig(mark: mark);
      await hop(t);
      rig.q.enqueue('c1', body: 'first locked');
      await hop(t);
      expect(rig.enc.sends, hasLength(1));
      expect(mark.held['c1'], isNotNull);
      rig.c.dispose();
      await t.pump(const Duration(seconds: 30));

      final older = DateTime.now().add(const Duration(minutes: 30));
      final page = [
        Message(
          id: 'p',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'older words',
          createdAt: older,
        ),
      ];
      final out = await readPage(t, mark, page, {});
      expect(out.single.body, 'older words');
    },
  );

  testWidgets(
    'A2 phone clock an hour ahead: plain text after locked not shown',
    (WidgetTester t) async {
      final mark = Mark(private: false);
      final rig = Rig(mark: mark);
      await hop(t);
      rig.q.enqueue('c1', body: 'first locked');
      await hop(t);
      expect(rig.enc.sends, hasLength(1));
      expect(mark.held['c1'], isNotNull);
      rig.c.dispose();
      await t.pump(const Duration(seconds: 30));

      final first = DateTime.now().subtract(const Duration(hours: 1));
      final later = first.add(const Duration(minutes: 10));
      final page = [
        Message(
          id: 'own',
          conversationId: 'c1',
          senderId: 'u1',
          body: lockedBodyPlaceholder,
          createdAt: first,
          ciphertext: ct('own'),
          olmType: 1,
        ),
        Message(
          id: 'p',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'older words',
          createdAt: later,
        ),
      ];
      final out = await readPage(t, mark, page, {});
      expect(out.firstWhere((m) => m.id == 'p').body, isNot('older words'));
    },
  );

  testWidgets('A3 control: never private chat shows plain text', (
    WidgetTester t,
  ) async {
    final mark = Mark(private: false);
    final page = [
      Message(
        id: 'p',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'older words',
        createdAt: DateTime.now(),
      ),
    ];
    final out = await readPage(t, mark, page, {});
    expect(out.single.body, 'older words');
  });
}
