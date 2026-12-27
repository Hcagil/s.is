// What happens while the missed pages are being read: deletes, an edit, a send.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'stale_page_controller_test.dart' hide main;

Future<void> arrives(String what, FutureOr<bool> Function() done) async {
  final start = DateTime.now();
  while (!await done()) {
    if (DateTime.now().difference(start) > const Duration(seconds: 120)) {
      fail('never happened: $what');
    }
    await Future.delayed(const Duration(milliseconds: 20));
  }
}

int around(App a) =>
    a.chat.calls.where((x) => x.startsWith('around:c1')).length;

List<String> ids(int from, int to) => [for (var i = from; i < to; i++) 'n$i'];

List<String> shownIds(App a) => [for (final m in a.shown()) m.id];

Message msg(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

Message mine(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u1',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

Future<App> openWith(List<Message> history) async {
  final a = await start();
  a.chat.answersBefore = true;
  a.chat.history['c1'] = [...history];
  a.c.read(openConversationProvider.notifier).open('c1');
  a.c.listen(messagesProvider, (_, _) {});
  await arrives(
    'open',
    () => a.shown().isNotEmpty && a.shown().last.id == history.last.id,
  );
  await quiet();
  return a;
}

Future<List<Object?>> storedIds(App a) async => (await select(
  a.store,
  "SELECT id FROM messages WHERE conversation_id = 'c1'",
)).map((r) => r['id']).toList();

void miss(App a) =>
    a.chat.history['c1']!.addAll([for (var i = 60; i < 190; i++) msg(i)]);

void main() {
  const timeout = Timeout(Duration(minutes: 5));
  void during(
    String name,
    Future<void> Function(
      App a,
      MessagesController n,
      Message Function(String) row,
    )
    act,
    Future<void> Function(App a) check,
  ) {
    test(name, () async {
      final a = await openWith([
        for (var i = 0; i < 60; i++) i == 53 || i == 54 ? mine(i) : msg(i),
      ]);
      miss(a);
      final held = a.chat.holdAround();
      final n = a.c.read(messagesProvider.notifier);
      n.verifyNewest(force: true);
      await arrives('page asked', () => around(a) == 1);
      await act(a, n, (id) => a.shown().firstWhere((m) => m.id == id));
      await quiet();
      held.complete();
      await quiet();
      await quiet();
      a.chat.deliver(msg(190));
      await arrives('the live one', () => shownIds(a).contains('n190'));
      await quiet();
      expect(
        shownIds(a),
        containsAll(ids(60, 191)),
        reason: 'no hole below the reading place',
      );
      await check(a);
    }, timeout: timeout);
  }

  late String sentId;

  during(
    'edited while a page of missed ones is out',
    (a, n, row) async {
      a.enc.rows['n53'] = mine(53);
      await n.editMessage(row('n53'), 'changed');
    },
    (a) async {
      expect(a.shown().firstWhere((m) => m.id == 'n53').body, 'changed');
    },
  );

  during(
    'sent while a page of missed ones is out',
    (a, n, row) async {
      sentId = a.q.enqueue('c1', body: 'sent during').id;
      await arrives('sent', () => a.enc.sends.isNotEmpty);
    },
    (a) async {
      expect(shownIds(a), contains(sentId));
      expect(await storedIds(a), contains(sentId));
    },
  );

  during(
    'deleted for me while a page of missed ones is out',
    (a, n, row) async {
      await n.hideForMe(row('n55'));
    },
    (a) async {
      expect(shownIds(a), isNot(contains('n55')));
      expect(await storedIds(a), isNot(contains('n55')));
    },
  );

  during(
    'deleted for everyone while a page of missed ones is out',
    (a, n, row) async {
      await n.deleteForEveryone(row('n54'));
    },
    (a) async {
      expect(
        a.shown().where((m) => m.id == 'n54').map((m) => m.body),
        isNot(contains('hay 54')),
      );
    },
  );
}
