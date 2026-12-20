import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('a row opens its own page and hides the bars', (tester) async {
    rig.load([
      rig.q('Q-1', at: 300),
      rig.q('Q-2', at: 200),
      rig.q('Q-3', at: 100),
    ]);
    await rig.open(tester);

    // before tap
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);

    // tap Q-2
    await tester.tap(find.text('text Q-2'));
    await tester.pumpAndSettle();

    // after tap
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.text('text Q-1'), findsNothing);
    expect(find.text('text Q-3'), findsNothing);
    expect(find.text('a'), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
  });

  rig.scene('swipe moves between pages', (tester) async {
    rig.load([
      rig.q('Q-1', at: 300),
      rig.q('Q-2', at: 200),
      rig.q('Q-3', at: 100),
    ]);
    await rig.open(tester);

    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);

    // swipe left to Q-2
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);

    // swipe left to Q-3
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);
    expect(find.text('text Q-3'), findsOneWidget);

    // swipe right back to Q-2
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
  });

  rig.scene('long question text and answer buttons scroll as one', (
    tester,
  ) async {
    final longText = List.filled(400, 'word').join(' ');
    rig.load([rig.q('Q-1', question: longText)]);
    await rig.open(tester, size: const Size(400, 700));

    // tap the row to open the page
    await tester.tap(find.textContaining('word word'));
    await tester.pumpAndSettle();

    final aButton = find.text('a');
    final beforeA = tester.getTopLeft(aButton).dy;
    final questionText = find.textContaining('word word').first;
    final beforeQuestion = tester.getTopLeft(questionText).dy;

    // drag the question text up
    await tester.dragFrom(const Offset(200, 300), const Offset(0, -300));
    await tester.pumpAndSettle();

    final afterA = tester.getTopLeft(aButton).dy;
    final afterQuestion = tester.getTopLeft(questionText).dy;

    expect(afterA, lessThan(beforeA));
    expect(afterQuestion, lessThan(beforeQuestion));
    expect(beforeA - afterA, closeTo(beforeQuestion - afterQuestion, 1.0));
  });
}
