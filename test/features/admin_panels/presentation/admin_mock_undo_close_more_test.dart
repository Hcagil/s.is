import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/semantics.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import '../../../support/l10n.dart';

/// Taps Approve in the opened mock and stops at the first frame with the bar.
Future<void> untilBar(WidgetTester t, TakeBackHost h) async {
  await h.openMock(t, 'f1');
  await t.tap(k('admin-preview-approve'));
  for (var i = 0; i < 100 && undoBar.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(undoBar, findsOneWidget, reason: 'the bar comes');
}

/// Lets [ms] pass in steps of 50.
Future<void> pass(WidgetTester t, int ms) async {
  for (var i = 0; i < ms; i += 50) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

final closeButton = k('admin-mock-undo-close');

Future<void> show(WidgetTester t, TakeBackHost h, String bar) async {
  await untilBar(t, h);
  if (bar == 'taken back') {
    await h.press(t, undoButton);
  } else if (bar == 'not sent') {
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await h.press(t, undoButton);
    h.repo.sendResult = null;
  }
}

void main() {
  // Test A
  for (final bar in ['approved', 'taken back', 'not sent']) {
    testWidgets(
      'A: a swipe does not remove the $bar bar and there is no dismiss action',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        await show(t, h, bar);
        for (final o in const [
          Offset(0, 300),
          Offset(0, -300),
          Offset(300, 0),
          Offset(-300, 0),
        ]) {
          await t.dragFrom(t.getTopLeft(undoBar) + const Offset(24, 12), o);
          await t.pump(const Duration(milliseconds: 300));
          expect(
            k('admin-panel-5'),
            findsOneWidget,
            reason: 'still on the Mock tab after swipe $o',
          );
          expect(undoBar, findsOneWidget, reason: 'after swipe $o');
        }
        final handle = t.ensureSemantics();
        await t.pump();
        void walk(SemanticsNode n) {
          expect(
            n.getSemanticsData().hasAction(SemanticsAction.dismiss),
            isFalse,
          );
          n.visitChildren((c) {
            walk(c);
            return true;
          });
        }

        walk(t.getSemantics(undoBar));
        handle.dispose();
        if (bar == 'approved') {
          await h.press(t, undoButton);
          expect(h.lines.last, 'Approval taken back: Mock-M-00005 version 3');
        }
        await h.close(t);
      },
    );
  }

  // Test B
  for (final bar in ['approved', 'taken back', 'not sent']) {
    testWidgets(
      'B: the $bar bar has a button called Close whose tap action closes it',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        await show(t, h, bar);
        final handle = t.ensureSemantics();
        await t.pump();
        final node = t.getSemantics(closeButton);
        final data = node.getSemanticsData();
        expect(data.tooltip, 'Close');
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        final before = [...h.lines];
        t.binding.performSemanticsAction(
          SemanticsActionEvent(
            type: SemanticsAction.tap,
            viewId: t.view.viewId,
            nodeId: node.id,
          ),
        );
        await h.go(t);
        expect(undoBar, findsNothing);
        expect(h.lines, before);
        handle.dispose();
        await h.close(t);
      },
    );
  }

  // Test C
  testWidgets(
    'C: after closing Not sent the opened mock and the chat card say Approved',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await show(t, h, 'not sent');
      await h.press(t, closeButton);
      await h.press(t, approvedChip);
      await h.openMock(t, 'f1');
      expect(k('admin-preview-approved'), findsOneWidget);
      await t.binding.handlePopRoute();
      await h.go(t);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      expect(
        find.descendant(
          of: k('admin-mock-row-f1'),
          matching: find.text(l10nEn.adminMockApproved),
        ),
        findsOneWidget,
      );
      await h.close(t);
    },
  );

  // Test D
  testWidgets(
    'D: after closing Not sent the approval can be taken back from the three dots',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await show(t, h, 'not sent');
      await h.press(t, closeButton);
      await h.takeBack(t, 'f1');
      expect(h.lines.last, 'Approval taken back: Mock-M-00005 version 3');
      await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      await h.close(t);
    },
  );
}
