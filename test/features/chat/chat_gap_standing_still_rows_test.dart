// test/features/chat/chat_gap_standing_still_rows_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'chat_gap_screen_rig.dart';

Future<int> readUpWithLive(WidgetTester t) async {
  await openChat(t);
  await scrollUp(t);
  final before = place(t);
  chat.deliver(row(120));
  await still(t);
  expect(shown().last, 119, reason: 'the list stands still');
  expectSamePlace(before, place(t));
  final seen = before.keys.toList()..sort();
  return seen[seen.length ~/ 2];
}

void main() {
  testWidgets(
    'a reaction on a shown row appears at once while the list stands still',
    (WidgetTester t) async {
      final i = await readUpWithLive(t);
      expect(find.byKey(ValueKey('reaction-chip-c1-$i-👍')), findsNothing);
      reactions.me = 'u2';
      reactions.serverSet('c1-$i', '👍');
      await still(t);
      expect(
        find.byKey(ValueKey('reaction-chip-c1-$i-👍')),
        findsOneWidget,
        reason: 'the reaction shows',
      );
      expect(shown().last, 119, reason: 'still standing');
    },
  );

  testWidgets(
    'a vanishing message leaves at once while the list stands still',
    (WidgetTester t) async {
      final i = await readUpWithLive(t);
      expect(find.text('hay $i', findRichText: true), findsOneWidget);
      chat.deliver(
        Message(
          id: 'c1-$i',
          conversationId: 'c1',
          senderId: 'u2',
          body: '',
          createdAt: row(i).createdAt,
          deletion: MessageDeletion.vanished,
          deletedBy: 'u2',
        ),
      );
      await still(t);
      final bubble = find.byKey(ValueKey('vanish-c1-$i'), skipOffstage: false);
      expect(bubble, findsOneWidget, reason: 'the message vanishes');
      expect(
        t.getSize(bubble).height,
        lessThan(1),
        reason: 'the vanished message takes no space',
      );
      expect(shown().last, 119, reason: 'still standing');
    },
  );

  testWidgets(
    'delete for me removes the row at once while the list stands still',
    (WidgetTester t) async {
      final i = await readUpWithLive(t);
      await messages().hideForMe(row(i));
      await still(t);
      expect(shown(), isNot(contains(i)), reason: 'deleted for me');
      expect(find.text('hay $i', findRichText: true), findsNothing);
      expect(shown().last, 119, reason: 'still standing');
    },
  );

  testWidgets(
    'an edit by the other member shows at once while the list stands still',
    (WidgetTester t) async {
      final i = await readUpWithLive(t);
      chat.serverEdit(row(i), 'changed text');
      await still(t);
      expect(
        find.text('changed text', findRichText: true),
        findsOneWidget,
        reason: 'the edit shows',
      );
      expect(
        find.text('hay $i', findRichText: true),
        findsNothing,
        reason: 'the old text is gone',
      );
      expect(shown().last, 119, reason: 'still standing');
    },
  );

  testWidgets(
    'a delete for everyone by the other member shows at once while the list stands still',
    (WidgetTester t) async {
      final i = await readUpWithLive(t);
      chat.deliver(
        Message(
          id: 'c1-$i',
          conversationId: 'c1',
          senderId: 'u2',
          body: '',
          createdAt: row(i).createdAt,
          deletion: MessageDeletion.placeholder,
          deletedBy: 'u2',
        ),
      );
      await still(t);
      expect(
        find.byKey(ValueKey('deleted-c1-$i')),
        findsOneWidget,
        reason: 'the delete shows',
      );
      expect(
        find.text('hay $i', findRichText: true),
        findsNothing,
        reason: 'the old text is gone',
      );
      expect(shown().last, 119, reason: 'still standing');
    },
  );

  testWidgets(
    '99 px above the newest: a new row appears and the page goes to it',
    (WidgetTester t) async {
      await openChat(t);
      position(t).jumpTo(99);
      await t.pump();
      chat.deliver(row(120));
      await still(t);
      expect(shown().last, 120, reason: 'a new row appears near the newest');
      expect(up(t), 0, reason: 'the page goes to it');
    },
  );

  testWidgets('101 px above the newest: a new row does not move the list', (
    WidgetTester t,
  ) async {
    await openChat(t);
    position(t).jumpTo(101);
    await t.pump();
    final before = place(t);
    chat.deliver(row(120));
    await still(t);
    expect(shown().last, 119, reason: 'the list stands still');
    expectSamePlace(before, place(t));
  });
}
