import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../application/admin_fakes.dart';
import '../../../support/admin_answer_scene.dart';
import '../../../support/admin_questions_rig.dart';

/// Tests for sending answers from the tap, including lock handling,
/// retries, and timing of the 3‑minute window.
void main() {
  final rig = QRig();
  final s = AnswerScene(rig);
  setUp(s.setUp);

  /// The answer waits at the computer's door; [s.repo.gate] lets it in.
  Future<Completer<void>> held(WidgetTester t, AnswerKind k) async {
    final gate = Completer<void>();
    s.repo.gate = gate;
    await s.tapSend(t, k);
    return gate;
  }

  Future<void> take(WidgetTester t, Completer<void> gate) async {
    gate.complete();
    s.repo.gate = null;
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester t) =>
      rig.deliver(t, [okResult(1, rig.repo.nextUpSeq - 1)]);

  for (final name in s.kinds.keys) {
    final k = s.kinds[name]!;
    rig.scene('$name shows sending from the tap, before the computer took it', (
      tester,
    ) async {
      final gate = await held(tester, k);
      s.onTheWay(tester, k);
      await take(tester, gate);
      s.onTheWay(tester, k);
      await confirm(tester);
      await s.goneForGood(tester, k);
    });

    rig.scene(
      '$name still shows sending after a lock, before the computer took it',
      (tester) async {
        final gate = await held(tester, k);
        await s.lock(tester);
        await s.unlock(tester);
        s.onTheWay(tester, k);
        await rig.advance(tester, const Duration(seconds: 30));
        s.onTheWay(tester, k);
        await take(tester, gate);
        s.onTheWay(tester, k);
        await confirm(tester);
        await s.goneForGood(tester, k);
      },
    );

    rig.scene(
      '$name: a failed Send again and a lock, then it is saved and one Send works',
      (tester) async {
        final a = await s.send(tester, k);
        await rig.deliver(tester, [s.refused(a)]);
        expect(s.retry, findsOneWidget, reason: 'setup: Send again is offered');
        rig.repo.sendResult = const Err(NetworkFailure('x'));
        await rig.advance(tester, const Duration(seconds: 5));
        await tester.tap(s.retry);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(
          s.answersSent().length,
          2,
          reason: 'setup: the second try left and failed',
        );
        rig.repo.sendResult = null;
        await s.lock(tester);
        await s.unlock(tester);
        expect(
          s.sending(tester),
          findsNothing,
          reason: 'the failed one is not on its way',
        );
        expect(s.saved(k.id), findsOneWidget, reason: 'the answer is saved');
        expect(s.canSend(tester, k.sub), isTrue, reason: 'it can be sent');
        await rig.advance(tester, const Duration(minutes: 5));
        expect(s.answersSent().length, 2, reason: 'not sent by itself');
        await tester.tap(find.byKey(ValueKey('admin-send-sub-chat|${k.sub}')));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(
          s.answersSent(),
          List.filled(3, '${k.id}=${k.answer}'),
          reason: 'one tap, one message',
        );
        expect(s.sending(tester), findsOneWidget);
        expect(s.canSend(tester, k.sub), isFalse, reason: 'not a second time');
        await confirm(tester);
        await s.goneForGood(tester, k, sent: 3);
      },
    );
  }

  for (final locked in [false, true]) {
    rig.scene(
      'the 3 minutes count from the tap${locked ? ', across a lock' : ''}',
      (tester) async {
        final gate = await held(tester, s.option);
        if (locked) {
          await s.lock(tester);
          await s.unlock(tester);
        }
        await rig.advance(tester, const Duration(minutes: 2));
        await take(tester, gate);
        await rig.advance(tester, const Duration(seconds: 55));
        await rig.deliver(tester, const []);
        s.onTheWay(tester, s.option);
        await rig.advance(tester, const Duration(seconds: 10));
        await rig.deliver(tester, const []);
        expect(
          s.sending(tester),
          findsNothing,
          reason: '3 minutes after the tap',
        );
        expect(s.saved(s.option.id), findsOneWidget);
        expect(s.canSend(tester, s.option.sub), isTrue);
        expect(s.answersSent().length, 1, reason: 'not sent by itself');
      },
    );
  }
}
