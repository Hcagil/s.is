import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_leave_frames.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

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

void main() {
  testWidgets(
    'point 1: Approve closes the mock; the bar says Approved with Undo, in its own row',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await untilBar(t, h);
      expect(viewer, findsNothing);
      expect(undoBar, findsOneWidget);
      expect(barSays('Approved'), findsOneWidget);
      expect(
        find.descendant(of: undoBar, matching: find.text('Undo')),
        findsOneWidget,
      );
      final bar = t.getRect(undoBar);
      expect(
        t.getRect(k('admin-bottom-bar')).overlaps(bar.deflate(0.5)),
        isFalse,
      );
      // the page may run behind both bars; the undo bar itself can be tapped
      expect(undoButton.hitTestable(), findsOneWidget);
      await h.close(t);
    },
  );

  for (final (reader, seconds) in [(false, 6), (true, 30)]) {
    testWidgets(
      'point 1: the bar stays $seconds s${reader ? ' with a screen reader' : ''}',
      (t) async {
        if (reader) {
          t.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(accessibleNavigation: true);
          addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
        }
        final h = TakeBackHost();
        await h.start(t);
        await untilBar(t, h);
        await pass(t, seconds * 1000 - 500);
        expect(undoButton, findsOneWidget, reason: 'still there just before');
        await pass(t, 1500);
        expect(undoBar, findsNothing, reason: 'gone just after');
        expect(h.lines, ['Approved: Mock-M-00005 version 3']);
        await h.expectLists(t, open: ['f2'], approved: ['f1']);
        await h.close(t);
      },
    );
  }

  testWidgets('point 1: another tab ends the bar, the approval stays', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await untilBar(t, h);
    expect(undoBar, findsOneWidget);
    await h.openTab(t, 'Talk');
    expect(undoBar, findsNothing);
    await h.openTab(t, 'Mock');
    expect(undoBar, findsNothing);
    await h.expectLists(t, open: ['f2'], approved: ['f1']);
    await h.close(t);
  });

  testWidgets('point 1: leaving the panels ends the bar', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await untilBar(t, h);
    expect(undoBar, findsOneWidget);
    await t.binding.handlePopRoute();
    await h.go(t);
    expect(k('admin-panel-5'), findsNothing, reason: 'setup: left');
    expect(undoBar, findsNothing);
    await t.tap(k('base-open'));
    await h.go(t);
    expect(undoBar, findsNothing);
    await h.close(t);
  });

  testWidgets(
    'point 1: a new approval takes the bar: Undo is for the last one',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await untilBar(t, h);
      await h.approve(t, 'f2');
      expect(undoBar, findsOneWidget);
      await h.press(t, undoButton);
      expect(h.lines.last, 'Approval taken back: Mock-M-00007 version 1');
      await h.expectLists(t, open: ['f2'], approved: ['f1']);
      await h.close(t);
    },
  );

  testWidgets(
    'point 2: Undo: back under To check, the red number and the chat card follow, one line to its chat',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      expect(redNumber(2), findsOneWidget);
      await untilBar(t, h);
      expect(redNumber(1), findsOneWidget);
      await h.press(t, undoButton);
      expect(redNumber(1), findsOneWidget, reason: 'he has opened it already');
      expect(h.lines, [
        'Approved: Mock-M-00005 version 3',
        'Approval taken back: Mock-M-00005 version 3',
      ]);
      expect(
        h.repo.sent
            .where((m) => '${m['text']}'.startsWith('Approval'))
            .single['conv'],
        'c1',
      );
      await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      expect(k('admin-mock-row-f1'), findsOneWidget);
      expect(
        find.descendant(
          of: k('admin-mock-row-f1'),
          matching: find.text('Approved'),
        ),
        findsNothing,
      );
      await h.close(t);
    },
  );

  testWidgets('point 9: a double tap on Undo sends once', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await untilBar(t, h);
    final spot = t.getCenter(undoButton);
    await t.tapAt(spot);
    await t.tapAt(spot);
    await h.go(t);
    expect(h.lines.length, 2);
    await h.expectLists(t, open: ['f1', 'f2'], approved: []);
    await h.close(t);
  });

  testWidgets(
    'point 2: the row moves back in, the rows below make room step by step',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await untilBar(t, h);
      await h.go(t);
      expect(mockRow('f1'), findsNothing);
      await t.tap(undoButton);
      final fs = await frames(t, 'f1', 'f2');
      expect(fs.map((f) => f.below!.round()).toSet().length, greaterThan(4));
      expect(fs.last.y, lessThan(fs.last.below!));
      expect(fs.last.light, 1);
      expect(fs.last.count, 2);
      await h.close(t);
    },
  );

  testWidgets('point 2: with "remove animations" the row is back at once', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    noAnimations(t);
    await h.start(t);
    await untilBar(t, h);
    await h.go(t);
    expect(mockRow('f1'), findsNothing);
    await t.tap(undoButton);
    final fs = await frames(t, 'f1', 'f2');
    expect(
      fs.map((f) => f.below!.round()).toSet().length,
      lessThanOrEqualTo(2),
    );
    for (final f in fs.where((f) => f.y != null)) {
      expect(f.light, 1);
    }
    expect(fs.last.y, isNotNull);
    await h.close(t);
  });
}
