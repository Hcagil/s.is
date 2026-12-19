import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('From c-NN link shows on the row when conv is set', (tester) async {
    rig.load([rig.q('Q-1', conv: 'c-12', at: 2)]);
    await rig.open(tester);

    final linkKey = ValueKey('admin-question-conv-Q-1');
    expect(find.byKey(linkKey), findsOneWidget);
    expect(find.text('From c-12'), findsOneWidget);
    await tester.pump(const Duration(seconds: 40));
  });

  rig.scene('no From link without conv', (tester) async {
    rig.load([rig.q('Q-1', at: 2)]);
    await rig.open(tester);

    final linkKey = ValueKey('admin-question-conv-Q-1');
    expect(find.byKey(linkKey), findsNothing);
    expect(find.textContaining('From c-'), findsNothing);
    await tester.pump(const Duration(seconds: 40));
  });

  rig.scene('the From link is also on the page and only for its question', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', conv: 'c-7', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    final linkKey = ValueKey('admin-question-conv-Q-1');
    expect(find.byKey(linkKey), findsOneWidget);

    // swipe to next page
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.byKey(linkKey), findsNothing);
    await tester.pump(const Duration(seconds: 40));
  });

  rig.scene('tapping the From link opens that conversation in Talk', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', conv: 'c1', at: 2), rig.convItem('c1')]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    final linkKey = ValueKey('admin-question-conv-Q-1');
    await tester.tap(find.byKey(linkKey));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    await tester.pump(const Duration(seconds: 40));
  });

  rig.scene('Talk in the Box is on the page, not on the list', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2)]);
    await rig.open(tester);

    final talkKey = ValueKey('admin-question-talk-Q-M-00012');
    expect(find.byKey(talkKey), findsNothing);

    // open Q-M-00012 page
    await tester.tap(find.text('text Q-M-00012'));
    await tester.pumpAndSettle();

    expect(find.byKey(talkKey), findsOneWidget);
    await tester.pump(const Duration(seconds: 40));
  });

  for (final id in [
    'Q-1',
    'Q-M-123',
    'Q-M-123456',
    'Q-C-00012',
    'xQ-M-00012',
    'Q-M-00012x',
  ]) {
    rig.scene('no Talk in the Box for id $id', (tester) async {
      rig.load([rig.q(id, at: 2)]);
      await rig.open(tester);
      await tester.tap(find.text('text $id'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('admin-question-talk-$id')), findsNothing);
    });
  }

  rig.scene('Talk in the Box sends talk_about', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);

    // open page
    await tester.tap(find.text('text Q-M-00012'));
    await tester.pumpAndSettle();

    final talkKey = ValueKey('admin-question-talk-Q-M-00012');
    await tester.tap(find.byKey(talkKey));
    await tester.pump();

    expect(rig.repo.sent.length, 1);
    final sent = rig.repo.sent.single;
    expect(sent['kind'], equals('talk_about'));
    expect(sent['id'], equals('Q-M-00012'));
    await tester.pump(const Duration(seconds: 40));
  });

  rig.scene(
    'a successful Talk in the Box closes the page and opens the Talk tab',
    (tester) async {
      rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
      await rig.open(tester);

      // open page
      await tester.tap(find.text('text Q-M-00012'));
      await tester.pumpAndSettle();

      final talkKey = ValueKey('admin-question-talk-Q-M-00012');
      await tester.tap(find.byKey(talkKey));
      await tester.pump();

      // deliver success
      await rig.deliver(tester, [okResult(1, 1)]);

      expect(find.byKey(talkKey), findsNothing);
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
      await tester.pump(const Duration(seconds: 40));
    },
  );

  rig.scene('a failed Talk in the Box keeps the page and shows a notice', (
    tester,
  ) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);

    // set failure
    rig.repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));

    // open page
    await tester.tap(find.text('text Q-M-00012'));
    await tester.pumpAndSettle();

    final talkKey = ValueKey('admin-question-talk-Q-M-00012');
    await tester.tap(find.byKey(talkKey));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 40));

    expect(find.byKey(talkKey), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);
  });
}
