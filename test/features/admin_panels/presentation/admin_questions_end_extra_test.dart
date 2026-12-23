import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  Future<void> swipeLeft(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
  }

  rig.scene('a group without sub has its own end Send', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'tools', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 1600));
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await swipeLeft(tester);
    await swipeLeft(tester);
    expect(find.byKey(const ValueKey('admin-end-send-tools|')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-end-send-chat|s1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('admin-end-send-tools|')));
    await tester.pumpAndSettle();
    expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
    // Q-2 is still open and the computer has not confirmed anything yet.
    expect(find.text('All answers sent'), findsNothing);
    expect(find.byKey(const ValueKey('admin-end-send-tools|')), findsNothing);
  });

  rig.scene('the end page no longer says go back to the list to send', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 1600));
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await swipeLeft(tester);
    expect(find.byKey(const ValueKey('admin-end-not-sent')), findsOneWidget);
    expect(
      find.text('Go back to the list to send your answers.'),
      findsNothing,
    );
  });

  rig.scene('a Ready to send header with Send (2) fits a 360 wide phone', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(360, 800));
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);
    final header = find.byKey(const ValueKey('admin-question-group-chat|s1'));
    expect(
      find.descendant(of: header, matching: find.text('Ready to send')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('Send (2)')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  rig.scene('the saved Other text sits inside the Other card', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');
    await tester.tap(find.textContaining('Other'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await rig.writeAndSave(tester, 'Q-1', 'blue');
    final card = find.byKey(const ValueKey('admin-question-choice-Q-1-other'));
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('admin-question-other-saved-Q-1')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('blue')),
      findsOneWidget,
    );
  });
}
