import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'stale_page_controller_test.dart' hide main;

Message other(String id, String conv, String body) => Message(
  id: id,
  conversationId: conv,
  senderId: 'u2',
  body: body,
  createdAt: DateTime.utc(2026, 1, 1),
);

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

Future<App> holdReopen(App a) async {
  final n = a.chat.calls.where((x) => x == 'messages:c1').length;
  await until(
    'the first page is stored',
    () async => (await stored(a, 'old1')).isNotEmpty,
  );
  a.c.dispose();
  a.chat.gate = Completer<void>();
  final b = App(a.store, a.chat);
  await quiet();
  openChat(b, 'c1');
  await until(
    'the page is asked',
    () => b.chat.calls.where((x) => x == 'messages:c1').length > n,
  );
  await quiet();
  return b;
}

Future<void> release(App a) async {
  final before = a.chat.staleAnswers;
  final g = a.chat.gate!;
  a.chat.gate = Completer<void>(); // later reads stay unanswered
  g.complete();
  await quiet();
  await quiet();
  await lookAgain(() async {
    expect(
      a.chat.staleAnswers,
      greaterThan(before),
      reason: 'setup: a held page was answered',
    );
  });
}

void main() {
  test('a message received while a page is asked stays', () async {
    final a = await start();
    a.chat.history['c1'] = [other('old1', 'c1', 'earlier')];
    openChat(a, 'c1');
    await quiet();
    final b = await holdReopen(a);
    b.chat.deliver(
      Message(
        id: 'new1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'fresh',
        createdAt: DateTime.now(),
      ),
    );
    await quiet();
    await release(b);
    await lookAgain(() async {
      expect(b.shown().map((m) => m.id), contains('new1'));
      expect(await stored(b, 'new1'), ['fresh']);
    });
  });

  test('a message deleted while a page is asked does not come back', () async {
    final a = await start();
    a.chat.history['c1'] = [
      Message(
        id: 'old1',
        conversationId: 'c1',
        senderId: 'u1',
        body: 'earlier',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    ];
    openChat(a, 'c1');
    await quiet();
    final b = await holdReopen(a);
    await until(
      'old1 is on screen',
      () => b.shown().any((m) => m.id == 'old1'),
    );
    final r = await b.c
        .read(messagesProvider.notifier)
        .deleteForEveryone(b.shown().firstWhere((m) => m.id == 'old1'));
    await lookAgain(() async {
      expect(r, isA<Ok<void>>());
    });
    await quiet();
    await release(b);
    await lookAgain(() async {
      expect(
        b.shown().where((m) => m.id == 'old1' && m.body == 'earlier'),
        isEmpty,
      );
      expect(await stored(b, 'old1'), isNot(contains('earlier')));
    });
  });

  test('an old text does not come over an edit', () async {
    final a = await start();
    a.chat.history['c1'] = [other('old1', 'c1', 'earlier')];
    openChat(a, 'c1');
    await quiet();
    final b = await holdReopen(a);
    b.chat.serverEdit(b.chat.history['c1']!.first, 'changed');
    await quiet();
    await release(b);
    await lookAgain(() async {
      expect(b.shown().firstWhere((m) => m.id == 'old1').body, 'changed');
      expect(await stored(b, 'old1'), ['changed']);
    });
  });

  test(
    'a message gone on the server goes with the next answer asked after',
    () async {
      final a = await start();
      a.chat.history['c1'] = [other('old1', 'c1', 'earlier')];
      openChat(a, 'c1');
      await quiet();
      a.chat.history['c1']!.clear();
      openChat(a, 'g1');
      await quiet();
      openChat(a, 'c1');
      await quiet();
      await quiet();
      await lookAgain(() async {
        expect(a.shown().where((m) => m.id == 'old1'), isEmpty);
        expect(await stored(a, 'old1'), isEmpty);
      });
    },
  );

  test('a waiting message is never touched', () async {
    final a = await start();
    a.chat.history['c1'] = [other('old1', 'c1', 'earlier')];
    openChat(a, 'c1');
    await quiet();
    final b = await holdReopen(a);
    b.enc.sendAnswers.addAll([
      for (var i = 0; i < 20; i++)
        const Err(NetworkFailure('No connection', retryable: true)),
    ]);
    b.q.enqueue('c1', body: 'waiting text');
    await quiet();
    await release(b);
    await lookAgain(() async {
      expect(b.shown().map((x) => x.body), contains('waiting text'));
    });
  });
}
