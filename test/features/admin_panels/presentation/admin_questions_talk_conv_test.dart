import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // Helper to find the Talk in the Box button.
  Finder talkBtn(String id) => find.byKey(ValueKey('admin-question-talk-$id'));

  // Collect all Text widget data.
  Set<String> texts() => find
      .byType(Text)
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .toSet();

  rig.scene('ok with conv in the feed opens that conversation', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await rig.deliver(tester, [
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c1'),
    ]);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(talkBtn('Q-M-00012'), findsNothing);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  rig.scene(
    'ok with conv not yet in the feed shows the Talk list, then opens it when it arrives',
    (tester) async {
      rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
      await rig.open(tester);
      await rig.openRow(tester, 'Q-M-00012');
      await tester.tap(talkBtn('Q-M-00012'));
      await tester.pump();
      await rig.deliver(tester, [
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
      ]);
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
      final c2 = rig.convItem('c2');
      await rig.deliver(tester, const [], items: [c2]);
      expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
      expect(find.text('Topic c2'), findsWidgets);
      await tester.pump(adminTalkWait + const Duration(seconds: 10));
    },
  );

  rig.scene('ok without conv switches to the Talk list only', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await rig.deliver(tester, [okResult(1, 1)]);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  rig.scene('ok false shows the failed notice and stays on Questions', (
    tester,
  ) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    final before = texts();
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await rig.deliver(tester, [failResult(1, 1, AdminAnswerCode.badRequest)]);
    expect(talkBtn('Q-M-00012'), findsOneWidget);
    expect(texts().difference(before), isNotEmpty);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  rig.scene(
    'no result row in 30 s shows the failed notice and stays on Questions',
    (tester) async {
      rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
      await rig.open(tester);
      await rig.openRow(tester, 'Q-M-00012');
      final before = texts();
      await tester.tap(talkBtn('Q-M-00012'));
      await tester.pump();
      await tester.pump(adminTalkWait + const Duration(seconds: 1));
      expect(talkBtn('Q-M-00012'), findsOneWidget);
      expect(texts().difference(before), isNotEmpty);
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
      await tester.pump(adminTalkWait + const Duration(seconds: 10));
    },
  );

  rig.scene('a conversation that never arrives is not opened after 30 s', (
    tester,
  ) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await rig.deliver(tester, [
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
    ]);
    await tester.pump(adminTalkWait + const Duration(seconds: 1));
    final c2 = rig.convItem('c2');
    await rig.deliver(tester, const [], items: [c2]);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  rig.scene('double tap sends once', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'), warnIfMissed: false);
    await tester.pump();
    expect(rig.repo.sent.length, 1);
    await rig.deliver(tester, [failResult(1, 1, AdminAnswerCode.badRequest)]);
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    expect(rig.repo.sent.length, 2);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  rig.scene('after the 30 s timeout a new tap sends again', (tester) async {
    rig.load([rig.q('Q-M-00012', at: 2), rig.convItem('c1')]);
    await rig.open(tester);
    await rig.openRow(tester, 'Q-M-00012');
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'), warnIfMissed: false);
    await tester.pump();
    expect(rig.repo.sent.length, 1);
    await tester.pump(adminTalkWait + const Duration(seconds: 1));
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    expect(rig.repo.sent.length, 2);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });
}
