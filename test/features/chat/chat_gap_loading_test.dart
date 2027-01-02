// No hole in a chat: more than a page of messages arrives while the chat's
// first page is still out.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'stale_page_controller_test.dart' hide main;

Message msg(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

/// Waits for the thing itself, with a limit.
Future<void> arrives(String what, FutureOr<bool> Function() done) async {
  final end = DateTime.now().add(const Duration(seconds: 120));
  while (!await done()) {
    if (DateTime.now().isAfter(end)) fail('never happened: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Every list the screen gets must be an unbroken run of n0..n{last}.
List<String> holes = [];
void watch(App a) {
  a.c.listen(messagesProvider, (_, next) {
    final ids = [for (final m in next.value ?? const <Message>[]) m.id];
    if (ids.isEmpty) return;
    final first = int.parse(ids.first.substring(1));
    for (var k = 0; k < ids.length; k++) {
      if (ids[k] != 'n${first + k}') {
        holes.add('after ${ids[k == 0 ? 0 : k - 1]} comes ${ids[k]}');
        return;
      }
    }
  });
}

Future<int> stored(App a) async => (await select(
  a.store,
  "SELECT id FROM messages WHERE conversation_id = 'c1'",
)).length;

Future<void> scrollToTheStart(App a) async {
  while (a.shown().first.id != 'n0') {
    final before = a.shown().length;
    await a.c.read(messagesProvider.notifier).loadOlder();
    await arrives(
      'older rows above ${a.shown().first.id}',
      () => a.shown().length > before,
    );
  }
}

void main() {
  setUp(() => holes = []);

  for (final old in [1, 60, 0]) {
    for (final late in [50, 51, 60, 130, 500, 501]) {
      test(
        '$old older rows, $late arrive while the first page is out',
        () async {
          // FILL
          final a = await start();
          a.chat.answersBefore = true;
          a.chat.history['c1'] = [for (var i = 0; i < old; i++) msg(i)];
          await a.c.read(storeSyncProvider).run();
          a.c.read(openConversationProvider.notifier).open('c1');
          a.c.listen(messagesProvider, (_, _) {});
          await quiet();
          a.c.dispose();

          final b = App(a.store, a.chat);
          b.chat.gate = Completer<void>();
          await quiet();

          watch(b);
          b.c.read(openConversationProvider.notifier).open('c1');
          await quiet();

          final fresh = [for (var i = old; i < old + late; i++) msg(i)];
          b.chat.history['c1'] = [for (var i = 0; i < old + late; i++) msg(i)];
          b.chat.feed = fresh;

          await b.c.read(storeSyncProvider).run();
          await arrives(
            'the feed stored the rows',
            () async => await stored(b) >= late,
          );

          final held = b.chat.gate!;
          b.chat.gate = Completer<void>();
          held.complete();

          await arrives(
            'the newest row on screen',
            () =>
                b.shown().isNotEmpty &&
                b.shown().last.id == 'n${old + late - 1}',
          );
          await quiet();

          expect(holes, isEmpty, reason: 'shown list skipped rows');
          expect(
            await stored(b),
            greaterThanOrEqualTo(late),
            reason: 'nothing that came in is missing or deleted',
          );

          b.chat.gate = null;
          await scrollToTheStart(b);

          expect(b.shown().map((m) => m.id), [
            for (var i = 0; i < old + late; i++) 'n$i',
          ]);
          expect(holes, isEmpty);
          expect(await stored(b), old + late);
        },
        timeout: const Timeout(Duration(minutes: 5)),
      );
    }
  }
}
