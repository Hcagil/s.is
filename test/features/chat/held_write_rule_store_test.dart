import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'data/store/store_harness.dart' show StoreHarness, at;
import '../../support/store_asked.dart';

Message m(String body, {int? edited}) => Message(
  id: 'e',
  conversationId: 'c1',
  senderId: 'bob',
  body: body,
  createdAt: at(1),
  editedAt: edited == null ? null : at(edited),
);

Message gone() => Message(
  id: 'e',
  conversationId: 'c1',
  senderId: 'bob',
  body: '',
  createdAt: at(1),
  deletion: MessageDeletion.placeholder,
);

void main() {
  late DriftMessageStore real;
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    real = h.open(owner: 'me', key: key);
    addTearDown(real.close);
  });

  Future<Message> stored() async =>
      (await real.newest('c1')).firstWhere((x) => x.id == 'e');

  final writers = <String, Future<void> Function(Message)>{
    'upsertAll': (x) => real.upsertAll([x]),
    'reconcilePage': (x) async => real.reconcilePage(
      'c1',
      [x],
      asked: await real.heldIds('c1'),
      reachedStart: false,
    ),
    'extendOlder': (x) async {
      await real.reconcilePage(
        'c1',
        [
          Message(
            id: 'z',
            conversationId: 'c1',
            senderId: 'bob',
            body: 'filler',
            createdAt: at(100),
          ),
        ],
        asked: await real.heldIds('c1'),
        reachedStart: false,
      );
      await real.extendOlder('c1', [x], reachedStart: false);
    },
  };

  for (final w in writers.entries) {
    test('${w.key}: a newer edit gets in', () async {
      await real.upsertAll([m('one')]);
      await w.value(m('two', edited: 2));
      expect((await stored()).body, 'two');
    });

    test('${w.key}: an older edit does not overwrite', () async {
      await real.upsertAll([m('new', edited: 3)]);
      await w.value(m('old', edited: 2));
      expect((await stored()).body, 'new');
    });

    test(
      '${w.key}: the never edited form does not overwrite an edit',
      () async {
        await real.upsertAll([m('new', edited: 3)]);
        await w.value(m('first'));
        expect((await stored()).body, 'new');
      },
    );

    test('${w.key}: a delete for everyone gets in over an edit', () async {
      await real.upsertAll([m('new', edited: 3)]);
      await w.value(gone());
      expect((await stored()).deletion, MessageDeletion.placeholder);
    });

    test('${w.key}: the same edit time still gets in', () async {
      await real.upsertAll([m('a', edited: 3)]);
      await w.value(m('b', edited: 3));
      expect((await stored()).body, 'b');
    });
  }
}
