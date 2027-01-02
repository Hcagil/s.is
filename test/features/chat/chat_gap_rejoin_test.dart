// No hole in a chat: it is open, joins the server again, and rows were missed.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/core/failure.dart';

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

Future<List<Object?>> storedIds(App a) async => (await select(
  a.store,
  "SELECT id FROM messages WHERE conversation_id = 'c1'",
)).map((row) => row['id']).toList();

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

Future<App> openWith(int old) async {
  final a = await start();
  a.chat.answersBefore = true;
  a.chat.history['c1'] = [for (var i = 0; i < old; i++) msg(i)];
  watch(a);
  a.c.read(openConversationProvider.notifier).open('c1');
  a.c.listen(messagesProvider, (_, _) {});
  await arrives(
    'open',
    () => a.shown().isNotEmpty && a.shown().last.id == 'n${old - 1}',
  );
  await quiet();
  return a;
}

void miss(App a, int old, int missed) {
  a.chat.history['c1'] = [for (var i = 0; i < old + missed; i++) msg(i)];
}

int around(App a) =>
    a.chat.calls.where((x) => x.startsWith('around:c1')).length;

void rejoin(App a) =>
    a.c.read(messagesProvider.notifier).verifyNewest(force: true);

Future<void> newestShown(App a, int n) =>
    arrives('n${n - 1} on screen', () => a.shown().last.id == 'n${n - 1}');

List<String> ids(int from, int to) => [for (var i = from; i < to; i++) 'n$i'];

List<String> shownIds(App a) => [for (final m in a.shown()) m.id];

void main() {
  setUp(() => holes = []);

  // Test group A
  for (final feed in [false, true]) {
    for (final missed in [1, 49, 50, 51, 60, 130, 500, 501, 700]) {
      test('$missed missed, change feed $feed', () async {
        final a = await openWith(60);
        miss(a, 60, missed);
        if (feed) {
          a.chat.feed = [for (var i = 60; i < 60 + missed; i++) msg(i)];
          await a.c.read(storeSyncProvider).run();
        }
        final calls = around(a);
        rejoin(a);
        await newestShown(a, 60 + missed);
        await quiet();
        expect(holes, isEmpty, reason: 'skipped rows');
        if (missed <= 49) {
          expect(
            around(a),
            calls,
            reason: 'one page reaches: nothing more is read',
          );
        }
        if (missed <= 130) {
          expect(
            shownIds(a),
            containsAll(ids(60, 60 + missed)),
            reason: 'all missed ones are shown',
          );
        }
        if (missed <= 130) {
          expect(
            await storedIds(a),
            containsAll(ids(10, 60 + missed)),
            reason: 'all stored, none deleted',
          );
        }
        await scrollToTheStart(a);
        expect(shownIds(a), ids(0, 60 + missed));
        expect(holes, isEmpty);
        expect(
          await storedIds(a),
          containsAll(ids(10, 60 + missed)),
          reason: 'the rows had before and every missed one are stored',
        );
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  }

  // Test B
  test(
    'the connection goes in the middle of the pages: no hole, it goes on later',
    () async {
      final a = await openWith(60);
      miss(a, 60, 200);
      final first = a.chat.holdAround();
      rejoin(a);
      // An app that asks for no page shows the newest at once, with the hole.
      bool newest() => a.shown().last.id == 'n259';
      await arrives('first page asked', () => around(a) == 1 || newest());
      a.chat.messagesAroundResult = const Err(offline);
      first.complete();
      await arrives('second page asked', () => around(a) >= 2 || newest());
      await newestShown(a, 260);
      await quiet();
      expect(holes, isEmpty);
      expect(
        await stored(a),
        greaterThanOrEqualTo(60),
        reason: 'nothing deleted',
      );
      a.chat.messagesAroundResult = null;
      await scrollToTheStart(a);
      expect(shownIds(a), ids(0, 260));
      expect(holes, isEmpty);
      expect(
        await storedIds(a),
        containsAll(ids(10, 260)),
        reason: 'the rows had before and every missed one are stored',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  // Test C
  test('the chat is switched during the paging: nothing of it lands in the other chat', () async {
    final a = await openWith(60);
    a.chat.history['g1'] = [
      Message(
        id: 'g0',
        conversationId: 'g1',
        senderId: 'u2',
        body: 'g',
        createdAt: DateTime.utc(2026),
      ),
    ];
    miss(a, 60, 130);
    final held = a.chat.holdAround();
    rejoin(a);
    await arrives('page asked', () => around(a) == 1);
    holes.clear();
    a.c.read(openConversationProvider.notifier).open('g1');
    await arrives(
      'g1 shown',
      () => a.shown().isNotEmpty && a.shown().first.id == 'g0',
    );
    held.complete();
    await quiet();
    await quiet();
    expect(shownIds(a), ['g0']);
    a.c.read(openConversationProvider.notifier).open('c1');
    await newestShown(a, 190);
    await quiet();
    await scrollToTheStart(a);
    expect(shownIds(a), ids(0, 190));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
