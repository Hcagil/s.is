import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('rec 1 tags the first answer', (tester) async {
    rig.load([
      rig.q('Q-1', at: 1, answers: ['a', 'b', 'c'], rec: 1),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    final recFinder = find.text('Recommended');
    expect(recFinder, findsOneWidget);

    final aFinder = find.text('a');
    final bFinder = find.text('b');
    final recTop = tester.getTopLeft(recFinder).dy;
    final aTop = tester.getTopLeft(aFinder).dy;
    final bTop = tester.getTopLeft(bFinder).dy;

    expect(recTop, greaterThan(aTop));
    expect(recTop, lessThan(bTop));
  });

  rig.scene('rec 2 tags the second answer', (tester) async {
    rig.load([
      rig.q('Q-1', at: 1, answers: ['a', 'b', 'c'], rec: 2),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    final recFinder = find.text('Recommended');
    expect(recFinder, findsOneWidget);

    final bFinder = find.text('b');
    final cFinder = find.text('c');
    final recTop = tester.getTopLeft(recFinder).dy;
    final bTop = tester.getTopLeft(bFinder).dy;
    final cTop = tester.getTopLeft(cFinder).dy;

    expect(recTop, greaterThan(bTop));
    expect(recTop, lessThan(cTop));
  });

  rig.scene('rec 3 tags the third answer', (tester) async {
    rig.load([
      rig.q('Q-1', at: 1, answers: ['a', 'b', 'c'], rec: 3),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    final recFinder = find.text('Recommended');
    expect(recFinder, findsOneWidget);

    final cFinder = find.text('c');
    final otherFinder = find.textContaining('Other');
    final recTop = tester.getTopLeft(recFinder).dy;
    final cTop = tester.getTopLeft(cFinder).dy;
    final otherTop = tester.getTopLeft(otherFinder).dy;

    expect(recTop, greaterThan(cTop));
    expect(recTop, lessThan(otherTop));
  });

  rig.scene('rec 0 shows no tag', (tester) async {
    rig.load([
      rig.q('Q-1', at: 1, answers: ['a', 'b', 'c'], rec: 0),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    expect(find.text('Recommended'), findsNothing);
  });

  rig.scene('no rec shows no tag', (tester) async {
    rig.load([
      rig.q('Q-1', at: 1, answers: ['a', 'b', 'c']),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    expect(find.text('Recommended'), findsNothing);
  });

  rig.scene('the tag is only on the page of its question', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2, answers: ['a', 'b', 'c'], rec: 1),
      rig.q('Q-2', at: 1, answers: ['x', 'y']),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');

    expect(find.text('Recommended'), findsOneWidget);

    // swipe to next page
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('Recommended'), findsNothing);
  });
}
