// test/features/chat/chat_gap_standing_still_rebuild_test.dart
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import 'chat_gap_screen_rig.dart';

int asked() => chat.calls.where((x) => x == 'messages:c1').length;

void main() {
  testWidgets(
    'scrolling up while the list loads again, 1 missed: it stands still',
    (WidgetTester t) async {
      await openChat(t);
      chat.history['c1'] = rows(120 + 1);
      chat.holdMessages();
      final n = asked();
      messages().catchUp();
      await pumpUntil(t, 'asked again', () => asked() > n);
      await scrollUp(t);
      final before = place(t);
      chat.releaseMessages();
      await pumpUntil(
        t,
        'answer handled',
        () => !c.read(messagesProvider).isLoading,
      );
      await still(t);
      expect(shown().last, 119, reason: 'the list stands still');
      expectSamePlace(before, place(t));
      await scrollDownToEnd(t);
      expectNoGap(119 + 1);
    },
  );

  testWidgets(
    'scrolling up while the list loads again, 60 missed: it stands still',
    (WidgetTester t) async {
      await openChat(t);
      chat.history['c1'] = rows(120 + 60);
      chat.holdMessages();
      final n = asked();
      messages().catchUp();
      await pumpUntil(t, 'asked again', () => asked() > n);
      await scrollUp(t);
      final before = place(t);
      chat.releaseMessages();
      await pumpUntil(
        t,
        'answer handled',
        () => !c.read(messagesProvider).isLoading,
      );
      await still(t);
      expect(shown().last, 119, reason: 'the list stands still');
      expectSamePlace(before, place(t));
      await scrollDownToEnd(t);
      expectNoGap(119 + 60);
    },
  );

  testWidgets(
    'scrolling up while the list loads again, 130 missed: it stands still',
    (WidgetTester t) async {
      await openChat(t);
      chat.history['c1'] = rows(120 + 130);
      chat.holdMessages();
      final n = asked();
      messages().catchUp();
      await pumpUntil(t, 'asked again', () => asked() > n);
      await scrollUp(t);
      final before = place(t);
      chat.releaseMessages();
      await pumpUntil(
        t,
        'answer handled',
        () => !c.read(messagesProvider).isLoading,
      );
      await still(t);
      expect(shown().last, 119, reason: 'the list stands still');
      expectSamePlace(before, place(t));
      await scrollDownToEnd(t);
      expectNoGap(119 + 130);
    },
  );

  testWidgets(
    'a live message met while reading up is marked read at the bottom, not before, also after the list loaded again',
    (WidgetTester t) async {
      await openChat(t);
      await scrollUp(t);
      chat.markedRead.clear();
      chat.deliver(row(120));
      await still(t);
      expect(chat.markedRead, isEmpty, reason: 'not seen yet');
      c.invalidate(messagesProvider);
      await pumpUntil(
        t,
        'loaded again',
        () => !c.read(messagesProvider).isLoading,
      );
      await still(t);
      expect(chat.markedRead, isEmpty, reason: 'not seen after loading again');
      await scrollDownToEnd(t);
      expect(shown().last, 120, reason: 'the new one is on screen');
      expect(chat.markedRead, contains('c1'), reason: 'read at the bottom');
    },
  );

  testWidgets('opened at the unread line the list stands still', (
    WidgetTester t,
  ) async {
    await openChat(t, n: 200, unread: Future.value(40));
    expect(
      find.byKey(const ValueKey('unread-divider')),
      findsOneWidget,
      reason: 'fixture: the unread line shows',
    );
    expect(up(t), greaterThan(100), reason: 'fixture: opened above the newest');
    final before = place(t);
    chat.deliver(row(200));
    await still(t);
    expect(shown().last, 199, reason: 'a live one waits');
    expectSamePlace(before, place(t));
    chat.history['c1'] = rows(261);
    messages().verifyNewest(force: true);
    await still(t);
    await still(t);
    expect(shown().last, 199, reason: 'the missed ones wait');
    expectSamePlace(before, place(t));
    await scrollDownToEnd(t);
    expectNoGap(260);
  });
}
