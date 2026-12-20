import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // Helper to send the current page
  Future<void> pageSend(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();
  }

  rig.scene('page Send with another group ready goes back to the list', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);

    expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
    expect(rig.sendLook(tester, 'admin-send-sub-chat|s2'), equals('green'));
  });

  rig.scene('a ready group wins over an unanswered question', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 4),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 3),
      rig.q('Q-3', topic: 'chat', sub: 's3', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-3');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);

    expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
    expect(find.text('1 of 1'), findsNothing);
  });

  rig.scene('a partly answered group also sends you back to the list', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 4),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 3),
      rig.q('Q-3', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);

    expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
  });

  rig.scene('nothing ready elsewhere: the next unanswered question opens', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);

    expect(rig.repo.sent.map((m) => m['id']).toList(), equals(['Q-1']));
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
  });
}
