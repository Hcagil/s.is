import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

/// A new link number empties what was typed and chosen; a plain lock keeps it.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(() {
    rig.entry = true;
    rig.useClock();
  });

  AdminItem written(String id, String sub, int time) => rig.q(
    id,
    topic: 'chat',
    sub: sub,
    at: time,
    kind: 'text',
    answers: const [],
  );
  List<AdminItem> items() => [
    rig.q('Q-1', topic: 'chat', sub: 's1', at: 4),
    rig.q('Q-2', topic: 'chat', sub: 's2', at: 3),
    written('Q-3', 's3', 2),
    written('Q-4', 's4', 1),
  ];
  Finder box(String id) => find.byKey(ValueKey('admin-question-text-$id'));
  Finder saved(String id) => find.byKey(ValueKey('admin-question-saved-$id'));
  String textOf(WidgetTester t, String id) =>
      t.widget<TextField>(box(id)).controller!.text;
  List<Object?> answersSent() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) '${m['id']}=${m['answer']}',
  ];
  bool unlocked() => rig.container.read(adminPanelsProvider).hasSnapshot;

  Future<void> openOther(WidgetTester t) async {
    await t.tap(find.textContaining('Other'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> typeInto(WidgetTester t, String id, String text) async {
    await t.enterText(box(id), text);
    await t.pump(const Duration(seconds: 1));
  }

  /// Q-1 chosen, Q-2 typed under Other, Q-3 half typed, Q-4 written and saved.
  Future<void> fill(WidgetTester t) async {
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    await rig.pick(t, 'b');
    await rig.tapBack(t);
    await rig.openRow(t, 'Q-2');
    await openOther(t);
    await typeInto(t, 'Q-2', 'half two');
    await rig.tapBack(t);
    await rig.openRow(t, 'Q-3');
    await typeInto(t, 'Q-3', 'half three');
    await rig.tapBack(t);
    await rig.openRow(t, 'Q-4');
    await rig.writeAndSave(t, 'Q-4', 'whole four');
    await rig.tapBack(t);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(saved('Q-1'), findsOneWidget, reason: 'setup: chosen');
    expect(saved('Q-4'), findsOneWidget, reason: 'setup: saved');
    expect(rig.sendOn(t, 'admin-send-sub-chat|s1'), isTrue, reason: 'setup');
    expect(rig.spy.saved.toString(), contains('half three'), reason: 'setup');
    expect(answersSent(), isEmpty, reason: 'setup');
  }

  /// The computer was linked again and sends the very same questions.
  Future<void> newLink(WidgetTester t) async {
    final cleared = rig.spy.clears;
    rig.repo.statusResult = const Ok<AdminStatus?>(
      AdminStatus(AdminLinkPhase.linked, epoch: 2),
    );
    rig.repo.sendEpoch = 2;
    rig.repo.fetchQueue = [
      [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: items())],
    ];
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await rig.advance(t, const Duration(seconds: 6));
    expect(rig.spy.clears, greaterThan(cleared), reason: 'setup: wiped');
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the new list is read');
    expect(unlocked(), isTrue, reason: 'setup: the panels are still open');
  }

  Future<void> lockAndUnlock(WidgetTester t) async {
    rig.toBackground(t);
    await t.pump(const Duration(seconds: 1));
    expect(unlocked(), isFalse, reason: 'setup: locked');
    rig.loadFresh(items());
    rig.toForeground(t);
    await t.pumpAndSettle();
    expect(rig.unlock.calls, 2, reason: 'setup: unlocked again');
    expect(unlocked(), isTrue, reason: 'setup: unlocked again');
  }

  void listShown() =>
      expect(find.text('text Q-1'), findsOneWidget, reason: 'setup: the list');

  rig.scene('a new link: the chosen option and its saved mark are gone', (
    tester,
  ) async {
    await fill(tester);
    await newLink(tester);
    listShown();
    expect(saved('Q-1'), findsNothing, reason: 'chosen mark gone');
    await rig.openRow(tester, 'Q-1');
    expect(find.text('Send (1)'), findsNothing);
    expect(find.text('Send (2)'), findsNothing);
  });

  rig.scene('a new link: the written and saved answer is gone', (tester) async {
    await fill(tester);
    await newLink(tester);
    listShown();
    expect(saved('Q-4'), findsNothing, reason: 'saved mark gone');
    expect(find.text('whole four'), findsNothing);
    await rig.openRow(tester, 'Q-4');
    expect(box('Q-4'), findsOneWidget);
    expect(textOf(tester, 'Q-4'), isEmpty);
  });

  rig.scene('a new link: the half-typed answer is gone', (tester) async {
    await fill(tester);
    await newLink(tester);
    listShown();
    await rig.openRow(tester, 'Q-3');
    expect(textOf(tester, 'Q-3'), isEmpty);
  });

  rig.scene('a new link: the text under Other is gone', (tester) async {
    await fill(tester);
    await newLink(tester);
    listShown();
    await rig.openRow(tester, 'Q-2');
    expect(find.text('half two'), findsNothing);
    if (box('Q-2').evaluate().isEmpty) await openOther(tester);
    expect(textOf(tester, 'Q-2'), isEmpty);
  });

  rig.scene('a new link: nothing can be sent from the old state', (
    tester,
  ) async {
    await fill(tester);
    await newLink(tester);
    listShown();
    for (final sub in ['s1', 's4']) {
      final send = find.byKey(ValueKey('admin-send-sub-chat|$sub'));
      if (send.evaluate().isNotEmpty) {
        await tester.tap(send, warnIfMissed: false);
        await tester.pumpAndSettle();
      }
    }
    expect(answersSent(), isEmpty);
  });

  rig.scene(
    'a new link with the question page open: the half-typed answer is gone',
    (tester) async {
      rig.load(items());
      await rig.open(tester, size: size);
      await rig.openRow(tester, 'Q-3');
      await typeInto(tester, 'Q-3', 'half three');
      await newLink(tester);
      if (box('Q-3').evaluate().isEmpty) await rig.openRow(tester, 'Q-3');
      expect(textOf(tester, 'Q-3'), isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(
        rig.spy.saved.toString(),
        isNot(contains('half three')),
        reason: 'not stored again',
      );
    },
  );

  rig.scene('a plain lock and unlock: text, choice and saved marks are back', (
    tester,
  ) async {
    await fill(tester);
    await lockAndUnlock(tester);
    if (find.text('text Q-1').evaluate().isEmpty) {
      await rig.tapTab(tester, 'Questions');
    }
    listShown();
    expect(saved('Q-1'), findsOneWidget);
    expect(saved('Q-4'), findsOneWidget);
    expect(rig.sendOn(tester, 'admin-send-sub-chat|s1'), isTrue);
    await rig.openRow(tester, 'Q-3');
    expect(textOf(tester, 'Q-3'), equals('half three'));
    await rig.tapBack(tester);
    await rig.openRow(tester, 'Q-2');
    if (box('Q-2').evaluate().isEmpty) await openOther(tester);
    expect(textOf(tester, 'Q-2'), equals('half two'));
    expect(answersSent(), isEmpty);
  });
}
