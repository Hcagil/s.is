import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. all answered: the last page shows the all-answered title
  rig.scene('all answered: the last page shows the all-answered title', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 3), rig.q('Q-2', at: 2), rig.q('Q-3', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await rig.openRow(tester, 'Q-1');

    // pick answer 'a' three times to advance through all questions
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
    );
    expect(find.text('All 3 questions answered'), findsOneWidget);
  });

  // 2. last page has no Send, empty position and the new line
  rig.scene('last page has no Send, empty position and the new line', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    // Verify no Send button
    expect(find.byKey(const ValueKey('admin-send')), findsNothing);
    expect(find.textContaining('Send'), findsNothing);

    // Verify empty position text
    final positionFinder = find.byKey(
      const ValueKey('admin-questions-position'),
    );
    final positionText = tester.widget<Text>(positionFinder);
    expect(positionText.data, '');

    // Verify the new line and hint
    expect(
      find.text('Go back to the list to send your answers.'),
      findsOneWidget,
    );
    expect(
      find.text('Swipe right to go back and change an answer.'),
      findsOneWidget,
    );

    // Back key exists
    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
  });

  // 3. some answered: the title shows the real count, not All
  rig.scene('some answered: the title shows the real count, not All', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 3), rig.q('Q-2', at: 2), rig.q('Q-3', at: 1)]);
    await rig.open(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a'); // go to Q-2

    // fling left twice to reach last page
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('1 of 3 questions answered'), findsOneWidget);
    expect(find.text('All 3 questions answered'), findsNothing);
    expect(find.byKey(const ValueKey('admin-send')), findsNothing);
  });

  // 4. none answered: the last page title says 0 of 2
  rig.scene('none answered: the last page title says 0 of 2', (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    await rig.openRow(tester, 'Q-1');

    // fling left twice to reach last page
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('0 of 2 questions answered'), findsOneWidget);
  });

  // 5. swiping right from the last page goes back to the last question
  rig.scene('swiping right from the last page goes back to the last question', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    // fling right from last page
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('2 of 2'), findsOneWidget);
  });

  // 6. back from the last page returns to the list
  rig.scene('back from the last page returns to the list', (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');

    await rig.tapBack(tester);

    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
  });
}
