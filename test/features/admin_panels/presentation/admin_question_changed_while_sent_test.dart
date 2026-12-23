// test/features/admin_panels/presentation/admin_question_changed_while_sent_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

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
