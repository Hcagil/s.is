// A page on top of the panels closes when the phone is not the owner's any more or the link is gone, as at sign-out; a chat page stays and a network fault closes nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_open_pages.dart';

void main() {
  // 1. Panels close on wipe
  for (final MapEntry<String, dynamic> entry in openPages.entries) {
    final String name = entry.key;
    final dynamic page = entry.value;
    for (final String how in wipes) {
      testWidgets('$name: "$how" closes it', (WidgetTester t) async {
        final h = pagesHost();
        await h.open(t);
        await page.show(t, h);
        expect(page.mark, findsWidgets, reason: 'setup: open');
        await happens(t, h, how);
        expect(h.unlocked, isFalse, reason: 'setup: wiped');
        expect(page.mark, findsNothing, reason: 'the page is closed');
        expect(
          find.text('Look here'),
          findsNothing,
          reason: 'typed text is gone',
        );
        expect(t.takeException(), isNull);
        await h.close(t);
      });
    }
  }

  // 2. Panels stay on fault
  for (final MapEntry<String, dynamic> entry in openPages.entries) {
    final String name = entry.key;
    final dynamic page = entry.value;
    for (final String how in faults) {
      testWidgets('$name: a $how closes nothing', (WidgetTester t) async {
        final h = pagesHost();
        await h.open(t);
        await page.show(t, h);
        expect(page.mark, findsWidgets, reason: 'setup: open');
        await happens(t, h, how);
        expect(h.unlocked, isTrue, reason: 'setup: not wiped');
        expect(page.mark, findsWidgets, reason: 'still open');
        expect(t.takeException(), isNull);
        await h.close(t);
      });
    }
  }

  // 3. Chat page below panels stays on wipe
  for (final String how in wipes) {
    testWidgets('a chat page below the panels stays: "$how"', (
      WidgetTester t,
    ) async {
      final h = pagesHost();
      await h.home(t);
      await pushChat(t, h);
      await h.tap(t, 'chat-open');
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup');
      await happens(t, h, how);
      expect(h.unlocked, isFalse, reason: 'setup: wiped');
      expect(chatPage, findsOneWidget, reason: 'the chat page is still there');
      await h.close(t);
    });
  }

  // 4. Chat page opened after panels stays on wipe
  for (final String how in wipes) {
    testWidgets('a chat page opened after the panels stays: "$how"', (
      WidgetTester t,
    ) async {
      final h = pagesHost();
      await h.open(t);
      // ensure we are on home
      for (
        var i = 0;
        i < 6 && find.byKey(const ValueKey('base-open')).evaluate().isEmpty;
        i++
      ) {
        await t.binding.handlePopRoute();
        await h.go(t);
      }
      expect(
        find.byKey(const ValueKey('base-open')),
        findsOneWidget,
        reason: 'setup: home',
      );
      await pushChat(t, h);
      expect(find.text('Chat with Maya'), findsOneWidget, reason: 'setup');
      await happens(t, h, how);
      expect(
        find.text('Chat with Maya'),
        findsOneWidget,
        reason: 'the open chat stays',
      );
      expect(t.takeException(), isNull);
      await h.close(t);
    });
  }

  // 5. Typed text disappears on wipe
  for (final String how in wipes) {
    testWidgets('typed text in the message box is gone: "$how"', (
      WidgetTester t,
    ) async {
      final h = pagesHost();
      await h.open(t);
      await h.type(t, 'Look here');
      await happens(t, h, how);
      expect(find.text('Look here'), findsNothing);
      await h.close(t);
    });
  }

  // 6. Typed text stays on fault
  for (final String how in faults) {
    testWidgets('typed text stays: a $how', (WidgetTester t) async {
      final h = pagesHost();
      await h.open(t);
      await h.type(t, 'Look here');
      await happens(t, h, how);
      expect(h.box(t), 'Look here');
      await h.close(t);
    });
  }
}
