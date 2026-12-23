// A question leaves the list or changes: its old answer is never sent again.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_answer_scene.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  final s = AnswerScene(rig);
  setUp(s.setUp);

  Future<void> list(WidgetTester t, List<AdminItem> items) async {
    rig.loadFresh(items);
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await t.pumpAndSettle();
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the list was read');
  }

  Future<void> refusedOnce(WidgetTester t) async {
    final a = await s.send(t, s.option);
    await rig.deliver(t, [s.refused(a)]);
    expect(s.retry, findsOneWidget, reason: 'setup: Send again is offered');
  }

  Future<void> pressAgain(WidgetTester t, AdminAnswer old) async {
    final again = rig.container
        .read(adminPanelsProvider.notifier)
        .retryAnswer(old);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await again;
  }

  Future<void> nothingSent(WidgetTester t) async {
    expect(s.answersSent(), ['Q-1=b'], reason: 'sent once, never again');
    expect(s.sending(t), findsNothing);
    expect(
      s.saved('Q-1'),
      findsNothing,
      reason: 'the new question has no answer',
    );
    expect(s.canSend(t, 's1'), isFalse);
  }

  final Map<String, AdminItem Function()> other = {
    'other text': () => s.q1(question: 'something else', seq: 2),
    'other options': () => s.q1(answers: const ['c', 'b'], seq: 2),
  };

  for (final name in other.keys) {
    rig.scene('gone, then back with $name: Send again sends nothing', (
      tester,
    ) async {
      await refusedOnce(tester);
      await list(tester, [s.q3(), s.q9()]);
      expect(s.retry, findsNothing);
      await list(tester, [other[name]!(), s.q3(), s.q9()]);
      expect(s.retry, findsNothing, reason: 'nothing old to send');
      await nothingSent(tester);
    });

    rig.scene('changed in place with $name: Send again sends nothing', (
      tester,
    ) async {
      await refusedOnce(tester);
      await list(tester, [other[name]!(), s.q3(), s.q9()]);
      expect(s.retry, findsNothing, reason: 'nothing old to send');
      await nothingSent(tester);
    });

    rig.scene('changed with $name, Send again tapped before the redraw', (
      tester,
    ) async {
      await refusedOnce(tester);
      rig.loadFresh([other[name]!(), s.q3(), s.q9()]);
      await rig.container.read(adminPanelsProvider.notifier).refresh();
      // The new list is here, but the button is still on the screen.
      await tester.tap(s.retry);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await nothingSent(tester);
    });
  }

  rig.scene('gone, Send again tapped before the redraw', (tester) async {
    await refusedOnce(tester);
    rig.loadFresh([s.q3(), s.q9()]);
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await tester.tap(s.retry);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await nothingSent(tester);
  });

  rig.scene('control: the question stays, Send again sends it once more', (
    tester,
  ) async {
    await refusedOnce(tester);
    final old = rig.container.read(adminPanelsProvider).answers.last;
    await pressAgain(tester, old);
    expect(s.answersSent(), ['Q-1=b', 'Q-1=b']);
  });
}
