// Tests that an own message waited in an open chat with no connection,
// more than 50 messages were missed; back online the waiting message is sent
// BEFORE the newest page is answered. Afterwards the chat must show every
// message with no hole.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'chat_gap_resume_test.dart' show arrives;
import 'stale_page_controller_test.dart' show App, start, quiet, offline;

// Helpers
Message gmsg(int i) => Message(
  id: 'n$i',
  conversationId: 'g1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

List<String> shownIds(App a) => [for (final m in a.shown()) m.id];

int asked(App a) => a.chat.calls.where((x) => x == 'messages:g1').length;

void noHole(App a, String own, String when) {
  final all = [for (var i = 0; i < 130; i++) 'n$i', own];
  final s = shownIds(a);
  expect(s, isNotEmpty);
  expect(s.last, own, reason: '$when: own message is the newest');
  for (var k = 1; k < s.length; k++) {
    final expected = all[all.indexOf(s[k - 1]) + 1];
    expect(s[k], expected, reason: '$when: a hole after ${s[k - 1]}');
  }
}

Future<(App, String)> waiting() async {
  final a = await start();
  a.chat.history['g1'] = [for (var i = 0; i < 60; i++) gmsg(i)];
  a.c.read(openConversationProvider.notifier).open('g1');
  a.c.listen(messagesProvider, (_, _) {});
  await arrives(
    'open',
    () => a.shown().isNotEmpty && a.shown().last.id == 'n59',
  );
  await quiet();
  a.chat.sendResult = const Err(offline);
  final own = a.q.enqueue('g1', body: 'mine').id;
  await arrives('first try', () => a.chat.sent.isNotEmpty);
  await arrives('own row waits in the chat', () => shownIds(a).contains(own));
  a.chat.history['g1'] = [for (var i = 0; i < 130; i++) gmsg(i)]; // 70 missed
  return (a, own);
}

Future<void> sentFirst(App a, String own) async {
  a.chat.sendResult = null;
  await arrives(
    'the waiting message is on the server',
    () => a.chat.history['g1']!.any((m) => m.id == own),
  );
  await Future<void>.delayed(const Duration(milliseconds: 500));
  expect(
    shownIds(a),
    isNot(contains('n129')),
    reason: 'fixture: the newest page is not answered yet',
  );
}

Future<void> settled(App a, String own) async {
  await arrives('newest page', () => shownIds(a).contains('n129'));
  await quiet();
  noHole(a, own, 'after the answer');
  await Future<void>.delayed(const Duration(seconds: 7));
  noHole(a, own, 'after the retry time');
}

void main() {
  test('the page was read before the waiting message was sent', () async {
    final (a, own) = await waiting();
    final gate = a.chat.gate = Completer<void>();
    final n = asked(a);
    a.c.read(messagesProvider.notifier).catchUp();
    await arrives('page asked', () => asked(a) > n);
    await sentFirst(a, own);
    a.chat.gate = null;
    gate.complete();
    await settled(a, own);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the page holds the message that was sent meanwhile', () async {
    final (a, own) = await waiting();
    a.chat.holdMessages();
    final n = asked(a);
    a.c.read(messagesProvider.notifier).catchUp();
    await arrives('page asked', () => asked(a) > n);
    await sentFirst(a, own);
    a.chat.releaseMessages();
    await settled(a, own);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'the first read fails, the message is sent during the 5 s retry',
    () async {
      final (a, own) = await waiting();
      final rows = a.chat.history.remove('g1')!;
      a.chat.messagesResult = const Err(offline);
      final n = asked(a);
      a.c.read(messagesProvider.notifier).catchUp();
      await arrives('read failed', () => asked(a) > n);
      a.chat.history['g1'] = rows;
      final gate = a.chat.gate = Completer<void>();
      final k = asked(a);
      await arrives('retry asked', () => asked(a) > k);
      await sentFirst(a, own);
      a.chat.gate = null;
      gate.complete();
      await settled(a, own);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('the waiting message is sent after the page: no hole', () async {
    final (a, own) = await waiting();
    a.c.read(messagesProvider.notifier).catchUp();
    await arrives('newest page', () => shownIds(a).contains('n129'));
    expect(
      a.chat.history['g1']!.any((m) => m.id == own),
      isFalse,
      reason: 'fixture: not sent yet',
    );
    a.chat.sendResult = null;
    await arrives('sent', () => a.chat.history['g1']!.any((m) => m.id == own));
    await settled(a, own);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
