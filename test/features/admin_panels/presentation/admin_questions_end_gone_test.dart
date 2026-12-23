import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  Future<void> swipeLeft(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
  }

  const ticks = [
    Icons.check_circle_outline_rounded,
    Icons.check_circle_rounded,
    Icons.check_circle_outline,
    Icons.check_circle,
    Icons.check_rounded,
    Icons.check,
    Icons.done_rounded,
    Icons.done,
    Icons.done_all_rounded,
    Icons.done_all,
    Icons.task_alt_rounded,
    Icons.task_alt,
  ];
  final tick = find.byWidgetPredicate(
    (w) => w is Icon && ticks.contains(w.icon),
  );

  Future<void> start(
    WidgetTester t,
    int n, {
    Locale locale = const Locale('en'),
  }) async {
    rig.load([
      for (var i = 1; i <= n; i++)
        rig.q('Q-$i', topic: 'chat', sub: 's$i', at: 10 - i),
    ]);
    await rig.open(t, size: const Size(412, 1600), locale: locale);
    await rig.openRow(t, 'Q-1');
  }

  Future<void> toEnd(WidgetTester t, int n, {int answered = 0}) async {
    for (var i = 0; i < n; i++) {
      if (i < answered) await rig.pick(t, 'a');
      await swipeLeft(t);
    }
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
      reason: 'setup: the end page',
    );
  }

  Future<void> sendGroup(WidgetTester t, int i) async {
    final key = find.byKey(ValueKey('admin-end-send-chat|s$i'));
    expect(key, findsOneWidget, reason: 'setup: group $i can be sent');
    await t.tap(key);
    await t.pumpAndSettle();
    expect(
      rig.repo.sent.where((m) => m['id'] == 'Q-$i').toList().length,
      1,
      reason: 'setup: it left the phone',
    );
  }

  /// The computer took the question off its list.
  AdminItem gone(String id) => AdminItem(
    id: 'q:$id',
    kind: 'question',
    seq: 2,
    removed: true,
    fields: const {},
  );

  Future<void> sentAndGone(
    WidgetTester t,
    int n, {
    required bool together,
  }) async {
    await start(t, n);
    await toEnd(t, n, answered: 1);
    await sendGroup(t, 1);
    final a = rig.container.read(adminPanelsProvider).answers.last;
    final result = okResult(a.epoch, a.upSeq);
    if (together) {
      await rig.deliver(t, [result], items: [gone('Q-1')]);
    } else {
      await rig.deliver(t, const [], items: [gone('Q-1')]);
      for (final text in ['Answer sent', 'All answers sent', '1 answer sent']) {
        expect(
          find.text(text),
          findsNothing,
          reason: 'not confirmed yet: $text',
        );
      }
      expect(tick, findsNothing, reason: 'not confirmed yet');
      await rig.deliver(t, [result]);
    }
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
      reason: 'still on the end page',
    );
  }

  for (final together in [true, false]) {
    final when = together ? 'with' : 'before';
    rig.scene(
      '1 of 2 sent, its question leaves the list $when the result: 1 answer sent',
      (tester) async {
        await sentAndGone(tester, 2, together: together);
        expect(find.text('1 answer sent'), findsOneWidget);
        expect(
          find.text(
            '1 question is still open. Swipe right to go back and answer it.',
          ),
          findsOneWidget,
        );
        expect(tick, findsNothing);
      },
    );
    rig.scene(
      'the only one sent, its question leaves the list $when the result: Answer sent',
      (tester) async {
        await sentAndGone(tester, 1, together: together);
        expect(find.text('Answer sent'), findsOneWidget);
        expect(find.text('Nothing else to answer here.'), findsOneWidget);
        expect(tick, findsOneWidget);
      },
    );
  }
}
