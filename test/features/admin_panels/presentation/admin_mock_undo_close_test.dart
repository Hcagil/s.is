import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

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
    testWidgets('A: $bar bar shows close button and behaves correctly', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await show(t, h, bar);
      expect(
        find.descendant(of: undoBar, matching: closeButton),
        findsOneWidget,
      );
      if (bar != 'taken back') {
        expect(
          t.getRect(closeButton).left,
          greaterThanOrEqualTo(
            t.getRect(bar == 'approved' ? undoButton : retryButton).right,
          ),
        );
      }
      final before = List<String>.from(h.lines);
      await h.press(t, closeButton);
      expect(undoBar, findsNothing);
      await pass(t, 7000);
      expect(undoBar, findsNothing);
      expect(h.lines, before);
      if (bar == 'taken back') {
        await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      } else {
        await h.expectLists(t, open: ['f2'], approved: ['f1']);
      }
      await h.close(t);
    });
  }

  // Test B
  for (final bar in ['taken back', 'not sent']) {
    testWidgets('B: $bar bar ends after 6s without tap', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await show(t, h, bar);
      await pass(t, 4500);
      expect(undoBar, findsOneWidget);
      await pass(t, 2000);
      expect(undoBar, findsNothing);
      await h.close(t);
    });
  }

  // Test C
  testWidgets('C: next approval gets its own bar for full time', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await untilBar(t, h);
    await pass(t, 3000);
    await h.press(t, closeButton);
    await h.approve(t, 'f2');
    expect(undoBar, findsOneWidget);
    await pass(t, 4000);
    expect(undoButton, findsOneWidget);
    await pass(t, 3000);
    expect(undoBar, findsNothing);
    await h.close(t);
  });

  // Test D
  testWidgets('D: failed approve shows no bar and can be retried', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await h.start(t);
    // Point 25 of the approved list (Mock-M-00015): the mock closes, he
    // opens it again to try once more; before: it stayed open.
    await h.approve(t, 'f1');
    await h.go(t, 40);
    expect(undoBar, findsNothing);
    expect(k('admin-preview-approve'), findsNothing);
    h.repo.sendResult = null;
    await h.approve(t, 'f1');
    await h.go(t, 40);
    expect(undoBar, findsOneWidget);
    await h.close(t);
  });
}
