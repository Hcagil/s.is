import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';

/// The app is locked by leaving it for a while with a question page open.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();

  List<AdminItem> items() => [
    rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
    rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
  ];
  final bar = find.byKey(const ValueKey('admin-bottom-bar'));
  final back = find.byKey(const ValueKey('admin-questions-back'));

  Future<void> openPage(WidgetTester t, {required bool entry}) async {
    rig.entry = entry;
    rig.useClock();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    expect(back, findsOneWidget, reason: 'setup: the question page');
    expect(bar, findsNothing, reason: 'setup: the question page');
  }

  Future<void> away(WidgetTester t, Duration d) async {
    rig.toBackground(t);
    await rig.advance(t, d);
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isFalse,
      reason: 'setup: locked',
    );
  }

  void canMoveOn(WidgetTester t, String when) {
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isTrue,
      reason: 'setup: unlocked again $when',
    );
    expect(find.text('text Q-1'), findsOneWidget, reason: 'setup: shown $when');
    expect(
      bar.evaluate().length + back.evaluate().length,
      1,
      reason: 'the bottom bar or the back button is there $when',
    );
  }

  for (final entry in [true, false]) {
    final where = entry ? 'opened from home' : 'the panels alone';
    for (final d in const [Duration(seconds: 1), Duration(minutes: 10)]) {
      rig.scene(
        '$where, away for ${d.inSeconds} s on a question page: a way on is there',
        (tester) async {
          await openPage(tester, entry: entry);
          await away(tester, d);
          rig.loadFresh(items());
          rig.toForeground(tester);
          await tester.pumpAndSettle();
          expect(rig.unlock.calls, 2, reason: 'setup: asked to unlock');
          canMoveOn(tester, 'at once');
          await rig.advance(tester, const Duration(seconds: 20));
          canMoveOn(tester, 'after 20 s');
        },
      );
    }

    rig.scene('$where, the unlock takes 8 s: a way on is there', (
      tester,
    ) async {
      await openPage(tester, entry: entry);
      await away(tester, const Duration(minutes: 1));
      rig.loadFresh(items());
      final hold = Completer<AdminUnlockResult>();
      rig.unlock.hold = hold;
      rig.toForeground(tester);
      // Not advance(): the spinner of the wait never settles.
      rig.now = rig.now.add(const Duration(seconds: 8));
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(milliseconds: 100));
      hold.complete(AdminUnlockResult.ok);
      rig.unlock.hold = null;
      await tester.pumpAndSettle();
      canMoveOn(tester, 'at once');
      await rig.advance(tester, const Duration(seconds: 20));
      canMoveOn(tester, 'after 20 s');
    });
  }
}
