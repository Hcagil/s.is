// test/features/admin_panels/presentation/admin_question_changed_while_sent_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import '../../../support/admin_answer_scene.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  final s = AnswerScene(rig);
  setUp(s.setUp);

  rig.scene(
    'N1: Send again does not send an old answer to a question that changed on the way',
    (tester) async {
      final k = s.option;
      final gate = Completer<void>();
      s.repo.gate = gate;
      await s.tapSend(tester, k);
      await rig.deliver(
        tester,
        const [],
        items: [s.q1(question: 'A different question now', seq: 2)],
      );
      gate.complete();
      s.repo.gate = null;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await rig.deliver(tester, [
        s.refused((epoch: 1, upSeq: rig.repo.nextUpSeq - 1)),
      ]);
      await rig.advance(tester, const Duration(seconds: 5));
      if (s.retry.evaluate().isNotEmpty) {
        await tester.tap(s.retry.first);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }
      expect(s.answersSent(), [
        '${k.id}=${k.answer}',
      ], reason: 'the old answer must not go to the new question');
    },
  );

  for (final changed in [true, false]) {
    rig.scene(
      'N1: no result for 3 minutes, the question ${changed ? 'changed: Send again sends nothing' : 'is the same: Send again sends'}',
      (tester) async {
        final k = s.option;
        await s.send(tester, k);
        await rig.advance(tester, const Duration(minutes: 3, seconds: 1));
        await rig.advance(tester, const Duration(seconds: 6));
        expect(s.retry, findsOneWidget, reason: 'setup: Send again is offered');
        final old = rig.container.read(adminPanelsProvider).answers.last;
        await rig.deliver(
          tester,
          const [],
          items: [
            if (changed) s.q1(question: 'A different question now', seq: 2),
          ],
        );
        // A tap that was already on its way when the list changed.
        final again = rig.container
            .read(adminPanelsProvider.notifier)
            .retryAnswer(old);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await again;
        expect(s.answersSent(), hasLength(changed ? 1 : 2));
      },
    );
  }

  rig.scene('control: Send again sends when the question is the same', (
    tester,
  ) async {
    final k = s.option;
    await s.tapSend(tester, k);
    await tester.pumpAndSettle();
    await rig.deliver(tester, [
      s.refused((epoch: 1, upSeq: rig.repo.nextUpSeq - 1)),
    ]);
    await rig.advance(tester, const Duration(seconds: 5));
    expect(s.retry, findsOneWidget, reason: 'setup');
    await tester.tap(s.retry.first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(s.answersSent(), hasLength(2));
  });
}
