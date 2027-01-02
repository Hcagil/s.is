import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/opener_fakes.dart';
import '../../support/stays_private_rig.dart' show Mark;
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

Future<List<Message>> run({required bool switched}) async {
  final h = await StoreHarness.create();
  final storeA = h.open(owner: 'me', key: await h.newKey());
  final h2 = await StoreHarness.create();
  final storeB = h2.open(owner: 'other', key: await h2.newKey());
  addTearDown(storeA.close);
  addTearDown(storeB.close);

  final markA = Mark(private: false);
  final markB = Mark(private: false);
  markA.broken = true;
  var who = 'me';

  Future<Result<ClaimedKeys?>> key(String u) async => Ok(keysOf(u));

  final opener = StoreMessageOpener(
    me: () => who,
    engine: () => null,
    store: () => who == 'me' ? storeA : storeB,
    memory: () => who == 'me' ? markA : markB,
    peerKey: key,
  );
  addTearDown(opener.dispose);

  final shown = <Message>[];
  final sub = opener.reopened.listen(shown.add);
  addTearDown(sub.cancel);

  await opener.open([
    Message(
      id: 'p1',
      conversationId: 'c1',
      senderId: 'bob',
      body: 'plain words',
      createdAt: at(5),
    ),
  ]);

  markA.broken = false;
  if (switched) {
    markA.onAsk = () => who = 'other';
  }

  await Future<void>.delayed(const Duration(seconds: 7));
  await pumpEventQueue();
  if (!switched) {
    await waitFor(
      () => shown.isNotEmpty,
      () => 'the held plain text was never told',
    );
  }
  return shown;
}

void main() {
  test(
    'account switched while a held plain text is judged: not told',
    () async {
      expect(await run(switched: true), isEmpty);
    },
  );

  test('control: same member, the held plain text is told', () async {
    expect((await run(switched: false)).map((m) => m.body), ['plain words']);
  });
}
