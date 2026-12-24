import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import 'admin_mock_approve_lock_test.dart' show lock, newLink, wipe;

/// Away for 3 minutes and back: locked, then unlocked again.
Future<void> lockAndUnlock(WidgetTester t, TakeBackHost h) async {
  final asked = h.unlock.calls;
  await h.away(t, const Duration(minutes: 3), asleep: true);
  await h.back(t);
  await h.go(t, 40);
  expect(h.unlock.calls, greaterThan(asked), reason: 'setup: it was locked');
  expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
}

void main() {
  for (final (name, event) in [
    ('a lock', lock),
    ('a wipe', wipe),
    ('a new link', newLink),
  ]) {
    testWidgets('point 9: $name ends the bar', (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      expect(undoBar, findsOneWidget);
      await event(t, h);
      expect(undoBar, findsNothing, reason: 'point 9: $name ends the bar');
      expect(t.takeException(), isNull);
      await h.close(t);
    });
  }

  testWidgets(
    'point 9: after a lock and an unlock the bar is not back, the approval stays',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      await lockAndUnlock(t, h);
      expect(undoBar, findsNothing);
      await h.openTab(t, 'Mock');
      await h.expectLists(
        t,
        open: ['f2'],
        approved: ['f1'],
        reason: 'approval stays',
      );
      await h.close(t);
    },
  );

  testWidgets('point 9: a lock keeps the take-back', (WidgetTester t) async {
    final h = TakeBackHost();
    await h.start(t);
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.takeBack(t, 'f1');
    await lockAndUnlock(t, h);
    expect(undoBar, findsNothing);
    await h.openTab(t, 'Mock');
    await h.expectLists(
      t,
      open: ['f1', 'f2'],
      approved: [],
      reason: 'take-back kept',
    );
    await h.close(t);
  });

  testWidgets(
    'point 9: locked while the take-back is being sent: it is recorded, sent once',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.dashboard(t, approved: listed([(5, 3)]));
      final hold = Completer<void>();
      h.repo.sendHold = hold;
      await h.takeBack(t, 'f1');
      expect(h.lines, hasLength(1), reason: 'setup: on its way');
      await h.away(t, const Duration(minutes: 3), asleep: true);
      hold.complete();
      h.repo.sendHold = null;
      await h.go(t);
      await h.back(t);
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup');
      await h.openTab(t, 'Mock');
      expect(h.lines, ['Approval taken back: Mock-M-00005 version 3']);
      await h.expectLists(
        t,
        open: ['f1', 'f2'],
        approved: [],
        reason: 'take-back sent once',
      );
      await h.close(t);
    },
  );

  testWidgets('point 9: a new link: the entries go', (WidgetTester t) async {
    final h = TakeBackHost();
    await h.start(t);
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.takeBack(t, 'f1');
    await newLink(t, h);
    expect(h.entries, isEmpty, reason: 'the entries are gone');
    await h.close(t);
  });

  testWidgets(
    'point 9: a double tap on Undo while the first is being sent sends once',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      final hold = Completer<void>();
      h.repo.sendHold = hold;
      final spot = t.getCenter(undoButton);
      await t.tapAt(spot);
      await h.go(t, 4);
      if (undoButton.evaluate().isNotEmpty) {
        await t.tap(undoButton, warnIfMissed: false);
      }
      await h.go(t, 4);
      hold.complete();
      await h.go(t);
      expect(h.lines, hasLength(2));
      await h.expectLists(
        t,
        open: ['f1', 'f2'],
        approved: [],
        reason: 'double tap sends once',
      );
      await h.close(t);
    },
  );
}
