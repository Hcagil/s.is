import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  int statuses(AppLocalizations l) =>
      find.text(l.adminWaiting).evaluate().length +
      find.text(l.adminAnswerSending).evaluate().length;

  Future<void> sendA(WidgetTester tester) async {
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
  }

  rig.scene('A an answer being sent shows one status', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));

    final l = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('admin-bottom-bar'))),
    );

    await sendA(tester);

    expect(statuses(l), 1);
  });

  rig.scene(
    'B computer marks the question waiting before its result: one status',
    (tester) async {
      rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
      await rig.open(tester, size: const Size(412, 800));

      final l = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('admin-bottom-bar'))),
      );

      await sendA(tester);

      final waitingQ = AdminItem(
        id: 'q:Q-1',
        kind: 'question',
        seq: 2,
        removed: false,
        fields: {
          'id': 'Q-1',
          'question': 'text Q-1',
          'answers': ['a', 'b'],
          'state': 'waiting',
          'topic': 'chat',
          'sub': 's1',
          'at': 1,
        },
      );
      rig.repo.fetchQueue = [
        [
          deltaRow(2, 2, cursor: 7, items: [waitingQ]),
        ],
      ];
      await rig.container.read(adminPanelsProvider.notifier).refresh();
      await tester.pumpAndSettle();

      expect(statuses(l), 1);
    },
  );

  rig.scene('C ok result: only the sent status', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));

    final l = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('admin-bottom-bar'))),
    );

    await sendA(tester);

    final a = rig.container.read(adminPanelsProvider).answers.last;
    rig.repo.fetchQueue = [
      [
        deltaRow(2, 2, cursor: 7, results: [okResult(a.epoch, a.upSeq)]),
      ],
    ];
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();

    expect(find.text(l.adminWaiting), findsOneWidget);
    expect(find.text(l.adminAnswerSending), findsNothing);
  });

  rig.scene('D refused result: no waiting status, not-sent shown', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));

    final l = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('admin-bottom-bar'))),
    );

    await sendA(tester);

    final a = rig.container.read(adminPanelsProvider).answers.last;
    rig.repo.fetchQueue = [
      [
        deltaRow(
          2,
          2,
          cursor: 7,
          results: [failResult(a.epoch, a.upSeq, AdminAnswerCode.notOpen)],
        ),
      ],
    ];
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();

    expect(find.text(l.adminWaiting), findsNothing);
    expect(find.text(l.adminAnswerSending), findsNothing);
    expect(find.text(l.adminAnswerNotSent), findsOneWidget);
  });
}
