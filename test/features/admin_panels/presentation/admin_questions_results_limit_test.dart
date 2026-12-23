// The phone keeps the last 100 results it could not use yet (they came while
// the panels were locked). The result an answer needs is not lost, and a poll
// that brings nothing new writes nothing.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import '../../../support/admin_answer_scene.dart';
import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  final rig = QRig();
  final s = AnswerScene(rig);
  late FakeAdminSeenStore seen;
  setUp(() {
    s.setUp();
    // The early results are kept in the store of the seen marks.
    seen = FakeAdminSeenStore();
    rig.seen = seen;
    rig.rebuild();
  });

  /// Leaves the panels and locks the app; back at home it goes on reading.
  Future<void> lockedAtHome(WidgetTester t) async {
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.popUntil((r) => r.isFirst);
    await t.pumpAndSettle();
    await s.lock(t);
    rig.toForeground(t);
    await t.pumpAndSettle();
    expect(
      rig.container.read(adminPanelsProvider).answers,
      isEmpty,
      reason: 'setup: locked, no answer in memory',
    );
    expect(
      find.byKey(const ValueKey('base-open')),
      findsOneWidget,
      reason: 'setup: home',
    );
  }

  /// The next poll of home brings [results].
  Future<void> poll(WidgetTester t, List<AdminAnswerResult> results) async {
    final n = rig.nextRow++;
    rig.repo.fetchQueue = [
      [deltaRow(n, n, cursor: 10 + n, results: results)],
    ];
    await rig.advance(t, const Duration(seconds: 6));
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: home read it');
    expect(rig.unlock.calls, 1, reason: 'setup: not unlocked again');
  }

  /// Everything that was stored, counted.
  int writes() => rig.snaps.saveCalls + rig.spy.saves + seen.saveCalls;

  /// Whether the phone still keeps the result that starts with [name].
  bool kept(String name) =>
      (seen.saved?['results'] ?? const {}).any((r) => r.startsWith(name));

  /// The app is killed and started again; the kept result is used.
  Future<void> killedThenGone(WidgetTester t) async {
    await s.restart(t);
    await s.goneForGood(t, s.option);
  }

  for (final n in [99, 100, 101]) {
    rig.scene(
      '$n other results first, then the needed one: kept, and empty polls write nothing',
      (tester) async {
        final a = await s.send(tester, s.option);
        await lockedAtHome(tester);
        await poll(tester, [
          for (var i = 0; i < n; i++) okResult(a.epoch, 1000 + i),
        ]);
        final before = writes();
        await poll(tester, [okResult(a.epoch, a.upSeq)]);
        expect(
          writes(),
          greaterThan(before),
          reason: 'control: a new result is stored',
        );
        final mine = '${a.epoch}:${a.upSeq}:';
        expect(kept(mine), isTrue, reason: 'setup: the needed one is stored');
        final stored = writes();
        final reads = rig.repo.fetchCalls.length;
        for (var i = 0; i < 110; i++) {
          await rig.advance(tester, const Duration(seconds: 5));
          expect(kept(mine), isTrue, reason: 'still stored after poll $i');
        }
        expect(
          rig.repo.fetchCalls.length,
          greaterThanOrEqualTo(reads + 110),
          reason: 'setup: home went on reading',
        );
        expect(writes(), stored, reason: 'nothing new, nothing written');
        await killedThenGone(tester);
      },
    );

    rig.scene('$n read marks sent after the answer: its confirmation is kept', (
      tester,
    ) async {
      final a = await s.send(
        tester,
        s.option,
        list: [...s.items(), rig.convItem('c1')],
      );
      final ctrl = rig.container.read(adminPanelsProvider.notifier);
      final conv = rig.container
          .read(adminPanelsProvider)
          .snapshot
          .conversations
          .firstWhere((c) => c.id == 'c1');
      for (var i = 1; i <= n; i++) {
        await ctrl.markConversationRead(conv, i);
      }
      expect(
        rig.repo.sent.where((m) => m.containsKey('upto')).length,
        n,
        reason: 'setup: the marks left',
      );
      final last = rig.repo.nextUpSeq - 1;
      await lockedAtHome(tester);
      await poll(tester, [
        okResult(a.epoch, a.upSeq),
        for (var i = a.upSeq + 1; i <= last; i++) okResult(a.epoch, i),
      ]);
      final mine = '${a.epoch}:${a.upSeq}:';
      expect(kept(mine), isTrue, reason: 'setup: the needed one is stored');
      final stored = writes();
      await rig.advance(tester, const Duration(seconds: 6));
      await rig.advance(tester, const Duration(seconds: 6));
      expect(writes(), stored, reason: 'nothing new, nothing written');
      await killedThenGone(tester);
    });
  }
}
