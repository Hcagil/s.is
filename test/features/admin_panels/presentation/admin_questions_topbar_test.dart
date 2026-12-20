import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. the page top bar has back, position and Send
  rig.scene('the page top bar has back, position and Send', (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await rig.openRow(tester, 'Q-1');

    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-questions-position')),
      findsOneWidget,
    );
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-send')), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
  });

  // 2. back returns to the list
  rig.scene('back returns to the list', (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await rig.openRow(tester, 'Q-1');

    // tap back
    await rig.tapBack(tester);

    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
  });

  // 3. list: a sub Send is grey at 0, blue at 1 of 2, green at 2 of 2
  rig.scene('list: a sub Send is grey at 0, blue at 1 of 2, green at 2 of 2', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
    ]);
    await rig.open(tester);

    // initial state
    expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isFalse);
    expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('grey'));
    expect(find.byKey(const ValueKey('admin-send')), findsNothing);

    // answer Q-1
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    expect(find.text('Send (1)'), findsOneWidget);
    expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isTrue);
    expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('blue'));

    // answer Q-2
    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    expect(find.text('Send (2)'), findsOneWidget);
    expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('green'));
  });

  // 4. page: Send is grey until every question of the sub is saved, then green
  rig.scene(
    'page: Send is grey until every question of the sub is saved, then green',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
      ]);
      await rig.open(tester);

      // open Q-1 page
      await rig.openRow(tester, 'Q-1');

      // initial page send state
      expect(rig.sendOn(tester, 'admin-send'), isFalse);
      expect(rig.sendLook(tester, 'admin-send'), equals('grey'));

      // pick answer, move to Q-2 page
      await rig.pick(tester, 'a');

      expect(find.text('Send (1)'), findsOneWidget);
      // some unanswered: tappable, still grey
      expect(rig.sendOn(tester, 'admin-send'), isTrue);
      expect(rig.sendLook(tester, 'admin-send'), equals('blue'));

      // answer Q-2: the sub is complete, the page stays, Send is green
      await rig.pick(tester, 'a');
      expect(find.text('2 of 2'), findsOneWidget);
      expect(find.text('Send (2)'), findsOneWidget);
      expect(rig.sendOn(tester, 'admin-send'), isTrue);
      expect(rig.sendLook(tester, 'admin-send'), equals('green'));
    },
  );

  // 5. Send from a page sends only that sub and goes back to the list
  Future<void> pageSend(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();
  }

  rig.scene('page Send with some unanswered sends only the saved ones', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-3', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);
    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(rig.repo.sent.single['answer'], equals('a'));
  });

  rig.scene('after a page Send the next unanswered question opens', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
      rig.q('Q-3', topic: 'chat', sub: 's3', at: 1),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a'); // completes s1: stays
    await pageSend(tester);
    expect(rig.repo.sent.map((m) => m['id']), ['Q-1']);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
  });

  rig.scene('after a page Send with none unanswered left: the last page', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'b'); // completes s2: stays
    await rig.tapBack(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);
    expect(rig.repo.sent.length, 1);
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
  });

  rig.scene('after a page Send with nothing left at all: the list', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 3)]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await pageSend(tester);
    expect(rig.repo.sent.length, 1);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
  });

  // 6. list: a sub Send sends only that sub
  rig.scene('list: a sub Send sends only that sub', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester);

    // answer both questions
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);

    // send sub s2
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s2')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-2'));
    expect(rig.repo.sent.single['answer'], equals('b'));
  });

  // 7. list: a no-sub group has its Send on the topic header
  rig.scene('list: a no-sub group has its Send on the topic header', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', at: 2), // no sub
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester);

    // topic header send
    expect(find.byKey(const ValueKey('admin-send-topic-chat')), findsOneWidget);
    expect(rig.sendOn(tester, 'admin-send-topic-chat'), isFalse);

    // answer Q-1
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    // topic send now enabled
    expect(rig.sendOn(tester, 'admin-send-topic-chat'), isTrue);
    expect(rig.sendLook(tester, 'admin-send-topic-chat'), equals('green'));

    // sub send still disabled
    expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isFalse);

    // tap topic send
    await tester.tap(find.byKey(const ValueKey('admin-send-topic-chat')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(rig.repo.sent.single['answer'], equals('a'));
  });

  // 8. Send with nothing saved sends nothing
  rig.scene('Send with nothing saved sends nothing', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
    ]);
    await rig.open(tester);

    // tap sub Send without selecting any answer
    await tester.tap(
      find.byKey(const ValueKey('admin-send-sub-chat|s1')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(rig.repo.sent.isEmpty, isTrue);
  });

  // 9. layout: the sub header with its Send fits a 360 wide phone
  for (final saved in [false, true]) {
    rig.scene('the sub header fits a 360 wide phone (saved: $saved)', (
      tester,
    ) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
      ]);
      await rig.open(tester, size: const Size(360, 800));
      if (saved) {
        await rig.openRow(tester, 'Q-1');
        await rig.pick(tester, 'a');
        await rig.tapBack(tester);
      }
      expect(
        find.byKey(const ValueKey('admin-send-sub-chat|s1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
