import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'stale_page_controller_test.dart' hide main;

List<Message> history(int n) => [
  for (var i = 0; i < n; i++)
    Message(
      id: 'h$i',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'hay $i',
      createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
    ),
];

Future<List<Object?>> stored(App a, String id) async => [
  for (final r in await select(
    a.store,
    "SELECT body FROM messages WHERE id = '$id'",
  ))
    r['body'],
];

void openChat(App a, String conv) {
  a.c.read(openConversationProvider.notifier).open(conv);
  a.c.listen(messagesProvider, (_, _) {});
}

Future<Message> send(App a) async {
  final m = a.q.enqueue('c1', body: 'old text');
  await until('sent', () => a.enc.sends.isNotEmpty);
  await quiet();
  return m;
}

Future<void> there(App a, Message m, String why) async {
  await lookAgain(() async {
    expect(
      a.shown().map((x) => x.body),
      contains('old text'),
      reason: '$why: screen',
    );
    expect(await stored(a, m.id), ['old text'], reason: '$why: store');
  });
}

void main() {
  test('an older page asked before the send', () async {
    final a = await start();
    a.chat.history['c1'] = history(60);
    openChat(a, 'c1');
    await quiet();
    final gate = a.chat.holdAround();
    await until('the first page is on screen', () => a.shown().length >= 50);
    final older = a.c.read(messagesProvider.notifier).loadOlder();
    await until(
      'the older page is asked',
      () => a.chat.calls.any((x) => x.startsWith('around:')),
    );
    await quiet();
    final m = await send(a);
    gate.complete();
    await older;
    await quiet();
    await lookAgain(() async {
      expect(a.chat.calls.where((x) => x.startsWith('around:')), isNotEmpty);
    });
    await there(a, m, 'older page');
  });

  test('a catch-up asked before the send', () async {
    final a = await start();
    a.chat.history['c1'] = history(1);
    openChat(a, 'c1');
    await quiet();
    a.chat.feed = List.of(a.chat.history['c1']!);
    a.chat.changeGate = Completer<void>();
    final run = a.c.read(storeSyncProvider).run();
    await quiet();
    unawaited(run.catchError((_) {}));
    final run2 = a.c.read(storeSyncProvider).run();
    await quiet();
    final m = await send(a);
    a.chat.changeGate!.complete();
    a.chat.changeGate = null;
    await run2;
    await quiet();
    await lookAgain(() async {
      expect(a.chat.changesAsked, greaterThan(0));
    });
    await there(a, m, 'catch-up');
  });

  test('after a restart the sent text is there', () async {
    final a = await start();
    a.chat.history['c1'] = history(1);
    final page = a.chat.gate = Completer<void>();
    openChat(a, 'c1');
    await quiet();
    final m = await send(a);
    a.chat.gate = Completer<void>();
    page.complete();
    await quiet();
    a.c.dispose();
    a.chat.gate = null;
    final b = App(a.store, a.chat);
    await quiet();
    openChat(b, 'c1');
    await quiet();
    await quiet();
    await there(b, m, 'after restart');
  });
}
