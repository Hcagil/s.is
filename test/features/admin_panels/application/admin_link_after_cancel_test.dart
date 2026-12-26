// Something that starts while the panels are locked never shows the link screen, and the busy sign of linking ends.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_link_repo.dart';
import 'admin_fakes.dart';

void main() {
  late LinkRepo repo;
  late FakeAdminUnlock unlock;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  setUp(() {
    repo = LinkRepo();
    unlock = FakeAdminUnlock();
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  AdminPanelsState st() => c.read(adminPanelsProvider);
  Future<void> within(Future<Object?> f) =>
      f.timeout(const Duration(seconds: 5));

  Future<void> cancelled() async {
    unlock.result = AdminUnlockResult.cancelled;
    await within(ctrl.open('r'));
    await pumpEventQueue();
    expect(st().gate, isNot(AdminGate.ready), reason: 'setup: not unlocked');
  }

  Future<void> run(String name) async {
    switch (name) {
      case 'a refused send':
        repo.sendResult = const Err(DeniedFailure());
        await ctrl.answerQuestion('Q-1', 'a');
      case 'starting a link':
        await ctrl.startLink();
      case 'confirming a link':
        await ctrl.confirmLink('code');
      case 'checking a link':
        await ctrl.checkLink();
      case 'a poll':
        await ctrl.refresh();
      default:
        throw ArgumentError(name);
    }
  }

  for (final first in [
    'the first opening is cancelled',
    'opened, locked, then cancelled',
  ]) {
    for (final name in [
      'a refused send',
      'starting a link',
      'checking a link',
      'a poll',
    ]) {
      test('$first, then $name answers "not linked": no link screen', () async {
        if (first != 'the first opening is cancelled') {
          await within(ctrl.open('r'));
          await pumpEventQueue();
          expect(st().gate, AdminGate.ready, reason: 'setup');
          ctrl.setForeground(false);
          expect(ctrl.lock(), isTrue, reason: 'setup');
          ctrl.setForeground(true);
        }
        await cancelled();
        repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
        );
        repo.linkAnswer = const Ok(
          AdminStatus(AdminLinkPhase.confirm, epoch: 1),
        );
        await within(run(name));
        await pumpEventQueue();
        expect(
          st().gate,
          isNot(AdminGate.link),
          reason: 'the link screen only while unlocked',
        );
        expect(st().gate, isNot(AdminGate.ready));
      });
    }
  }

  for (final name in ['starting a link', 'confirming a link']) {
    test(
      '$name after a cancelled prompt, "linked" arrives: not busy',
      () async {
        repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.confirm, epoch: 1),
        );
        await cancelled();
        repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.linked, epoch: 1),
        );
        await within(run(name));
        await pumpEventQueue();
        expect(st().linkBusy, isFalse, reason: 'the busy sign ends');
        expect(st().gate, isNot(AdminGate.ready));
      },
    );
  }

  for (final name in ['starting a link', 'confirming a link']) {
    test(
      '$name behind the prompt, "linked" arrives, then cancel: not busy',
      () async {
        repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.confirm, epoch: 1),
        );
        unlock.hold = Completer<AdminUnlockResult>();
        final opening = ctrl.open('r');
        await pumpEventQueue();
        repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.linked, epoch: 1),
        );
        await within(run(name));
        await pumpEventQueue();
        expect(st().linkBusy, isFalse, reason: 'behind the prompt');
        unlock.hold!.complete(AdminUnlockResult.cancelled);
        await within(opening);
        await pumpEventQueue();
        expect(st().linkBusy, isFalse, reason: 'after cancel');
        expect(st().gate, isNot(AdminGate.ready));
      },
    );
  }
}
