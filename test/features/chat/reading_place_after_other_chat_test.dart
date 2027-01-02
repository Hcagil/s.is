// Tests that reading older messages in a chat keeps them unread until the bottom,
// even after detours to other chats or leaving the chat.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import 'chat_gap_screen_rig.dart'
    show expectSamePlace, list, place, scrollUp, up;
import 'profile_pages_test.dart'
    show World, back, m, openChat, openId, openTitle, pumpApp, settle, tapKey;

int told(World w) => w.chat.markedRead.where((id) => id == 'g1').length;
int unread(World w) => (w.chat.conversationsResult as Ok<List<Conversation>>)
    .value
    .singleWhere((c) => c.id == 'g1')
    .unread;

Future<(World, Map<int, double>)> readingUp(
  WidgetTester t, {
  required bool detour,
}) async {
  final w = World(self: 'u1');
  final t0 = DateTime.now().toUtc().subtract(const Duration(hours: 5));
  w.chat.history['g1'] = [
    for (var i = 0; i < 120; i++)
      m('g1-$i', 'g1', 'u3', t0.add(Duration(minutes: i)), body: 'hay $i'),
  ];
  await pumpApp(t, w);
  await openChat(t, 'g1');
  await settle(t);
  await scrollUp(t);
  final before = place(t);
  if (detour) {
    await openTitle(t);
    await tapKey(t, 'group-member-ub');
    await tapKey(t, 'person-message');
    expect(openId(t), 'c1', reason: 'fixture: the other chat is open');
    await back(t);
    await back(t);
    await back(t);
  }
  await settle(t);
  expect(openId(t), 'g1', reason: 'fixture: back in the first chat');
  expectSamePlace(before, place(t));
  expect(unread(w), 0, reason: 'fixture: all read');
  return (w, before);
}

Future<void> arrives(WidgetTester t, World w) async {
  w.chat.deliver(
    m('g1-new', 'g1', 'u3', DateTime.now().toUtc(), body: 'fresh one'),
  );
  await settle(t);
  await settle(t);
}

void main() {
  for (final detour in [false, true]) {
    final way = detour
        ? 'after another chat from a person page'
        : 'without leaving';
    testWidgets('$way: a new message moves nothing and stays unread', (
      WidgetTester t,
    ) async {
      final (w, before) = await readingUp(t, detour: detour);
      final n = told(w);
      await arrives(t, w);
      expectSamePlace(before, place(t));
      expect(up(t), greaterThan(1000), reason: 'still reading further up');
      expect(told(w), n, reason: 'no "read" went out');
      expect(unread(w), 1, reason: 'still unread');
    });

    testWidgets('$way: leaving does not mark it read', (WidgetTester t) async {
      final (w, _) = await readingUp(t, detour: detour);
      final n = told(w);
      await arrives(t, w);
      await back(t);
      await settle(t);
      expect(openId(t), isNull, reason: 'fixture: left');
      expect(told(w), n, reason: 'leaving told the server "read"');
      expect(unread(w), 1);
    });

    testWidgets('$way: at the bottom it is read', (WidgetTester t) async {
      final (w, _) = await readingUp(t, detour: detour);
      await arrives(t, w);
      for (var i = 0; i < 100 && up(t) > 0; i++) {
        await t.drag(list(), const Offset(0, -600));
        await t.pump(const Duration(milliseconds: 100));
      }
      await settle(t);
      // second pass to ensure all messages are loaded
      for (var i = 0; i < 100 && up(t) > 0; i++) {
        await t.drag(list(), const Offset(0, -600));
        await t.pump(const Duration(milliseconds: 100));
      }
      await settle(t);
      expect(find.text('fresh one', findRichText: true), findsOneWidget);
      expect(unread(w), 0, reason: 'read at the bottom');
    });
  }
}
