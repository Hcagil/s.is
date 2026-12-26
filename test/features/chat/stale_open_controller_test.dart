import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';

import '../../support/opener_fakes.dart' show ct;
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

Message row(App a, String id) => a.shown().firstWhere((m) => m.id == id);

Future<App> restarted(App a) async {
  a.c.dispose();
  final b = App(a.store, a.chat);
  await quiet();
  openChat(b, 'c1');
  await quiet();
  return b;
}

Future<App> withOlderStored() async {
  final a = await start();
  a.chat.history['c1'] = history(60);
  openChat(a, 'c1');
  await quiet();
  await until('the first page is on screen', () => a.shown().length >= 50);
  await a.c.read(messagesProvider.notifier).loadOlder();
  await quiet();
  return restarted(a);
}

void openChat(App a, String conv) {
  a.c.read(openConversationProvider.notifier).open(conv);
  a.c.listen(messagesProvider, (_, _) {});
}

void main() {
  for (final conv in ['c1', 'g1']) {
    test(
      'a locked text received through the change feed survives an empty first page ($conv)',
      () async {
        final a = await start();
        a.chat.history[conv] = [];
        await a.c.read(storeSyncProvider).run();
        a.chat.gate = Completer<void>();
        openChat(a, conv);
        await quiet();
        final row = Message(
          id: '11111111-1111-4111-8111-111111111111',
          conversationId: conv,
          senderId: 'u2',
          body: lockedBodyPlaceholder,
          createdAt: DateTime.now(),
          ciphertext: ct('received'),
          olmType: 1,
        );
        a.engine.plain = encodeEnvelope(id: row.id, text: 'secret hi');
        a.chat.history[conv] = [row];
        a.chat.feed = [row];
        await a.c.read(storeSyncProvider).run();
        await quiet();
        await lookAgain(() async {
          expect(await stored(a, row.id), [
            'secret hi',
          ], reason: 'setup: stored through the feed');
        });
        final held = a.chat.gate!;
        a.chat.gate = Completer<void>();
        held.complete();
        await quiet();
        await quiet();
        await lookAgain(() async {
          expect(a.chat.staleAnswers, greaterThan(0));
          expect(await stored(a, row.id), [
            'secret hi',
          ], reason: 'empty page: store');
          expect(
            a.shown().map((m) => m.body),
            contains('secret hi'),
            reason: 'empty page: screen',
          );
        });
      },
    );
  }

  test('an edit received while an older page is on the way stays', () async {
    final b = await withOlderStored();
    await until('the first page is on screen', () => b.shown().length >= 50);
    final target = b.shown().first;
    final gate = b.chat.holdAround();
    await until('the first page is on screen', () => b.shown().length >= 50);
    final older = b.c.read(messagesProvider.notifier).loadOlder();
    await until(
      'the older page is asked',
      () => b.chat.calls.any((x) => x.startsWith('around:')),
    );
    await quiet();
    b.chat.serverEdit(
      b.chat.history['c1']!.firstWhere((m) => m.id == target.id),
      'changed',
    );
    await quiet();
    await lookAgain(() async {
      expect(await stored(b, target.id), [
        'changed',
      ], reason: 'setup: the edit was stored');
    });
    gate.complete();
    await older;
    await quiet();
    await lookAgain(() async {
      expect(b.chat.calls.where((x) => x.startsWith('around:')), isNotEmpty);
      expect(row(b, target.id).body, 'changed', reason: 'older page: screen');
      expect(await stored(b, target.id), [
        'changed',
      ], reason: 'older page: store');
    });
  });

  test(
    'an edit received while a jump to an older message is on the way stays',
    () async {
      final b = await withOlderStored();
      final old = b.chat.history['c1']![5];
      final gate = b.chat.holdAround();
      await until('the first page is on screen', () => b.shown().length >= 50);
      final jump = b.c.read(messagesProvider.notifier).jumpToAround(old);
      await until(
        'the older page is asked',
        () => b.chat.calls.any((x) => x.startsWith('around:')),
      );
      await quiet();
      b.chat.serverEdit(b.chat.history['c1']![5], 'changed');
      await quiet();
      gate.complete();
      await jump;
      await quiet();
      await lookAgain(() async {
        expect(row(b, old.id).body, 'changed', reason: 'jump: screen');
        expect(
          await stored(b, old.id),
          isNot(['hay 5']),
          reason: 'jump: store',
        );
      });
    },
  );

  test(
    'an edit made while a jump to an older message is on the way stays',
    () async {
      final b = await withOlderStored();
      final old = b.chat.history['c1']![5];
      // replace with own message before holdAround
      final mine = Message(
        id: old.id,
        conversationId: 'c1',
        senderId: 'u1',
        body: old.body,
        createdAt: old.createdAt,
      );
      b.chat.history['c1']![5] = mine;
      b.enc.rows[mine.id] = mine;
      final gate = b.chat.holdAround();
      await until('the first page is on screen', () => b.shown().length >= 50);
      final jump = b.c.read(messagesProvider.notifier).jumpToAround(old);
      await until(
        'the older page is asked',
        () => b.chat.calls.any((x) => x.startsWith('around:')),
      );
      await quiet();
      await b.c.read(messagesProvider.notifier).editMessage(mine, 'changed');
      gate.complete();
      await jump;
      await quiet();
      await lookAgain(() async {
        expect(row(b, old.id).body, 'changed', reason: 'jump: screen');
        expect(
          await stored(b, old.id),
          isNot(['hay 5']),
          reason: 'jump: store',
        );
      });
    },
  );
}
