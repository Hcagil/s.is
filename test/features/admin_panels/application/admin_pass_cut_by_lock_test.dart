// A pass cut by a real lock loses no row and no file; a pass cut by a wipe brings nothing back.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_cut_pass_rig.dart';

void expectAllThere(CutPass w) {
  expect(w.state.snapshot.questions, hasLength(2), reason: 'no row is missing');
  expect(w.fileIds, contains('f1'), reason: 'no file is missing');
}

void main() {
  // 1. Real lock after a pass (small update or whole list)
  for (final delta in [true, false]) {
    final what = delta ? 'a small update' : 'the whole list';
    for (final where in savePoints) {
      test(
        '$what, the panels are open, a real lock at $where: nothing is missing after the next unlock',
        () async {
          final w = await CutPass.start(delta: delta);
          final letGo = w.holdAt(where);
          unawaited(w.ctrl.refresh());
          await pumpEventQueue();
          w.expectHeld(where);
          w.lockNow();
          letGo();
          await pumpEventQueue();
          expect(w.state.hasSnapshot, isFalse, reason: 'locked');
          await w.open();
          expectAllThere(w);
        },
      );
    }
  }

  // 2. Background pass, opened and locked again at a save point
  for (final delta in [true, false]) {
    final what = delta ? 'a small update' : 'the whole list';
    for (final where in savePoints) {
      test(
        '$what, a background pass, opened and locked again at $where: nothing is missing after the next unlock',
        () async {
          final w = await CutPass.start(delta: delta);
          w.lockNow();
          final letGo = w.holdAt(where);
          w.ctrl.startBackground();
          await pumpEventQueue();
          w.expectHeld(where);
          final opening = w.ctrl.open('r');
          await pumpEventQueue();
          w.ctrl.setForeground(false);
          w.ctrl.lock();
          letGo();
          await opening.timeout(const Duration(seconds: 5));
          await pumpEventQueue();
          expect(w.state.hasSnapshot, isFalse, reason: 'locked');
          await w.open();
          expectAllThere(w);
        },
      );
    }
  }

  // 3. Signed out or not the owner any more at a save point
  for (final how in ['signed out', 'not the owner any more']) {
    for (final where in savePoints) {
      test('$how at $where: nothing comes back', () async {
        final w = await CutPass.start(delta: false);
        final letGo = w.holdAt(where);
        unawaited(w.ctrl.refresh());
        await pumpEventQueue();
        w.expectHeld(where);
        if (how == 'signed out') {
          w.signOut();
        } else {
          w.repo.statusResult = const Ok<AdminStatus?>(null);
          unawaited(w.ctrl.refresh());
        }
        await pumpEventQueue();
        letGo();
        await pumpEventQueue();
        if (how != 'signed out') {
          await w.ctrl.refresh().timeout(const Duration(seconds: 5));
        }
        await pumpEventQueue();
        expect(w.state.hasSnapshot, isFalse, reason: 'nothing on the screen');
        expect(w.snap.saved, isNull, reason: 'no row comes back');
        expect(await w.files.load(), isEmpty, reason: 'no file comes back');
        expect(w.fileIds, isEmpty);
      });
    }
  }

  // 4. Control, no lock at a save point: everything arrives
  for (final where in savePoints) {
    test('control, no lock at $where: everything arrives', () async {
      final w = await CutPass.start(delta: true);
      final letGo = w.holdAt(where);
      unawaited(w.ctrl.refresh());
      await pumpEventQueue();
      w.expectHeld(where);
      letGo();
      await pumpEventQueue();
      expectAllThere(w);
    });
  }
}
