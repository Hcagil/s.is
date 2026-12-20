import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('end page lists unsent groups with their own Send', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
      rig.q('Q-3', topic: 'chat', sub: 's3', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 1600));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    await rig.pick(tester, 'b');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    // Q-3 remains unanswered
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-end-not-sent')), findsOneWidget);
    expect(find.text('Not sent yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-send')), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-end-send-chat|s1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-end-send-chat|s2')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('admin-end-send-chat|s3')), findsNothing);
    expect(find.byKey(const ValueKey('admin-end-all-sent')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('admin-questions-position')))
          .data,
      '',
    );
  });

  rig.scene(
    'sending one group keeps the end page and removes it; none left: all sent',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
        rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
        rig.q('Q-3', topic: 'chat', sub: 's3', at: 1),
      ]);
      await rig.open(tester, size: const Size(412, 1600));

      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'a');
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();

      await rig.pick(tester, 'b');
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();

      // Send first group
      await tester.tap(find.byKey(const ValueKey('admin-end-send-chat|s1')));
      await tester.pumpAndSettle();

      expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
      expect(rig.repo.sent.single['answer'], equals('a'));
      expect(find.byKey(const ValueKey('admin-end-not-sent')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
      expect(
        find.byKey(const ValueKey('admin-end-send-chat|s1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('admin-end-send-chat|s2')),
        findsOneWidget,
      );

      // Send second group
      await tester.tap(find.byKey(const ValueKey('admin-end-send-chat|s2')));
      await tester.pumpAndSettle();

      expect(
        rig.repo.sent.map((m) => m['id']).toList(),
        equals(['Q-1', 'Q-2']),
      );
      expect(rig.repo.sent.last['answer'], equals('b'));
      expect(find.byKey(const ValueKey('admin-end-all-sent')), findsOneWidget);
      expect(find.text('All answers sent'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-end-not-sent')), findsNothing);
      expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
    },
  );

  rig.scene('end page keeps back, the swipe hint and no top Send', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 1600));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a'); // moves to Q-2
    await rig.pick(tester, 'a'); // completes s1, stays

    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-send')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('admin-questions-position')))
          .data,
      '',
    );
    expect(
      find.text('Swipe right to go back and change an answer.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-end-send-chat|s1')),
      findsOneWidget,
    );
  });
}
