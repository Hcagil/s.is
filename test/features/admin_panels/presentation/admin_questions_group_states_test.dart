import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // Helper to find widgets inside a group
  Finder inGroup(String g, Finder m) => find.descendant(
    of: find.byKey(ValueKey('admin-question-group-$g')),
    matching: m,
  );

  rig.scene('the line counts only unanswered open questions', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 5),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 4),
      rig.q('Q-3', topic: 'chat', sub: 's1', at: 3, waiting: true),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    expect(inGroup('chat|s1', find.text('1 to answer')), findsOneWidget);
    expect(inGroup('chat|s1', find.text('2 to answer')), findsNothing);
  });

  rig.scene('all answered and not sent: Ready to send', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 5),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 4),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    expect(inGroup('chat|s1', find.text('Ready to send')), findsOneWidget);
    expect(inGroup('chat|s1', find.textContaining('to answer')), findsNothing);
    expect(inGroup('chat|s2', find.text('1 to answer')), findsOneWidget);
    expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('green'));
  });

  rig.scene(
    'a fully sent group says Sent, has no Send and sits at the bottom',
    (tester) async {
      double dy(String g) =>
          tester.getTopLeft(find.byKey(ValueKey('admin-question-group-$g'))).dy;
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's0', at: 9, waiting: true),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 8),
        rig.q('Q-3', topic: 'chat', sub: 's2', at: 7),
        rig.q('Q-4', topic: 'chat', sub: 's2', at: 6),
      ]);
      await rig.open(tester, size: const Size(412, 2000));

      await rig.openRow(tester, 'Q-2');
      await rig.pick(tester, 'a');
      await rig.tapBack(tester);

      expect(inGroup('chat|s0', find.text('Sent')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('admin-send-sub-chat|s0')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('admin-send-sub-chat|s1')),
        findsOneWidget,
      );
      expect(inGroup('chat|s1', find.text('Ready to send')), findsOneWidget);
      expect(inGroup('chat|s2', find.text('2 to answer')), findsOneWidget);
      expect(dy('chat|s0') > dy('chat|s1'), isTrue);
      expect(dy('chat|s0') > dy('chat|s2'), isTrue);
    },
  );

  rig.scene('a group sent from the list says Sent and moves to the bottom', (
    tester,
  ) async {
    double dy(String g) =>
        tester.getTopLeft(find.byKey(ValueKey('admin-question-group-$g'))).dy;
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(inGroup('chat|s1', find.text('Sent')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-send-sub-chat|s1')), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-send-sub-chat|s2')),
      findsOneWidget,
    );
    expect(dy('chat|s1') > dy('chat|s2'), isTrue);
  });
}
