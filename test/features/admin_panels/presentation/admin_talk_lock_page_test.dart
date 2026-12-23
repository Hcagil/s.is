import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';

/// The app is locked by leaving it for a while with a Talk conversation open.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();

  List<AdminItem> items() => [rig.convItem('c1'), rig.convItem('c2')];
  final bar = find.byKey(const ValueKey('admin-bottom-bar'));
  final back = find.byKey(const ValueKey('admin-talk-back'));
  final tile = find.byKey(const ValueKey('admin-conv-tile-c1'));

  Future<void> openPage(WidgetTester t, {required bool entry}) async {
    rig.entry = entry;
    rig.useClock();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.tapTab(t, 'Talk');
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(back, findsOneWidget, reason: 'setup: the conversation');
    expect(tile, findsNothing, reason: 'setup: the conversation');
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
    final list = tile.evaluate().isNotEmpty;
    final page = back.evaluate().isNotEmpty;
    expect(
      list != page,
      isTrue,
      reason: 'the list or the conversation is shown $when',
    );
    if (list) {
      expect(bar, findsOneWidget, reason: 'the list has its bottom bar $when');
    }
  }

  for (final entry in [true, false]) {
    final where = entry ? 'opened from home' : 'the panels alone';
    for (final d in const [Duration(seconds: 1), Duration(minutes: 10)]) {
      rig.scene(
        '$where, away for ${d.inSeconds} s in a conversation: a way on is there',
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

    rig.scene(
      '$where, the unlock takes 8 s in a conversation: a way on is there',
      (tester) async {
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
      },
    );
  }
}
