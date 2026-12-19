import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('newest first', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 100),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 300),
      rig.q('Q-3', topic: 'chat', sub: 's1', at: 200),
    ]);
    await rig.open(tester);

    final q2 = find.text('text Q-2');
    final q3 = find.text('text Q-3');
    final q1 = find.text('text Q-1');

    expect(q2, findsOneWidget);
    expect(q3, findsOneWidget);
    expect(q1, findsOneWidget);

    final dy2 = tester.getTopLeft(q2).dy;
    final dy3 = tester.getTopLeft(q3).dy;
    final dy1 = tester.getTopLeft(q1).dy;

    expect(dy2 < dy3, isTrue);
    expect(dy3 < dy1, isTrue);
  });

  rig.scene('three levels', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1'),
      rig.q('Q-2', topic: 'tools', sub: 's2'),
    ]);
    await rig.open(tester);

    expect(
      find.textContaining('chat', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.textContaining('s1', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.textContaining('tools', skipOffstage: false),
      findsWidgets,
    );
    expect(
      find.textContaining('s2', skipOffstage: false),
      findsWidgets,
    );
    expect(find.text('text Q-1'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
  });

  rig.scene('no saved mark before answering', (tester) async {
    rig.load([rig.q('Q-1')]);
    await rig.open(tester);

    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-1')),
      findsNothing,
    );
  });

  rig.scene('saved mark after answering', (tester) async {
    rig.load([
      rig.q('Q-1', at: 200),
      rig.q('Q-2', at: 100),
    ]);
    await rig.open(tester);

    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('admin-questions-back')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-1')),
      findsOneWidget,
    );
    expect(find.text('a'), findsWidgets);
  });
}
