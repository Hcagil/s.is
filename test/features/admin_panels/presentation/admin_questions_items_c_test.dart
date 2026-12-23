import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/l10n/app_localizations.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  final l = lookupAppLocalizations(const Locale('en'));

  Future<void> answer(WidgetTester t, String id) async {
    await rig.openRow(t, id);
    await rig.pick(t, 'a');
    await rig.tapBack(t);
  }

  rig.scene('item 11: a saved answer shows a check and its text', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await answer(tester, 'Q-1');

    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-1')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-2')),
      findsNothing,
    );
  });

  rig.scene('item 12: the answer status line shows a failure', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: const Size(412, 2000));

    await answer(tester, 'Q-1');

    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();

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

    expect(find.text(l.adminAnswerNotSent), findsOneWidget);
  });

  rig.scene('item 13: one Send per card in the header, label with the count', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-group-chat|s1')),
        matching: find.byKey(const ValueKey('admin-send-sub-chat|s1')),
      ),
      findsOneWidget,
    );
    expect(find.text('Send'), findsNWidgets(2));

    await answer(tester, 'Q-1');

    expect(find.text('Send (1)'), findsOneWidget);
  });

  rig.scene(
    'item 14: Send is off with nothing saved and green when all are saved',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
      ]);
      await rig.open(tester, size: const Size(412, 2000));

      expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isFalse);

      await answer(tester, 'Q-1');
      expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isTrue);
      expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('blue'));

      await answer(tester, 'Q-2');
      expect(rig.sendLook(tester, 'admin-send-sub-chat|s1'), equals('green'));
    },
  );

  rig.scene('item 15: Send sends only its card and clears the saved answer', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await answer(tester, 'Q-1');
    await answer(tester, 'Q-2');

    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();

    final sentIds = rig.repo.sent.map((m) => m['id']).toList();
    expect(sentIds, equals(['Q-1']));

    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-2')),
      findsOneWidget,
    );
  });

  rig.scene('item 15: a failed send stops and keeps the saved answers', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await answer(tester, 'Q-1');
    await answer(tester, 'Q-2');

    rig.repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));

    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('Message not sent. Your text is still here. Try again.'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 5));

    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-2')),
      findsOneWidget,
    );
    expect(rig.repo.sent.length <= 1, isTrue);
  });

  rig.scene('item 15: a written answer is stored until it is confirmed', (
    tester,
  ) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 2000));
    await rig.openRow(tester, 'Q-1');
    await rig.writeAndSave(tester, 'Q-1', 'words');
    await rig.tapBack(tester);
    expect(rig.spy.saved, isNotEmpty);
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    expect(rig.repo.sent, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(
      rig.spy.saved.toString(),
      contains('words'),
      reason: 'on its way, not confirmed yet',
    );
    final a = rig.container.read(adminPanelsProvider).answers.last;
    await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
    await tester.pump(const Duration(seconds: 1));
    expect(rig.spy.saved, isEmpty, reason: 'confirmed');
  });
}
