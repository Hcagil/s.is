import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(rig.setUp);

  List<AdminItem> items() => [
    rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
    rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    rig.q(
      'Q-3',
      topic: 'chat',
      sub: 's3',
      at: 1,
      kind: 'text',
      answers: const [],
    ),
  ];
  List<Object?> answersSent() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) '${m['id']}=${m['answer']}',
  ];
  Finder saved(String id) => find.byKey(ValueKey('admin-question-saved-$id'));
  Finder box(String id) => find.byKey(ValueKey('admin-question-text-$id'));

  final ways = <String, Future<void> Function(WidgetTester)>{
    'no leaving at all': (t) async {},
    'another panel': (t) async {
      await rig.tapTab(t, 'Talk');
      expect(
        find.text('text Q-1'),
        findsNothing,
        reason: 'setup: Questions left',
      );
      await rig.tapTab(t, 'Questions');
    },
    'leaving Admin Panels': (t) async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('admin-bottom-bar')),
        findsNothing,
        reason: 'setup: the panels are left',
      );
      rig.load(items());
      await t.tap(find.byKey(const ValueKey('base-open')));
      await t.pumpAndSettle();
      await rig.tapTab(t, 'Questions');
    },
    'the app lock': (t) async {
      final n = rig.container.read(adminPanelsProvider.notifier);
      expect(n.lock(), isTrue, reason: 'setup: locked');
      await t.pump(const Duration(seconds: 1));
      expect(
        find.text('text Q-1'),
        findsNothing,
        reason: 'setup: nothing shown while locked',
      );
      rig.load(items());
      await n.open('reason');
      await t.pumpAndSettle();
      await rig.tapTab(t, 'Questions');
    },
    'an app restart': (t) async {
      await t.pump(const Duration(seconds: 1));
      rig.load(items());
      await rig.restart(t, size: size, killed: true);
    },
  };

  Future<void> leave(WidgetTester t, String way) async {
    await ways[way]!(t);
    expect(
      find.text('text Q-1'),
      findsOneWidget,
      reason: 'setup: the questions are back',
    );
  }

  Future<void> begin(WidgetTester t) async {
    rig.load(items());
    await rig.open(t, size: size);
  }

  Future<void> openOther(WidgetTester t) async {
    await t.tap(find.textContaining('Other'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> stillReady(
    WidgetTester t,
    String id,
    String sub,
    String answer,
  ) async {
    expect(saved(id), findsOneWidget, reason: 'the answer is still chosen');
    expect(find.text(answer), findsOneWidget, reason: 'and the list shows it');
    expect(
      rig.sendOn(t, 'admin-send-sub-chat|$sub'),
      isTrue,
      reason: 'it can be sent',
    );
    await t.pump(const Duration(minutes: 2));
    expect(answersSent(), isEmpty, reason: 'nothing is sent by itself');
    await t.tap(find.byKey(ValueKey('admin-send-sub-chat|$sub')));
    await t.pumpAndSettle();
    expect(answersSent(), ['$id=$answer']);
  }

  for (final way in ways.keys) {
    rig.scene('$way: a chosen option stays', (tester) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'b');
      await rig.tapBack(tester);
      await leave(tester, way);
      await stillReady(tester, 'Q-1', 's1', 'b');
    });

    rig.scene('$way: a saved written answer stays', (tester) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-3');
      await rig.writeAndSave(tester, 'Q-3', 'my words');
      await rig.tapBack(tester);
      await leave(tester, way);
      await stillReady(tester, 'Q-3', 's3', 'my words');
    });

    rig.scene('$way: a saved Other answer stays', (tester) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-1');
      await openOther(tester);
      await rig.writeAndSave(tester, 'Q-1', 'my own');
      await rig.tapBack(tester);
      await leave(tester, way);
      await stillReady(tester, 'Q-1', 's1', 'my own');
    });

    rig.scene('$way: typed text that was not saved stays in its box', (
      tester,
    ) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-3');
      await tester.enterText(box('Q-3'), 'half a thought');
      await tester.pump(const Duration(milliseconds: 100));
      await rig.tapBack(tester);
      await leave(tester, way);
      await rig.openRow(tester, 'Q-3');
      expect(box('Q-3'), findsOneWidget);
      expect(
        find.descendant(of: box('Q-3'), matching: find.text('half a thought')),
        findsOneWidget,
      );
      expect(find.text('Send (1)'), findsNothing);
      expect(answersSent(), isEmpty);
    });
  }

  rig.scene(
    'an option chosen a second before the app is killed on the question page stays',
    (tester) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'b');
      await leave(tester, 'an app restart');
      await stillReady(tester, 'Q-1', 's1', 'b');
    },
  );

  rig.scene('locked on the question page: the chosen option stays', (
    tester,
  ) async {
    await begin(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'b');
    final n = rig.container.read(adminPanelsProvider.notifier);
    expect(n.lock(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    rig.load(items());
    await n.open('reason');
    await tester.pumpAndSettle();
    // The app may come back on the list or on the question page.
    final back = find.byKey(const ValueKey('admin-questions-back'));
    if (back.evaluate().isNotEmpty) await rig.tapBack(tester);
    await stillReady(tester, 'Q-1', 's1', 'b');
  });

  rig.scene('an option changed before leaving: the last one stays', (
    tester,
  ) async {
    await begin(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);
    await leave(tester, 'an app restart');
    await stillReady(tester, 'Q-1', 's1', 'b');
  });

  rig.scene('three questions keep their own answers, also after one was sent', (
    tester,
  ) async {
    await begin(tester);
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);
    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);
    await rig.openRow(tester, 'Q-3');
    await tester.enterText(box('Q-3'), 'third');
    await tester.pump(const Duration(milliseconds: 100));
    await rig.tapBack(tester);
    await leave(tester, 'an app restart');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-Q-1')),
        matching: find.text('a'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-Q-2')),
        matching: find.text('b'),
      ),
      findsOneWidget,
    );
    expect(saved('Q-3'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    expect(answersSent(), ['Q-1=a']);
    final a = rig.container.read(adminPanelsProvider).answers.last;
    await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
    await leave(tester, 'an app restart');
    expect(saved('Q-1'), findsNothing, reason: 'sent, so its draft is gone');
    expect(saved('Q-2'), findsOneWidget);
    await rig.openRow(tester, 'Q-3');
    expect(
      find.descendant(of: box('Q-3'), matching: find.text('third')),
      findsOneWidget,
    );
    expect(answersSent(), ['Q-1=a']);
  });

  rig.scene(
    'a failed send, then a restart: the answer stays and is not sent by itself',
    (tester) async {
      await begin(tester);
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'b');
      await rig.tapBack(tester);
      rig.repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
      await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
      await tester.pump(const Duration(seconds: 5));
      expect(
        saved('Q-1'),
        findsOneWidget,
        reason: 'setup: kept after the failure',
      );
      rig.repo.sendResult = null;
      rig.repo.sent.clear();
      await leave(tester, 'an app restart');
      await stillReady(tester, 'Q-1', 's1', 'b');
    },
  );
}
